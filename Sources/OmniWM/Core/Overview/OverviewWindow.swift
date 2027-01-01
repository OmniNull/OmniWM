// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

@MainActor
final class OverviewWindow: NSPanel {
    private let desktop = NSVisualEffectView()
    private let overlayView: OverviewView
    private let monitor: Monitor

    var monitorId: Monitor.ID {
        monitor.id
    }

    var displayId: CGDirectDisplayID {
        monitor.displayId
    }

    var onWindowSelected: ((Monitor.ID, WindowHandle) -> Void)?
    var onWindowClosed: ((Monitor.ID, WindowHandle) -> Void)?
    var onNewWorkspace: ((Monitor.ID) -> Void)?
    var onTabSelected: ((Monitor.ID, WindowHandle) -> Void)?
    var onClearSearch: ((Monitor.ID) -> Void)?
    var isTabPickerOpen: Bool {
        overlayView.isTabPickerOpen
    }

    var onPan: ((Monitor.ID, CGVector) -> Void)?
    var onControl: ((Monitor.ID, OverviewControl) -> Void)?
    var onNoticeButton: ((Monitor.ID, OverviewNotice.Button) -> Void)?
    var onPlacePointed: ((Monitor.ID, CGPoint) -> Void)?
    var onPlacePressed: ((Monitor.ID, CGPoint) -> Void)?
    var onWorkspaceNamed: ((Monitor.ID, WorkspaceDescriptor.ID) -> Void)?
    var onWorkspaceSelected: ((Monitor.ID, WorkspaceDescriptor.ID) -> Void)?
    var onMagnify: ((Monitor.ID, OverviewPinch, CGPoint) -> Void)?
    var onDismiss: ((Monitor.ID) -> Void)?
    var onScrollEvent: ((Monitor.ID, OverviewScrollInput.Event) -> Void)?
    var onDragBegin: ((Monitor.ID, WindowHandle, CGPoint) -> Void)?
    var onDragUpdate: ((Monitor.ID, CGPoint) -> Void)?
    var onDragEnd: ((Monitor.ID, CGPoint) -> Void)?
    var contentsScale: CGFloat {
        overlayView.layerRenderer.contentsScale
    }

    var previewForHandle: ((WindowHandle) -> OverviewPreviewFrame?)? {
        get { overlayView.layerRenderer.previewForHandle }
        set { overlayView.layerRenderer.previewForHandle = newValue }
    }

    init(monitor: Monitor, palette: OverviewRenderPalette = .default) {
        self.monitor = monitor
        overlayView = OverviewView(frame: .zero, displayId: monitor.displayId, palette: palette)

        super.init(
            contentRect: monitor.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        configurePanel(isDark: palette.style.isDark)
        bindOverlayEvents()
    }

    private func configurePanel(isDark: Bool) {
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        level = .screenSaver
        ignoresMouseEvents = false
        hasShadow = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true

        let bounds = CGRect(origin: .zero, size: monitor.frame.size)
        let container = NSView(frame: bounds)
        desktop.frame = bounds
        desktop.material = .fullScreenUI
        desktop.blendingMode = .behindWindow
        desktop.state = .active
        desktop.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        desktop.wantsLayer = true
        desktop.layer?.opacity = 0
        desktop.autoresizingMask = [.width, .height]
        overlayView.frame = bounds
        overlayView.autoresizingMask = [.width, .height]
        container.addSubview(desktop)
        container.addSubview(overlayView)
        overlayView.layerRenderer.desktopLayer = desktop.layer
        contentView = container
    }

    private func bindOverlayEvents() {
        bindMapEvents()
        overlayView.onWindowSelected = { [weak self] handle in
            guard let self else { return }
            self.onWindowSelected?(self.monitor.id, handle)
        }
        overlayView.onWindowClosed = { [weak self] handle in
            guard let self else { return }
            self.onWindowClosed?(self.monitor.id, handle)
        }
        overlayView.onWorkspaceSelected = { [weak self] workspaceId in
            guard let self else { return }
            self.onWorkspaceSelected?(self.monitor.id, workspaceId)
        }
        overlayView.onDismiss = { [weak self] in
            guard let self else { return }
            self.onDismiss?(self.monitor.id)
        }
        overlayView.onScrollEvent = { [weak self] event in
            guard let self else { return }
            self.onScrollEvent?(self.monitor.id, event)
        }
        overlayView.onDragBegin = { [weak self] handle, start in
            guard let self else { return }
            self.onDragBegin?(self.monitor.id, handle, start)
        }
        overlayView.onDragUpdate = { [weak self] point in
            guard let self else { return }
            self.onDragUpdate?(self.monitor.id, point)
        }
        overlayView.onDragEnd = { [weak self] point in
            guard let self else { return }
            self.onDragEnd?(self.monitor.id, point)
        }
    }

    private func bindMapEvents() {
        overlayView.onClearSearch = { [weak self] in
            guard let self else { return }
            self.onClearSearch?(self.monitor.id)
        }
        overlayView.onNewWorkspace = { [weak self] in
            guard let self else { return }
            self.onNewWorkspace?(self.monitor.id)
        }
        overlayView.onTabSelected = { [weak self] handle in
            guard let self else { return }
            self.onTabSelected?(self.monitor.id, handle)
        }
        overlayView.onPan = { [weak self] delta in
            guard let self else { return }
            self.onPan?(self.monitor.id, delta)
        }
        overlayView.onControl = { [weak self] control in
            guard let self else { return }
            self.onControl?(self.monitor.id, control)
        }
        overlayView.onPlacePointed = { [weak self] point in
            guard let self else { return }
            self.onPlacePointed?(self.monitor.id, point)
        }
        overlayView.onPlacePressed = { [weak self] point in
            guard let self else { return }
            self.onPlacePressed?(self.monitor.id, point)
        }
        overlayView.onNoticeButton = { [weak self] button in
            guard let self else { return }
            self.onNoticeButton?(self.monitor.id, button)
        }
        overlayView.onWorkspaceNamed = { [weak self] workspaceId in
            guard let self else { return }
            self.onWorkspaceNamed?(self.monitor.id, workspaceId)
        }
        overlayView.onMagnify = { [weak self] pinch, point in
            guard let self else { return }
            self.onMagnify?(self.monitor.id, pinch, point)
        }
    }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }

    func show(asKeyWindow: Bool) {
        setFrame(monitor.frame, display: false)
        overlayView.frame = CGRect(origin: .zero, size: monitor.frame.size)
        if asKeyWindow {
            makeKeyAndOrderFront(nil)
            makeFirstResponder(overlayView)
        } else {
            orderFrontRegardless()
        }
    }

    func hide() {
        overlayView.closeTabPicker()
        orderOut(nil)
        overlayView.cancelAnimation()
        overlayView.clearPreviews()
    }

    func magnify(_ pinch: OverviewPinch) {
        overlayView.magnify(pinch.mapPoint { overlayView.convert(convertPoint(fromScreen: $0), from: nil) })
    }

    func updateLayout(
        _ layout: OverviewLayout,
        state: OverviewState,
        searchQuery: String,
        isSearchTextSelected: Bool = false,
        selectedWindowHandle: WindowHandle?,
        animationsEnabled: Bool = true,
        selection: OverviewSelection? = nil,
        update: OverviewLayoutUpdate = .preserve
    ) {
        overlayView.updateLayout(
            layout,
            state: state,
            searchQuery: searchQuery,
            isSearchTextSelected: isSearchTextSelected,
            selectedWindowHandle: selectedWindowHandle,
            animationsEnabled: animationsEnabled,
            selection: selection,
            update: update
        )
    }

    func scroll(to layout: OverviewLayout) -> OverviewScrollOutcome {
        overlayView.scroll(to: layout)
    }

    func updatePreview(_ frame: OverviewPreviewFrame?, for handle: WindowHandle, animated: Bool = true) {
        overlayView.updatePreview(frame, for: handle, animated: animated)
    }

    func installAnimation(_ transition: OverviewNativeTransition, completion: OverviewAnimationCompletion) -> Bool {
        overlayView.installAnimation(transition, completion: completion)
    }

    func cancelAnimation() {
        overlayView.cancelAnimation()
    }

    func presentProgress(_ progress: Double) {
        overlayView.presentProgress(progress)
    }

    func show(_ notice: OverviewNotice) {
        overlayView.show(notice)
    }

    func hideNotice() {
        overlayView.layerRenderer.notice.hide()
    }

    func show(_ moving: OverviewMoveState?) {
        overlayView.moving = moving
    }

    func updateDropTarget(_ target: OverviewDragTarget?) {
        overlayView.updateDropTarget(target)
    }

    func outline(_ handle: WindowHandle?) {
        overlayView.takenHandle = handle
    }

    func updatePalette(_ palette: OverviewRenderPalette) {
        desktop.appearance = NSAppearance(named: palette.style.isDark ? .darkAqua : .aqua)
        overlayView.updatePalette(palette)
    }
}
