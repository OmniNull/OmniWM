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
final class StatusMenuPanel: NonactivatingPanel {
    var needsFocusSettlement = false
    var onFocusSettlement: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        super.sendEvent(event)
        settleFocusIfNeeded()
    }

    func settleFocusIfNeeded() {
        guard needsFocusSettlement else { return }
        needsFocusSettlement = false
        onFocusSettlement?()
    }
}

@MainActor
final class StatusMenuHost {
    private struct HostedLevel {
        let scrollView: NSScrollView
        let view: NSHostingView<AnyView>
    }

    private struct HostedMenu {
        let panel: StatusMenuPanel
        let root: HostedLevel
        let submenu: HostedLevel
    }

    private static let surfaceId = "status-panel"
    static let branchDwell = Duration.milliseconds(150)
    static let explanationDwell = Duration.milliseconds(500)

    let presentation = StatusMenuPresentation()
    let model: StatusMenuModel
    private let motionPolicy: MotionPolicy
    private let ownedWindowRegistry: OwnedWindowRegistry
    private let focusPolicyEngine: FocusPolicyEngine
    private let onVisibilityChanged: () -> Void
    private let sleep: @MainActor (Duration) async throws -> Void
    private let dismissalMonitor = PanelDismissalMonitor()
    private var hosted: HostedMenu?
    private var placement: (attachment: PopupAttachment, visibleFrame: CGRect)?
    private(set) var rowFrames: [StatusMenuPage: CGRect] = [:]
    private var levelFrames: [CGRect] = []
    private(set) var hoverTask: Task<Void, Never>?
    private var pendingHoverPage: StatusMenuPage?
    private var scrollObserver: NSObjectProtocol?
    private var rootScrollOrigin = CGPoint.zero
    private(set) var isVisible = false
    var isExemptWindow: (NSWindow) -> Bool = { _ in false }

    var panel: StatusMenuPanel? {
        hosted?.panel
    }

    var rootScrollView: NSScrollView? {
        hosted?.root.scrollView
    }

    var submenuScrollView: NSScrollView? {
        hosted?.submenu.scrollView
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
        let hosted = self.hosted ?? makeMenu()
        self.hosted = hosted
        isVisible = true
        hosted.panel.appearance = NSApp.appearance
        updateContent(for: .root, in: hosted.root)
        register(hosted.panel)
        focusPolicyEngine.beginLease(owner: .statusPanel, reason: "status_panel", duration: nil)
        hosted.panel.makeKeyAndOrderFront(nil)
        dismissalMonitor.start(
            panels: [hosted.panel],
            isExemptWindow: { [weak self] in self?.isExemptWindow($0) == true },
            containsPanelPoint: { [weak self] _, point in self?.levelsContain(point) == true },
            onEscape: { [weak self] in self?.handleEscape() },
            onDismiss: { [weak self] in self?.dismiss() }
        )
        observeRootScroll()
        onVisibilityChanged()
    }

