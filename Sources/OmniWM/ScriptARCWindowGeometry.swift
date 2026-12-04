// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ScriptARCCounters

@MainActor
func measureWindowGeometryEvents(in directory: URL, dormantOnly: Bool = false) async throws {
    for route in WindowGeometryAudit.Route.allCases where !dormantOnly || route.dormant {
        if route == .dormantTiled {
            // Warm the native release and correction paths with a separate fixture.
            let warmupLocation = directory.appendingPathComponent("geometry-dormant-tiled-warmup")
            let warmup = try WindowGeometryAudit(in: warmupLocation, route: route, reportsCounters: false)
            defer { warmup.close() }
            try await warmup.measure(in: warmupLocation)
        }
        let location = directory.appendingPathComponent(route.name)
        let audit = try WindowGeometryAudit(in: location, route: route)
        defer { audit.close() }
        try await audit.measure(in: location)
    }
}

@MainActor
private final class WindowGeometryAudit {
    private static let bundleId = "test.omniwm.geometry"

    enum Route: String, CaseIterable {
        case dormant
        case dormantFloating = "dormant-floating"
        case dormantTiled = "dormant-tiled"
        case appMove = "app-move"
        case own
        case floatingDrag = "floating-drag"
        case tiledDrag = "tiled-drag"

        var name: String {
            "geometry/" + rawValue
        }

        var dormant: Bool {
            self == .dormant || self == .dormantFloating || self == .dormantTiled
        }

        var floating: Bool {
            self == .floatingDrag || self == .dormantFloating
        }

        var tiled: Bool {
            self == .tiledDrag || self == .dormantTiled
        }

        var callbacks: UInt32 {
            self == .appMove || self == .floatingDrag || self == .tiledDrag ? 1 : 0
        }

        var control: String {
            if floating { return Route.dormantFloating.name }
            if tiled { return Route.dormantTiled.name }
            return Route.dormant.name
        }
    }

    struct Queries {
        var observations: UInt64 = 0
        var nativeDrag: UInt64 = 0
        var nativeFrame: UInt64 = 0
    }

    private let fixture: ScriptARCFixture
    private let route: Route
    private let reportsCounters: Bool
    private let token: WindowToken
    private let initialFrame: CGRect
    private let motion: CGFloat
    private let samples: [CGFloat] = [0.25, 0.5, 1]
    private var sampledFrame: CGRect
    private var queries = Queries()
    private var observing: Bool {
        fixture.script.callbackQueue != nil
    }

    private var controller: WMController {
        fixture.controller
    }

    private var handler: AXEventHandler {
        controller.axEventHandler
    }

    private var mouse: MouseEventHandler {
        controller.mouseEventHandler
    }

    private var windowId: UInt32 {
        UInt32(token.windowId)
    }

