// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class ConfigScriptPointerGeometryTests: XCTestCase {
    private enum ReleaseOrder: Equatable {
        case allNotificationsBeforeRelease
        case finalNotificationAfterRelease
        case dirtyObservationAndLateNotification
    }

    private struct PendingQuery: Sendable {
        let windowID: UInt32
        let respond: CheckedContinuation<WindowServerInfo?, Never>
    }

    func testFloatingDragPublishesOnlyAtReleaseAfterAllNotifications() async throws {
        try await checkFloatingDrag(.allNotificationsBeforeRelease)
    }

    func testFloatingDragQueriesTheFinalFrameBeforeItsLateNotification() async throws {
        try await checkFloatingDrag(.finalNotificationAfterRelease)
    }

    func testFloatingDragDropsADirtyPreReleaseQueryAndALateDuplicate() async throws {
        try await checkFloatingDrag(.dirtyObservationAndLateNotification)
    }

    func testAnnotatedDragResolvesAnUnmanagedSessionTargetAndKeepsThePressedWindowQuiet() throws {
        let fixture = try makeFixture()
        let registration = ConfigScriptEventObservers(controller: fixture.controller, kinds: [.windowMoved]) { _, _ in
            XCTFail("A press or stale drag cannot publish geometry")
        }
        defer { registration.stop() }
        let generation = registration.geometryGeneration
        let pressTime: CGEventTimestamp = 12
        let handler = fixture.controller.mouseEventHandler
        _ = handler.dispatchMouseDown(
            at: fixture.start.center,
            modifiers: [],
            scriptGeometryPress: .init(
                generation: generation, timestamp: pressTime, windowID: fixture.token.windowId + 1
            )
        )
        let target = fixture.middle.center
        XCTAssertFalse(handler.blocksScriptGeometryObservation(for: fixture.token, generation: generation))
        handler.dispatchAnnotatedLeftMouseDragged(
            at: target, windowIdUnderPointer: fixture.token.windowId, timestamp: pressTime - 1
        )
        XCTAssertFalse(handler.blocksScriptGeometryObservation(for: fixture.token, generation: generation))
        handler.dispatchAnnotatedLeftMouseDragged(
            at: target, windowIdUnderPointer: fixture.token.windowId, timestamp: pressTime
        )
        XCTAssertTrue(handler.blocksScriptGeometryObservation(for: fixture.token, generation: generation))
        handler.dispatchMouseDragged(at: target)
        XCTAssertTrue(handler.state.leftPressWasDragged)
        registration.stop()
        handler.dispatchMouseUp(at: target)
        XCTAssertNil(fixture.controller.axEventHandler.frameObservations.byWindowId[fixture.windowID])
    }

    private func checkFloatingDrag(_ order: ReleaseOrder) async throws {
        let fixture = try makeFixture()
        let handler = fixture.controller.mouseEventHandler
        var events: [ConfigScriptEventPayload.Edge?] = []
        let registration = ConfigScriptEventObservers(
            controller: fixture.controller,
            kinds: [.windowMoved, .windowResized]
        ) {
            kind, payload in
            XCTAssertEqual(kind, .windowMoved)
            events.append(payload.edge)
        }
        let (stream, source) = AsyncStream<PendingQuery>.makeStream()
        defer {
            source.finish()
            registration.stop()
        }
        fixture.controller.axEventHandler.frameObservations.query = { windowID in
            await withCheckedContinuation { source.yield(.init(windowID: windowID, respond: $0)) }
        }
        var pending = stream.makeAsyncIterator()
        fixture.notify()
        try await fixture.finishQuery(at: fixture.start, pending: &pending)
        fixture.press(generation: registration.geometryGeneration)
        handler.dispatchMouseDragged(at: fixture.middle.center)
        fixture.notify()
        let held: (PendingQuery, Task<Void, Never>)?
        if order == .dirtyObservationAndLateNotification {
            held = try await fixture.takeQuery(pending: &pending)
        } else {
            held = nil
            try await fixture.finishQuery(at: fixture.middle, pending: &pending)
        }
        if order == .allNotificationsBeforeRelease {
            fixture.notify()
            try await fixture.finishQuery(at: fixture.end, pending: &pending)
        }
        XCTAssertTrue(events.isEmpty)

        handler.dispatchMouseUp(at: fixture.end.center)
        if let (query, task) = held {
            XCTAssertEqual(fixture.currentObservation?.needsRequery, true)
            await fixture.finishQuery(query, task: task, at: fixture.middle)
            XCTAssertTrue(events.isEmpty)
        }
        try await fixture.finishQuery(at: fixture.end, pending: &pending)
        let expected: [ConfigScriptEventPayload.Edge?] = [.geometry(frame: fixture.end, previousFrame: fixture.start)]
        XCTAssertEqual(events, expected)
        if order != .allNotificationsBeforeRelease {
            fixture.notify()
            try await fixture.finishQuery(at: fixture.end, pending: &pending)
            XCTAssertEqual(events, expected)
        }
        XCTAssertNil(fixture.currentObservation)
    }

    private func makeFixture() throws -> FloatingScene {
        let controller = InputControllerTestSupport.controller(for: self)
        let displayID: CGDirectDisplayID = 431
        let frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let monitor = Monitor(
            id: .init(displayId: displayID), displayId: displayID, frame: frame, visibleFrame: frame,
            hasNotch: false, name: "Geometry fixture"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspace = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        let token = WindowToken(pid: pid_t.max, windowId: Int(pid_t.max))
        _ = controller.workspaceManager.addWindow(
            WindowAdmissionTestSupport.axRef(for: token),
            pid: token.pid, windowId: token.windowId, to: workspace, mode: .floating
        )
        let scene = FloatingScene(controller: controller, token: token, start: frame.insetBy(dx: 320, dy: 240))
        controller.axEventHandler.frameObservations.scriptFrameTransform = { $0 }
        controller.axEventHandler.frameObservations.observedFrame = { _ in nil }
        return scene
    }

    @MainActor
    private struct FloatingScene {
        let controller: WMController
        let token: WindowToken
        let start: CGRect

        var middle: CGRect {
            start.offsetBy(dx: start.width / 6, dy: 0)
        }

        var end: CGRect {
            start.offsetBy(dx: start.width / 3, dy: 0)
        }

        var windowID: UInt32 {
            UInt32(token.windowId)
        }

        var currentObservation: AXEventHandler.FrameObservation? {
            controller.axEventHandler.frameObservations.byWindowId[windowID]
        }

        func press(generation: UInt64) {
            _ = controller.mouseEventHandler.receiveTapMouseDown(
                at: start.center,
                modifiers: [],
                queuedLeftPress: .init(
                    location: start.center, modifiers: [], timestamp: 0, windowServerFrames: [:],
                    scriptGeometryGeneration: generation, scriptGeometryWindowID: windowID
                )
            )
        }

        func notify() {
            controller.axEventHandler.handleCGSEvent(.frameChanged(windowId: windowID))
        }

        func finishQuery(at frame: CGRect, pending: inout AsyncStream<PendingQuery>.Iterator) async throws {
            let (query, task) = try await takeQuery(pending: &pending)
            await finishQuery(query, task: task, at: frame)
        }

        func takeQuery(pending: inout AsyncStream<PendingQuery>.Iterator) async throws -> (PendingQuery, Task<
            Void,
            Never
        >) {
            let task = try XCTUnwrap(currentObservation?.task)
            let query = await pending.next(isolation: #isolation)
            return (try XCTUnwrap(query), task)
        }

        func finishQuery(_ request: PendingQuery, task: Task<Void, Never>, at frame: CGRect) async {
            request.respond.resume(returning: WindowServerInfo(id: windowID, pid: token.pid, level: 0, frame: frame))
            await task.value
            XCTAssertEqual(request.windowID, windowID)
        }
    }
}