    func dismiss() {
        guard isVisible else { return }
        isVisible = false
        hosted?.panel.needsFocusSettlement = false
        dismissalMonitor.stop()
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
            self.scrollObserver = nil
        }
        closeSubmenu()
        hosted?.panel.orderOut(nil)
        ownedWindowRegistry.unregister(surfaceId: Self.surfaceId)
        focusPolicyEngine.endLease(owner: .statusPanel)
        placement = nil
        rowFrames.removeAll(keepingCapacity: true)
        levelFrames.removeAll(keepingCapacity: true)
        model.menuDidClose()
        hosted?.root.view.rootView = AnyView(EmptyView())
        onVisibilityChanged()
    }

    func openSubmenu(_ page: StatusMenuPage, enterKeyboard: Bool) {
        cancelHover()
        guard isVisible, page != .root, let hosted, rowFrames[page] != nil else { return }
        presentation.highlightedBranch = page
        if !page.takesKeyboard {
            presentation.moveKeyboard(to: .root)
        } else if enterKeyboard {
            presentation.moveKeyboard(to: page)
            hosted.panel.needsFocusSettlement = true
            if !hosted.panel.isKeyWindow { hosted.panel.makeKey() }
        }
        if presentation.expandedPage == page {
            if enterKeyboard { presentation.focusGeneration &+= 1 }
            return
        }
        presentation.expandedPage = page
        updateContent(for: page, in: hosted.submenu)
    }

    func closeSubmenu() {
        cancelHover()
        guard let page = presentation.expandedPage else { return }
        let restoreKeyboard = isVisible && presentation.hasKeyboard(page) && panel?.isKeyWindow == true
        presentation.expandedPage = nil
        presentation.highlightedBranch = nil
        presentation.moveKeyboard(to: .root)
        hosted?.submenu.view.rootView = AnyView(EmptyView())
        layoutLevels()
        if restoreKeyboard {
            presentation.rootFocusRequest = page
            presentation.focusGeneration &+= 1
            hosted?.panel.needsFocusSettlement = true
        }
    }

    func handleEscape() {
        if presentation.expandedPage?.takesKeyboard == true {
            if panel?.isKeyWindow == true { presentation.noteKeyboardUse() }
            closeSubmenu()
            panel?.settleFocusIfNeeded()
        } else {
            dismiss()
        }
    }

    func hoverSubmenu(_ page: StatusMenuPage?, hovered: Bool) {
        let target = page ?? .root
        guard hovered else {
            if pendingHoverPage == target { cancelHover() }
            if isVisible, pendingHoverPage == nil, presentation.expandedPage?.takesKeyboard == false {
                schedule(.root)
            }
            return
        }
        guard pendingHoverPage != target else { return }
        cancelHover()
        guard isVisible else { return }
        let expandedPage = presentation.expandedPage
        presentation.highlightedBranch = page == expandedPage ? page : nil
        guard page != expandedPage else { return }
        schedule(target)
    }

    private func schedule(_ target: StatusMenuPage) {
        pendingHoverPage = target
        let sleep = sleep, isFirstLook = !target.takesKeyboard && target != .root && presentation.expandedPage == nil
        hoverTask = Task { @MainActor [weak self] in
            do {
                try await sleep(isFirstLook ? Self.explanationDwell : Self.branchDwell)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, isVisible else { return }
            if target == .root { closeSubmenu() }
            else { openSubmenu(target, enterKeyboard: false) }
        }
    }

    func submenuEntered() {
        cancelHover()
        presentation.notePointerUse()
        presentation.highlightedBranch = presentation.expandedPage
    }

    func updateSubmenuRowFrame(_ page: StatusMenuPage, frame: CGRect) {
        guard isVisible, !frame.isEmpty, rowFrames[page] != frame else { return }
        rowFrames[page] = frame
        if presentation.expandedPage == page {
            layoutLevels()
        }
    }

    private func cancelHover() {
        hoverTask?.cancel()
        hoverTask = nil
        pendingHoverPage = nil
    }

    private func makeMenu() -> HostedMenu {
        let panel = StatusMenuPanel(
            contentRect: CGRect(x: 0, y: 0, width: StatusMenuPage.root.width, height: 1),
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
        let root = makeLevel()
        let submenu = makeLevel()
        submenu.scrollView.isHidden = true
        let contentView = NSView()
        contentView.addSubview(root.scrollView)
        contentView.addSubview(submenu.scrollView)
        panel.contentView = contentView
        panel.onFocusSettlement = { [weak self] in self?.settleKeyboardFocus() }
        return HostedMenu(panel: panel, root: root, submenu: submenu)
    }

    private func makeLevel() -> HostedLevel {
        let hostingView = NSHostingView(rootView: AnyView(EmptyView()))
        hostingView.sizingOptions = [.intrinsicContentSize]
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = hostingView
        return HostedLevel(scrollView: scrollView, view: hostingView)
    }

    private func updateContent(for page: StatusMenuPage, in level: HostedLevel) {
        level.view.rootView = AnyView(
            StatusMenuPanelView(
                model: model,
                page: page,
                presentation: presentation,
                branch: StatusMenuBranchActions(
                    open: { [weak self] in self?.openSubmenu($0, enterKeyboard: $1) },
                    hover: { [weak self] in self?.hoverSubmenu($0, hovered: $1) },
                    place: { [weak self] in self?.updateSubmenuRowFrame($0, frame: $1) }
                ),
                onSubmenuEnter: { [weak self] in self?.submenuEntered() },
                onFocusHoveredPanel: { [weak self] in self?.focusHoveredPanel(page) },
                onFocusMove: { [weak self] in self?.hosted?.panel.needsFocusSettlement = true },
                onCloseSubmenu: { [weak self] in self?.closeSubmenu() },
                onContentSizeChange: { [weak self] in self?.applyContentSize($0, for: page) }
            )
            .id(page)
            .environment(motionPolicy)
            .environment(\.statusMenuDismiss, StatusMenuDismissAction(dismiss: { [weak self] in
                self?.dismiss()
            }))
        )
        level.view.layoutSubtreeIfNeeded()
        applyContentSize(level.view.fittingSize, for: page)
        let scrollView = level.scrollView
        let top = level.view.isFlipped ? 0 : max(0, level.view.frame.height - scrollView.contentSize.height)
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: top))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func register(_ panel: NSPanel) {
        ownedWindowRegistry.register(
            panel,
            surfaceId: Self.surfaceId,
            policy: SurfacePolicy(
                kind: .statusPanel,
                hitTestPolicy: .interactive,
                capturePolicy: .excluded,
                suppressesManagedFocusRecovery: true
            ),
            regionProvider: { [weak self] in self?.levelFrames ?? [] }
        )
    }
}

