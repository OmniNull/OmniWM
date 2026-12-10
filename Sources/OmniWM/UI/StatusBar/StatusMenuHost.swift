// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct StatusMenuDismissAction: Sendable {
    let dismiss: @MainActor () -> Void

    @MainActor
    func callAsFunction(then action: @escaping @MainActor () -> Void) {
        dismiss()
        Task { @MainActor in
            action()
        }
    }
}

extension EnvironmentValues {
    @Entry var statusMenuDismiss = StatusMenuDismissAction(dismiss: {})
}

@MainActor
final class StatusMenuHost {
    private struct HostedPanel {
        let window: NonactivatingPanel
        let view: NSHostingView<AnyView>
    }

    private static let surfaceId = "status-panel"
    private static let submenuSurfaceId = "status-submenu"

    let presentation = StatusMenuPresentation()
    let model: StatusMenuModel
    private let motionPolicy: MotionPolicy
    private let ownedWindowRegistry: OwnedWindowRegistry
    private let focusPolicyEngine: FocusPolicyEngine
    private let onVisibilityChanged: () -> Void
    private let sleep: @MainActor (Duration) async throws -> Void
    private let dismissalMonitor = PanelDismissalMonitor()
    private var root: HostedPanel?
    private var submenu: HostedPanel?
    private var placement: (attachment: PopupAttachment, visibleFrame: CGRect)?
    private var rowFrames: [StatusMenuPage: CGRect] = [:]
    private(set) var hoverTask: Task<Void, Never>?
    private var pendingHoverPage: StatusMenuPage?
    private var scrollObserver: NSObjectProtocol?
    private var rootScrollOrigin = CGPoint.zero
    private(set) var isVisible = false
    var isExemptWindow: (NSWindow) -> Bool = { _ in false }

    var panel: NonactivatingPanel? {
        root?.window
    }

    var submenuPanel: NonactivatingPanel? {
        submenu?.window
    }

    init(
        model: StatusMenuModel,
        controller: WMController,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.model = model
        motionPolicy = controller.motionPolicy
        ownedWindowRegistry = controller.ownedWindowRegistry
        focusPolicyEngine = controller.focusPolicyEngine
        onVisibilityChanged = { [weak controller] in controller?.workspaceBarManager.refreshAutoHide() }
        self.sleep = sleep
    }

    func toggle(anchorFrame: CGRect, screen: NSScreen?, edge: PopupAttachment.Edge = .below) {
        if isVisible {
            dismiss()
            return
        }
        guard let screen else { return }
        show(
            attachment: PopupAttachment(sourceFrame: anchorFrame, edge: edge),
            visibleFrame: screen.visibleFrame
        )
    }

    func show(attachment: PopupAttachment, visibleFrame: CGRect) {
        guard !isVisible else { return }
        placement = (attachment, visibleFrame)
        presentation.expandedPage = nil
        presentation.notePointerUse()
        presentation.rootFocusRequest = nil
        model.menuWillOpen()
        let root = self.root ?? makePanel()
        self.root = root
        isVisible = true
        updateContent(for: .root, in: root)
        register(root.window, surfaceId: Self.surfaceId)
        focusPolicyEngine.beginLease(owner: .statusPanel, reason: "status_panel", duration: nil)
        root.window.makeKeyAndOrderFront(nil)
        dismissalMonitor.start(
            panels: [root.window],
            isExemptWindow: { [weak self] in self?.isExemptWindow($0) == true },
            onEscape: { [weak self] in self?.handleEscape() },
            onDismiss: { [weak self] in self?.dismiss() }
        )
        observeRootScroll()
        onVisibilityChanged()
    }

