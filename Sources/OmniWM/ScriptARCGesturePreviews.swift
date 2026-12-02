// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ScriptARCCounters

@MainActor
func measureGesturePreviews(in directory: URL) async throws {
    try measureOverviewPinch(in: directory.appendingPathComponent("overview-pinch"))
    try await measureWorkspaceSwipe(in: directory.appendingPathComponent("workspace-swipe"))
}

@MainActor
private func gestureController(in directory: URL, monitor: Monitor) throws -> WMController {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let settings = SettingsStore(
        persistence: SettingsFilePersistence(directory: directory, startWatching: false, deferSaves: false),
        runtimeState: RuntimeStateStore(directory: directory, deferSaves: false),
        autosaveEnabled: false
    )
    settings.workspaceBar.enabled = false
    let controller = WMController(
        settings: settings,
        clipboardHistoryDirectory: directory,
        diagnosticsDirectory: directory,
        windowFocusOperations: WindowFocusOperations(
            activateApp: { _ in }, focusSpecificWindow: { _, _, _ in }, raiseWindow: { _ in }
        ),
        ownedWindowRegistry: OwnedWindowRegistry()
    )
    controller.workspaceManager.applyMonitorConfigurationChange([monitor])
    return controller
}

@MainActor
private func gestureMonitor(_ displayId: CGDirectDisplayID, frame: CGRect, name: String) throws -> Monitor {
    guard displayId != CGMainDisplayID(), !NSScreen.screens.contains(where: { $0.displayId == displayId }) else {
        throw ScriptARCError("The gesture audit needs a display id that no live display uses, not \(displayId)")
    }
    return Monitor(
        id: .init(displayId: displayId), displayId: displayId, frame: frame, visibleFrame: frame,
        hasNotch: false, name: name
    )
}

@MainActor
private func measureGestureStep(route: String, report: Bool, _ step: () -> Bool) {
    script_arc_begin()
    let handled = step()
    script_arc_end()
    precondition(handled, route + " was not handled")
    if report { script_arc_report(route, "native", 0) }
}

@MainActor
private func measureOverviewPinch(in directory: URL) throws {
    let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
    let card = CGRect(x: 100, y: 100, width: 200, height: 140)
    let zoom: CGFloat = 0.25
    let controller = try gestureController(
        in: directory, monitor: gestureMonitor(93_031, frame: frame, name: "Pinch audit")
    )
    controller.motionPolicy.animationsEnabled = false
    var pointer = CGPoint.zero
    controller.currentMouseLocation = { pointer }
    var magnifyMonitor: ((NSEvent) -> NSEvent?)?
    var environment = OverviewEnvironment()
    environment.frontmostApplicationPID = { nil }
    environment.addLocalEventMonitor = { mask, handler in
        if mask.contains(.magnify) { magnifyMonitor = handler }
        return nil
    }
    let overview = OverviewController(
        wmController: controller, motionPolicy: controller.motionPolicy, environment: environment,
        ownedWindowRegistry: OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator())
    )
    guard overview.beginOpening() else { throw ScriptARCError("Overview did not open for the pinch audit") }
    defer { overview.dismiss(animated: false) }
    guard let window = overview.windowSession.primaryOverviewWindow(), let receive = magnifyMonitor,
          let view = window.contentView?.subviews.lazy.compactMap({ $0 as? OverviewView }).first
    else { throw ScriptARCError("Missing Overview window, view or magnify monitor for the pinch audit") }
    window.updateLayout(
        pinchLayout(card: card), state: .open, searchQuery: "", selectedWindowHandle: nil, animationsEnabled: false
    )
    view.updateLayer()
    let camera = view.layerRenderer.camera
    pointer = window.convertPoint(toScreen: view.convert(CGPoint(x: card.midX, y: card.midY), to: nil))
    let began = ScriptARCMagnifyEvent(.began)
    let zoomIn = ScriptARCMagnifyEvent(.changed, magnification: zoom)
    let zoomOut = ScriptARCMagnifyEvent(.changed, magnification: -zoom)
    let ended = ScriptARCMagnifyEvent(.ended)
    for report in [false, true] {
        measureGestureStep(route: "native/overview-pinch-began", report: report) { receive(began) == nil }
        precondition(camera.isTracking, "The audited pinch did not start tracking")
        measureGestureStep(route: "native/overview-pinch-changed", report: report) { receive(zoomIn) == nil }
        precondition(camera.layer.transform.m11 == 1 + zoom, "The audited pinch did not zoom")
        precondition(receive(zoomOut) == nil, "The audited pinch did not zoom back")
        measureGestureStep(route: "native/overview-pinch-ended", report: report) { receive(ended) == nil }
        precondition(!camera.isTracking && overview.state.isOpen, "The audited pinch must settle back to the grid")
    }
}

@MainActor
private func pinchLayout(card: CGRect) -> OverviewLayout {
    let workspaceId = WorkspaceDescriptor.ID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
    let item = OverviewWindowItem(
        handle: WindowHandle(id: WindowToken(pid: 1, windowId: 1)),
        windowId: 1,
        workspaceId: workspaceId,
        title: "Window",
        appName: "App",
        appIcon: nil,
        originalFrame: card,
        overviewFrame: card,
        matchesSearch: true
    )
    var layout = OverviewLayout()
    layout.replaceWorkspaceSections([OverviewWorkspaceSection(
        workspaceId: workspaceId,
        name: "Workspace",
        windows: [item],
        sectionFrame: card,
        labelFrame: .zero,
        gridFrame: card,
        isActive: true
    )])
    return layout
}

private final class ScriptARCMagnifyEvent: NSEvent {
    private let gesturePhase: Phase
    private let delta: CGFloat