    init(in directory: URL, route: Route, reportsCounters: Bool = true) throws {
        let registry = OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator())
        let fixture = try ScriptARCFixture(directory: directory, snapshotRows: 4, ownedWindowRegistry: registry)
        self.fixture = fixture
        self.route = route
        self.reportsCounters = reportsCounters
        token = fixture.snapshotCachedTitleToken
        let controller = fixture.controller
        let manager = controller.workspaceManager
        guard let workspace = manager.workspace(for: token), let monitor = manager.monitor(for: workspace) else {
            throw ScriptARCError("Missing geometry audit workspace")
        }
        initialFrame = CGRect(
            x: monitor.frame.width / 8, y: monitor.frame.height / 8,
            width: monitor.frame.width / 4, height: monitor.frame.height / 4
        )
        sampledFrame = initialFrame
        motion = min(initialFrame.width, initialFrame.height) / 4
        _ = manager.setWindowMode(route.floating ? .floating : .tiling, for: token)
        controller.settings.pointer.enabled = false
        controller.appInfoCache.evict(pid: token.pid)
        _ = controller.appInfoCache.info(for: token.pid) { _ in
            .init(name: nil, bundleId: Self.bundleId, icon: nil, activationPolicy: .regular)
        }
        controller.layoutRefreshController.layoutState.isRefreshSuspendedForLockScreen = true
        controller.layoutRefreshController.layoutState.isIncrementalRefreshInProgress = true
        controller.hasStartedServices = route.tiled
        installSyntheticQueries()
    }

    private func installSyntheticQueries() {
        handler.frameObservations.ownsWindow = { _ in false }
        handler.frameObservations.observedFrame = { [unowned self] entry in
            precondition(entry.token == token)
            return sampledFrame
        }
        handler.frameObservations.scriptFrameTransform = { $0 }
        handler.frameObservations.query = { [unowned self] id in
            queries.observations += 1
            return windowInfo(id: id)
        }
        handler.frameObservations.nativeDragQuery = { [unowned self] id in
            queries.nativeDrag += 1
            return windowInfo(id: id)
        }
        mouse.nativeWindowFrameProvider = { [unowned self] ref in
            precondition(ref.windowId == token.windowId)
            queries.nativeFrame += 1
            return sampledFrame
        }
        mouse.nativeWindowFrameFallbackProvider = { _ in preconditionFailure("Live AX fallback in geometry audit") }
        mouse.pressedMouseButtonsProvider = { 0 }
        mouse.topmostWindowIdProvider = { _ in nil }
        mouse.titleBarHitProvider = { _, _ in nil }
    }

    private func windowInfo(id: UInt32) -> WindowServerInfo {
        precondition(id == windowId)
        return WindowServerInfo(id: id, pid: token.pid, level: 0, frame: sampledFrame)
    }

    func close() {
        fixture.script.stop()
        controller.hasStartedServices = false
        handler.cancelFrameObservations()
        controller.layoutRefreshController.resetState()
    }

    func measure(in directory: URL) async throws {
        try await fixture.loadMissingScript(in: directory)
        if !route.dormant { try await subscribe() }
        let captures = ConfigScriptSnapshot.captures
        handler.handleFrameChanged(windowId: windowId)
        await handler.frameObservations.byWindowId[windowId]?.task.value
        assertQuiet()
        if route.floating || route.tiled {
            try await measureDrag()
        } else {
            try await measureObservation()
        }
        precondition(ConfigScriptSnapshot.captures == captures)
    }

    private func subscribe() async throws {
        let queue = try await fixture.acceptTitleScript("""
        local count = 0
        omniwm.on("window.moved", function(e)
            count += 1
            assert(count == \(route.callbacks))
            assert(e.id and e.bundleId == "\(Self.bundleId)" and e.missed == 0 and e.previousFrame)
            assert(e.previousFrame.x == \(initialFrame.minX) and e.previousFrame.y == \(initialFrame.minY))
            assert(e.frame.x == \(finalFrame.minX) and e.frame.y == \(finalFrame.minY))
            assert(e.frame.width == e.previousFrame.width and e.frame.height == e.previousFrame.height)
        end)
        omniwm.on("window.resized", function() error("unexpected resize") end)
        """)
        await queue.waitForAuditPark()
    }

    private func assertQuiet() {
        if let queue = fixture.script.callbackQueue {
            precondition(queue.isParked && !queue.hasPendingWork, "Premature geometry event for \(route.name)")
            precondition(fixture.script.diagnostic == nil, fixture.script.diagnostic ?? "")
        }
    }

    private var finalFrame: CGRect {
        initialFrame.offsetBy(dx: motion, dy: motion)
    }

    private func measureObservation() async throws {
        let query = queries
        let generation = handler.frameObservations.nextGeneration
        sampledFrame = finalFrame
        if route == .own { controller.axManager.confirmFrameWrite(for: token.windowId, frame: sampledFrame) }
        script_arc_begin()
        handler.handleFrameChanged(windowId: windowId)
        script_arc_end()
        try await finishMeasurement()
        report(since: query, generation: generation, observations: 1, nativeDrags: 0, nativeFrames: 0)
    }

    private func measureDrag() async throws {
        let press = CGPoint(x: initialFrame.midX, y: initialFrame.maxY - FrameTolerance.frameWrite)
        if route.tiled { controller.axManager.confirmFrameWrite(for: token.windowId, frame: initialFrame) }
        admitPress(at: press)
        let beforeSamples = queries
        let generation = handler.frameObservations.nextGeneration
        for sample in samples {
            let location = CGPoint(x: press.x + motion * sample, y: press.y + motion * sample)
            mouse.dispatchMouseDragged(at: location)
            sampledFrame = initialFrame.offsetBy(dx: motion * sample, dy: motion * sample)
            handler.handleFrameChanged(windowId: windowId)
            await handler.frameObservations.byWindowId[windowId]?.task.value
            assertQuiet()
        }
        let count = UInt64(samples.count)
        let observations = route.floating ? count : 0
        let nativeDrags = route.tiled ? count : 0
        precondition(queries.observations - beforeSamples.observations == observations)
        precondition(queries.nativeDrag - beforeSamples.nativeDrag == nativeDrags)
        precondition(handler.frameObservations.nextGeneration - generation == observations)
        let beforeRelease = queries
        let releaseGeneration = handler.frameObservations.nextGeneration
        let location = CGPoint(x: press.x + motion, y: press.y + motion)
        script_arc_begin()
        mouse.dispatchMouseUp(at: location)
        script_arc_end()
        try await finishMeasurement()
        let terminalObservations: UInt64 = route == .floatingDrag ? 1 : 0
        let terminalNativeFrames: UInt64 = route.tiled ? 1 : 0
        report(
            since: beforeRelease, generation: releaseGeneration, observations: terminalObservations,
            nativeDrags: 0, nativeFrames: terminalNativeFrames
        )
        if route == .floatingDrag {
            handler.handleFrameChanged(windowId: windowId)
            await handler.frameObservations.byWindowId[windowId]?.task.value
            assertQuiet()
        }
    }

    private func admitPress(at press: CGPoint) {
        if observing {
            let generation = controller.scriptGeometryObserver!.geometryGeneration
            mouse.dispatchMouseDown(
                at: press, modifiers: [], windowIdUnderPointer: token.windowId,
                scriptGeometryPress: .init(generation: generation, timestamp: 1, windowID: token.windowId)
            )
        } else {
            mouse.dispatchMouseDown(at: press, modifiers: [], windowIdUnderPointer: token.windowId)
        }
    }

    private func finishMeasurement() async throws {
        let task = handler.frameObservations.byWindowId[windowId]?.task
        if let task { script_arc_follow_main_task(unsafeBitCast(task, to: UnsafeRawPointer.self)) }
        let queue = fixture.script.callbackQueue
        if let queue, route.callbacks != 0 {
            let worker = queue.worker!
            script_arc_follow(unsafeBitCast(worker, to: UnsafeRawPointer.self), false)
        }
        await task?.value
        await queue?.waitForAuditPark()
        withExtendedLifetime(task) { script_arc_finish() }
        if let diagnostic = fixture.script.diagnostic { throw ScriptARCError(diagnostic) }
        assertQuiet()
        if reportsCounters {
            script_arc_report(route.name, route.control, route.callbacks)
        } else {
            script_arc_validate_sample(route.callbacks)
        }
    }

    private func report(
        since queriesBefore: Queries,
        generation: UInt64,
        observations: UInt64,
        nativeDrags: UInt64,
        nativeFrames: UInt64
    ) {
        let tasks = handler.frameObservations.nextGeneration - generation
        let deferred = queries.observations - queriesBefore.observations
        let drags = queries.nativeDrag - queriesBefore.nativeDrag
        let frames = queries.nativeFrame - queriesBefore.nativeFrame
        if reportsCounters {
            print("queries/\(route.name) tasks=\(tasks) deferred=\(deferred) drag=\(drags) terminal=\(frames)")
        }
        precondition(tasks == observations && deferred == observations)
        precondition(drags == nativeDrags && frames == nativeFrames)
    }
}