    func dismiss() {
        guard isVisible else { return }
        isVisible = false
        dismissalMonitor.stop()
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
            self.scrollObserver = nil
        }
        closeSubmenu(returnKeyboard: false)
        root?.window.orderOut(nil)
        ownedWindowRegistry.unregister(surfaceId: Self.surfaceId)
        focusPolicyEngine.endLease(owner: .statusPanel)
        placement = nil
        rowFrames.removeAll(keepingCapacity: true)
        model.menuDidClose()
        root?.view.rootView = AnyView(EmptyView())
        onVisibilityChanged()
    }

    func openSubmenu(_ page: StatusMenuPage, enterKeyboard: Bool) {
        cancelHover()
        guard isVisible, page != .root, let root, rowFrames[page] != nil else { return }
        let submenu = self.submenu ?? makePanel()
        self.submenu = submenu
        presentation.highlightedBranch = page
        if presentation.expandedPage == page {
            if enterKeyboard { submenu.window.makeKeyAndOrderFront(nil) }
            return
        }
        presentation.expandedPage = page
        updateContent(for: page, in: submenu)
        register(submenu.window, surfaceId: Self.submenuSurfaceId)
        dismissalMonitor.updatePanels([root.window, submenu.window])
        if enterKeyboard {
            submenu.window.makeKeyAndOrderFront(nil)
        } else {
            submenu.window.orderFront(nil)
        }
    }

    func closeSubmenu(returnKeyboard: Bool = true) {
        cancelHover()
        guard let page = presentation.expandedPage else { return }
        let restoreKeyboard = returnKeyboard && submenu?.window.isKeyWindow == true
        presentation.expandedPage = nil
        presentation.highlightedBranch = nil
        submenu?.window.orderOut(nil)
        ownedWindowRegistry.unregister(surfaceId: Self.submenuSurfaceId)
        submenu?.view.rootView = AnyView(EmptyView())
        if isVisible, let root {
            dismissalMonitor.updatePanels([root.window])
        }
        if restoreKeyboard, isVisible {
            presentation.rootFocusRequest = page
            presentation.rootFocusGeneration &+= 1
            root?.window.makeKeyAndOrderFront(nil)
        }
    }

    func handleEscape() {
        if presentation.expandedPage != nil {
            if panel?.isKeyWindow == true || submenuPanel?.isKeyWindow == true { presentation.noteKeyboardUse() }
            closeSubmenu()
        } else {
            dismiss()
        }
    }

    func hoverSubmenu(_ page: StatusMenuPage?, hovered: Bool) {
        let target = page ?? .root
        if !hovered {
            if pendingHoverPage == target { cancelHover() }
            return
        }
        cancelHover()
        guard isVisible else { return }
        let expandedPage = presentation.expandedPage
        presentation.highlightedBranch = page == expandedPage ? page : nil
        guard page != expandedPage else { return }
        pendingHoverPage = target
        let sleep = sleep
        hoverTask = Task { @MainActor [weak self] in
            do {
                try await sleep(.milliseconds(150))
            } catch {
                return
            }
            guard !Task.isCancelled, let self, isVisible else { return }
            if let page {
                openSubmenu(page, enterKeyboard: false)
            } else {
                closeSubmenu(returnKeyboard: false)
            }
        }
    }

    func submenuEntered() {
        cancelHover()
        presentation.highlightedBranch = presentation.expandedPage
    }

    func updateSubmenuRowFrame(_ page: StatusMenuPage, frame: CGRect) {
        guard isVisible, !frame.isEmpty, rowFrames[page] != frame else { return }
        rowFrames[page] = frame
        if presentation.expandedPage == page, let submenu {
            applyContentSize(submenu.view.frame.size, for: page)
        }
    }

    private func cancelHover() {
        hoverTask?.cancel()
        hoverTask = nil
        pendingHoverPage = nil
    }

    private func makePanel() -> HostedPanel {
        let panel = NonactivatingPanel(
            contentRect: CGRect(x: 0, y: 0, width: statusMenuWidth, height: 1),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.title = "OmniWM Controls"
        let hostingView = NSHostingView(rootView: AnyView(EmptyView()))
        hostingView.sizingOptions = [.intrinsicContentSize]
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = hostingView
        panel.contentView = scrollView
        return HostedPanel(window: panel, view: hostingView)
    }

    private func updateContent(for page: StatusMenuPage, in hosted: HostedPanel) {
        hosted.window.appearance = NSApp.appearance
        hosted.view.rootView = AnyView(
            StatusMenuPanelView(
                model: model,
                page: page,
                presentation: presentation,
                onOpenSubmenu: { [weak self] in self?.openSubmenu($0, enterKeyboard: $1) },
                onHoverSubmenu: { [weak self] in self?.hoverSubmenu($0, hovered: $1) },
                onSubmenuRowFrame: { [weak self] in self?.updateSubmenuRowFrame($0, frame: $1) },
                onSubmenuEnter: { [weak self] in self?.submenuEntered() },
                onFocusHoveredPanel: { [weak self] in self?.focusHoveredPanel(page) },
                onCloseSubmenu: { [weak self] in self?.closeSubmenu() },
                onContentSizeChange: { [weak self] in self?.applyContentSize($0, for: page) }
            )
            .id(page)
            .environment(motionPolicy)
            .environment(\.statusMenuDismiss, StatusMenuDismissAction(dismiss: { [weak self] in
                self?.dismiss()
            }))
        )
        hosted.view.layoutSubtreeIfNeeded()
        applyContentSize(hosted.view.fittingSize, for: page)
        if let scrollView = hosted.window.contentView as? NSScrollView {
            let top = hosted.view.isFlipped ? 0 : max(0, hosted.view.frame.height - scrollView.contentSize.height)
            scrollView.contentView.scroll(to: CGPoint(x: 0, y: top))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    private func applyContentSize(_ size: CGSize, for page: StatusMenuPage) {
        guard isVisible, let root, let placement else { return }
        let hosted: HostedPanel
        if page == .root {
            hosted = root
        } else {
            guard presentation.expandedPage == page, let submenu else { return }
            hosted = submenu
        }
        let contentSize = CGSize(width: statusMenuWidth, height: max(1, ceil(size.height)))
        if hosted.view.frame.size != contentSize {
            hosted.view.setFrameSize(contentSize)
        }
        var panelSize = StatusMenuGeometry.panelSize(contentSize: contentSize, visibleFrame: placement.visibleFrame)
        if page == .root, placement.attachment.edge == .above {
            let availableHeight = placement.visibleFrame.maxY - placement.attachment.anchor.y - 4
            panelSize.height = min(panelSize.height, max(1, availableHeight))
        }
        let frame: CGRect
        if page == .root {
            frame = placement.attachment.frame(size: panelSize, visibleFrame: placement.visibleFrame)
        } else {
            guard var rowFrame = rowFrames[page] else { return }
            if !root.view.isFlipped {
                rowFrame.origin.y = root.view.bounds.height - rowFrame.maxY
            }
            frame = StatusMenuGeometry.submenuFrame(
                rootFrame: root.window.frame,
                rowFrame: root.window.convertToScreen(root.view.convert(rowFrame, to: nil)),
                size: panelSize,
                visibleFrame: placement.visibleFrame
            )
        }
        if hosted.window.frame != frame {
            hosted.window.setFrame(frame, display: true)
        }
    }

    private func register(_ panel: NSPanel, surfaceId: String) {
        ownedWindowRegistry.register(
            panel,
            surfaceId: surfaceId,
            policy: SurfacePolicy(
                kind: .statusPanel,
                hitTestPolicy: .interactive,
                capturePolicy: .excluded,
                suppressesManagedFocusRecovery: true
            )
        )
    }
}

extension StatusMenuHost {
    private func observeRootScroll() {
        guard let scrollView = root?.window.contentView as? NSScrollView else { return }
        let clipView = scrollView.contentView
        rootScrollOrigin = clipView.bounds.origin
        clipView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: nil
        ) { [weak self, weak clipView] _ in
            MainActor.assumeIsolated {
                guard let self, let clipView, self.rootScrollOrigin != clipView.bounds.origin else { return }
                self.rootScrollOrigin = clipView.bounds.origin
                self.closeSubmenu(returnKeyboard: false)
            }
        }
    }
}

extension StatusMenuHost {
    func focusHoveredPanel(_ page: StatusMenuPage) {
        guard isVisible, page == .root || presentation.expandedPage == page,
              let window = page == .root ? root?.window : submenu?.window,
              window.isVisible
        else { return }
        presentation.notePointerUse()
        if !window.isKeyWindow { window.makeKey() }
    }
}