    init(_ phase: Phase, magnification: CGFloat = 0) {
        gesturePhase = phase
        delta = magnification
        super.init()
    }

    required init?(coder _: NSCoder) {
        nil
    }

    override var type: EventType {
        .magnify
    }

    override var phase: Phase {
        gesturePhase
    }

    override var magnification: CGFloat {
        delta
    }
}

@MainActor
private func measureWorkspaceSwipe(in directory: URL) async throws {
    let sourceWindows = 3
    let fingerStep = 120.0
    let eventInterval: TimeInterval = 1.0 / 120
    let fixture = try ScriptARCSwipeFixture(
        directory: directory, frame: CGRect(x: 0, y: 0, width: 1600, height: 900), sourceWindows: sourceWindows
    )
    let refresh = fixture.controller.layoutRefreshController
    var now: TimeInterval = 1
    let swipe = WorkspaceSwipePresentation(
        refreshController: refresh, previewSurface: fixture.preview, mediaTimeProvider: { now }
    )
    refresh.workspaceSwipe = swipe
    defer { fixture.stop(swipe) }
    guard swipe.makePreparation(monitorId: fixture.monitor.id)?.source.items.count == sourceWindows else {
        throw ScriptARCError("The swipe audit's source windows are missing from its preparation")
    }
    let slide = SpringAnimation(
        from: 0, to: 1, startTime: 0,
        config: fixture.controller.motionPolicy.snapshot().scaled(WorkspaceSwipeMotion.springConfig)
    ).duration
    let displayId = fixture.monitor.displayId
    for report in [false, true] {
        let start = now
        _ = swipe.prepare(monitorId: fixture.monitor.id, timestamp: start)
        await fixture.preview.sourceSnapshotTask?.value
        guard swipe.begin(axis: .vertical, cumulative: fingerStep, timestamp: start) else {
            throw ScriptARCError("The audited swipe did not show its preview")
        }
        precondition(swipe.update(cumulative: fingerStep * 2, timestamp: start + eventInterval))
        measureGestureStep(route: "native/swipe-update", report: report) {
            swipe.update(cumulative: fingerStep * 3, timestamp: start + eventInterval * 2)
        }
        precondition(swipe.flight?.phase == .tracking, "The audited swipe stopped tracking")
        now = start + eventInterval * 3
        precondition(swipe.release(timestamp: now, allowFlick: false), "The audited swipe did not release")
        swipe.tick(displayId: displayId, timestamp: now + slide / 4)
        measureGestureStep(route: "native/swipe-tick", report: report) {
            swipe.tick(displayId: displayId, timestamp: now + slide / 2)
            return true
        }
        precondition(swipe.flight?.phase == .settling, "The audited swipe settled before its measured frame")
        swipe.cancelAll(reason: "audit")
        now += slide
    }
}

@MainActor
private struct ScriptARCSwipeFixture {
    let controller: WMController
    let monitor: Monitor
    let preview: WorkspaceSwipePreview
    let capture: OverviewThumbnailCapture

    init(directory: URL, frame: CGRect, sourceWindows: Int) throws {
        let monitor = try gestureMonitor(93_032, frame: frame, name: "Swipe audit")
        let controller = try gestureController(in: directory, monitor: monitor)
        controller.motionPolicy.animationsEnabled = true
        controller.layoutRefreshController.displayLinkActivationForTests = { _ in true }
        let manager = controller.workspaceManager
        guard let source = manager.workspaceId(for: "1", createIfMissing: true),
              manager.workspaceId(for: "2", createIfMissing: true) != nil,
              manager.setActiveWorkspace(source, on: monitor.id)
        else { throw ScriptARCError("Missing workspaces for the swipe audit") }
        guard let image = CGContext(
            data: nil, width: Int(frame.width), height: Int(frame.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage() else { throw ScriptARCError("Missing display image for the swipe audit") }
        let wallpaper = OverviewWallpaperCache(captureWallpaper: { _ in image })
        wallpaper.desktopImageURL = { _ in nil }
        let capture = OverviewThumbnailCapture(consumer: .workspaceSwipe, hasCaptureAccess: { false })
        preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
            backdrop: WorkspaceSwipeBackdrop(wallpaperCache: wallpaper), hasCaptureAccess: { true },
            captureDisplay: { _, _ in image }
        )
        try addSwipeWindows(sourceWindows, to: source, in: controller, frame: frame)
        self.controller = controller
        self.monitor = monitor
        self.capture = capture
    }

    func stop(_ swipe: WorkspaceSwipePresentation) {
        swipe.cancelAll(reason: "audit")
        preview.stop()
        capture.clear()
        controller.axEventHandler.cleanup()
        controller.layoutRefreshController.resetState()
        controller.axManager.cleanup()
    }
}

@MainActor
private func addSwipeWindows(
    _ count: Int, to workspace: WorkspaceDescriptor.ID, in controller: WMController, frame: CGRect
) throws {
    let pid: pid_t = 764_941
    let manager = controller.workspaceManager
    controller.niriLayoutHandler.enableNiriLayout()
    guard let engine = controller.niriEngine else { throw ScriptARCError("Missing Niri engine for the swipe audit") }
    let width = frame.width / CGFloat(count)
    for index in 0 ..< count {
        let windowId = Int(pid) + 1 + index
        let token = manager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid, windowId: windowId, to: workspace
        )
        manager.setCachedConstraints(.unconstrained, for: token)
        let node = engine.addWindow(token: token, to: workspace, afterSelection: nil)
        manager.withNiriViewportState(for: workspace) { $0.selectedNodeId = node.id }
        controller.axManager.confirmFrameWrite(
            for: windowId,
            frame: CGRect(x: frame.minX + width * CGFloat(index), y: frame.minY, width: width, height: frame.height)
        )
    }
}