extension StatusMenuHost {
    private func applyContentSize(_ size: CGSize, for page: StatusMenuPage) {
        guard isVisible, let hosted, page == .root || presentation.expandedPage == page else { return }
        let view = page == .root ? hosted.root.view : hosted.submenu.view
        let contentSize = CGSize(width: page.width, height: max(1, ceil(size.height)))
        if view.frame.size != contentSize {
            view.setFrameSize(contentSize)
        }
        layoutLevels()
    }

    private func layoutLevels() {
        guard isVisible, let hosted, let placement else { return }
        let rootFrame = rootLevelFrame(
            contentSize: hosted.root.view.frame.size,
            attachment: placement.attachment,
            visibleFrame: placement.visibleFrame
        )
        if hosted.root.scrollView.frame.size != rootFrame.size {
            hosted.root.scrollView.setFrameSize(rootFrame.size)
        }
        let submenuFrame = presentation.expandedPage.flatMap {
            submenuLevelFrame(for: $0, in: hosted, rootFrame: rootFrame, visibleFrame: placement.visibleFrame)
        }
        let frame = submenuFrame.map(rootFrame.union) ?? rootFrame
        place(hosted.root.scrollView, at: rootFrame, in: frame)
        hosted.submenu.scrollView.isHidden = submenuFrame == nil
        levelFrames.removeAll(keepingCapacity: true)
        levelFrames.append(rootFrame)
        if let submenuFrame {
            place(hosted.submenu.scrollView, at: submenuFrame, in: frame)
            levelFrames.append(submenuFrame)
        }
        if hosted.panel.frame != frame {
            hosted.panel.setFrame(frame, display: true)
        }
    }

    private func rootLevelFrame(
        contentSize: CGSize,
        attachment: PopupAttachment,
        visibleFrame: CGRect
    ) -> CGRect {
        var size = StatusMenuGeometry.panelSize(contentSize: contentSize, visibleFrame: visibleFrame)
        if attachment.edge == .above {
            let availableHeight = visibleFrame.maxY - attachment.anchor.y - 4
            size.height = min(size.height, max(1, availableHeight))
        }
        return attachment.frame(size: size, visibleFrame: visibleFrame)
    }

    private func submenuLevelFrame(
        for page: StatusMenuPage,
        in hosted: HostedMenu,
        rootFrame: CGRect,
        visibleFrame: CGRect
    ) -> CGRect? {
        guard var rowFrame = rowFrames[page] else { return nil }
        let root = hosted.root
        if !root.view.isFlipped {
            rowFrame.origin.y = root.view.bounds.height - rowFrame.maxY
        }
        let rowInWindow = root.view.convert(rowFrame, to: nil)
        let rootInWindow = root.scrollView.convert(root.scrollView.bounds, to: nil)
        return StatusMenuGeometry.submenuFrame(
            rootFrame: rootFrame,
            rowFrame: rowInWindow.offsetBy(
                dx: rootFrame.minX - rootInWindow.minX,
                dy: rootFrame.minY - rootInWindow.minY
            ),
            size: StatusMenuGeometry.panelSize(contentSize: hosted.submenu.view.frame.size, visibleFrame: visibleFrame),
            visibleFrame: visibleFrame
        )
    }

    private func place(_ scrollView: NSScrollView, at levelFrame: CGRect, in panelFrame: CGRect) {
        let frame = levelFrame.offsetBy(dx: -panelFrame.minX, dy: -panelFrame.minY)
        if scrollView.frame != frame {
            scrollView.frame = frame
        }
    }

    private func levelsContain(_ point: CGPoint) -> Bool {
        levelFrames.contains { $0.contains(point) }
    }

    private func settleKeyboardFocus() {
        guard let hosted else { return }
        (presentation.keyboardInSubmenu ? hosted.submenu : hosted.root).view.layoutSubtreeIfNeeded()
    }
}

extension StatusMenuHost {
    private func observeRootScroll() {
        guard let scrollView = hosted?.root.scrollView else { return }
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
                self.closeSubmenu()
            }
        }
    }
}

extension StatusMenuHost {
    func focusHoveredPanel(_ page: StatusMenuPage) {
        guard isVisible, let panel, page == .root || presentation.expandedPage == page else { return }
        presentation.notePointerUse()
        if !presentation.hasKeyboard(page) {
            presentation.moveKeyboard(to: page)
            panel.needsFocusSettlement = true
        }
        if !panel.isKeyWindow { panel.makeKey() }
    }
}
