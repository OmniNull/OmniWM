// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ConfigScriptGeometryObservationTests: XCTestCase {
    func testDirtyExternalSampleOnlyPublishesFinalCleanGeometry() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        await fixture.observe(fixture.initialFrame)

        let moved = fixture.moved(fixture.initialFrame)
        let terminal = fixture.resized(moved)
        try await fixture.observeCoalescing([moved, terminal])

        XCTAssertEqual(fixture.events, [
            Observation(.windowMoved, frame: terminal, previous: fixture.initialFrame),
            Observation(.windowResized, frame: terminal, previous: fixture.initialFrame)
        ])
    }

    func testConfirmedOwnMoveAdvancesBaselineBeforeAppResize() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        await fixture.observe(fixture.initialFrame)

        let moved = fixture.moved(fixture.initialFrame)
        let resized = fixture.resized(moved)
        fixture.controller.axManager.confirmFrameWrite(for: fixture.token.windowId, frame: moved)
        try await fixture.observeCoalescing([moved, resized])

        XCTAssertEqual(fixture.events, [Observation(.windowResized, frame: resized, previous: moved)])
    }

    func testCleanWholeFrameEchoAdvancesBaselineWhileWriteIsPending() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        await fixture.observe(fixture.initialFrame)

        let moved = fixture.moved(fixture.initialFrame)
        let ax = fixture.controller.axManager
        XCTAssertNotNil(ax.stageFrameWrite(for: .init(pid: fixture.token.pid, window: fixture.axRef, frame: moved)))
        await fixture.observe(moved)
        XCTAssertTrue(fixture.events.isEmpty)

        _ = ax.frameLedger.cancelFrameJob(windowId: fixture.token.windowId)
        ax.confirmFrameWrite(for: fixture.token.windowId, frame: moved)
        let resized = fixture.resized(moved)
        await fixture.observe(resized)
        XCTAssertEqual(fixture.events, [Observation(.windowResized, frame: resized, previous: moved)])
    }

    func testUnknownAndScrolledFramesInvalidateWithoutPublishing() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        await fixture.observe(fixture.initialFrame)
        await fixture.observe(nil)
        let reseeded = fixture.moved(fixture.initialFrame)
        await fixture.observe(reseeded)
        XCTAssertTrue(fixture.events.isEmpty)

        let scrolled = fixture.moved(reseeded)
        let niri = fixture.controller.niriLayoutHandler
        let displayID = CGDirectDisplayID(fixture.windowId)
        XCTAssertTrue(niri.registerScrollAnimation(fixture.workspaceId, on: displayID))
        await fixture.observe(scrolled)
        XCTAssertNil(fixture.task)
        niri.scrollAnimationByDisplay[displayID] = nil

        await fixture.observe(scrolled)
        XCTAssertTrue(fixture.events.isEmpty)
        let external = fixture.moved(scrolled)
        await fixture.observe(external)
        XCTAssertEqual(fixture.events, [Observation(.windowMoved, frame: external, previous: scrolled)])
    }

    func testParkedFramesNeverBecomeVisibleGeometry() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        await fixture.observe(fixture.initialFrame)

        let manager = fixture.controller.workspaceManager
        manager.setHiddenState(
            HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: .layoutTransient(.right)),
            for: fixture.token
        )
        let parked = fixture.moved(fixture.initialFrame)
        await fixture.observe(parked)
        XCTAssertTrue(fixture.events.isEmpty)

        manager.setHiddenState(nil, for: fixture.token)
        let revealed = fixture.moved(parked)
        await fixture.observe(revealed)
        XCTAssertTrue(fixture.events.isEmpty)
        let external = fixture.resized(revealed)
        await fixture.observe(external)
        XCTAssertEqual(fixture.events, [Observation(.windowResized, frame: external, previous: revealed)])
    }

    func testConcealmentRetiresAnInflightGeometrySampleAcrossReshow() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        await fixture.observe(fixture.initialFrame)

        let inFlightFrame = fixture.moved(fixture.initialFrame)
        let gate = QueryGate()
        let info = fixture.info(inFlightFrame)
        fixture.handler.frameObservations.query = { _ in await gate.wait(with: info) }
        fixture.start()
        let task = try XCTUnwrap(fixture.task)
        await gate.started()

        let manager = fixture.controller.workspaceManager
        manager.setAppHidden(true, pid: fixture.token.pid, source: .ax)
        manager.setAppHidden(false, pid: fixture.token.pid, source: .ax)
        gate.finish()
        await task.value
        XCTAssertTrue(fixture.events.isEmpty)

        let firstClean = fixture.moved(inFlightFrame)
        await fixture.observe(firstClean)
        XCTAssertTrue(fixture.events.isEmpty)
        let external = fixture.moved(firstClean)
        await fixture.observe(external)
        XCTAssertEqual(fixture.events, [Observation(.windowMoved, frame: external, previous: firstClean)])
    }

    func testAnInflightGeometrySampleOnlyReachesRecipesSubscribedWhenItStarted() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        fixture.register(recipeOrder: 0)
        await fixture.observe(fixture.initialFrame)
        let first = fixture.moved(fixture.initialFrame)
        fixture.queue([first])
        fixture.start()
        let task = try XCTUnwrap(fixture.task)
        var observed: [Observation] = []
        let new = ConfigScriptEventObservers(
            controller: fixture.controller, kinds: [.windowMoved], recipeOrder: 1
        ) { kind, payload in
            observed.append(Observation(kind, edge: payload.edge))
        }
        defer { new.stop() }

        await task.value
        XCTAssertEqual(fixture.events, [Observation(.windowMoved, frame: first, previous: fixture.initialFrame)])
        XCTAssertTrue(observed.isEmpty)

        let second = fixture.moved(first)
        await fixture.observe(second)
        let next = Observation(.windowMoved, frame: second, previous: first)
        XCTAssertEqual(fixture.events.last, next)
        XCTAssertEqual(observed, [next])
    }

    func testRetiredRegistrationCannotSeedReplacementFromInflightQuery() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        await fixture.observe(fixture.initialFrame)
        let oldFrame = fixture.moved(fixture.initialFrame)
        fixture.queue([oldFrame])
        fixture.start()
        let task = try XCTUnwrap(fixture.task)
        fixture.register()
        await task.value

        let firstClean = fixture.moved(oldFrame)
        await fixture.observe(firstClean)
        XCTAssertTrue(fixture.events.isEmpty)
        let external = fixture.moved(firstClean)
        await fixture.observe(external)
        XCTAssertEqual(fixture.events, [Observation(.windowMoved, frame: external, previous: firstClean)])
    }
}

private struct Observation: Equatable {
    let kind: ConfigScriptEventKind
    let edge: ConfigScriptEventPayload.Edge?

    init(_ kind: ConfigScriptEventKind, edge: ConfigScriptEventPayload.Edge?) {
        self.kind = kind
        self.edge = edge
    }

    init(_ kind: ConfigScriptEventKind, frame: CGRect, previous: CGRect) {
        self.init(kind, edge: .geometry(frame: frame, previousFrame: previous))
    }
}

@MainActor
private final class Fixture {
    let token = WindowToken(pid: 80_971, windowId: 80_972)
    let initialFrame = CGRect(x: 80, y: 100, width: 640, height: 480)
    let controller: WMController
    let workspaceId: WorkspaceDescriptor.ID
    let axRef: AXWindowRef
    var observation: ConfigScriptEventObservers?
    private(set) var events: [Observation] = []

    var handler: AXEventHandler {
        controller.axEventHandler
    }

    var windowId: UInt32 {
        UInt32(token.windowId)
    }

    var task: Task<Void, Never>? {
        handler.frameObservations.byWindowId[windowId]?.task
    }

    init() throws {
        controller = WindowAdmissionTestSupport.controller()
        workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        axRef = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
        controller.layoutRefreshController.layoutState.isRefreshSuspendedForLockScreen = true
        handler.frameObservations.scriptFrameTransform = { $0 }
        handler.frameObservations.observedFrame = { _ in nil }
        register()
    }

    func register(recipeOrder: Int? = nil) {
        observation?.stop()
        observation = ConfigScriptEventObservers(
            controller: controller, kinds: [.windowMoved, .windowResized], recipeOrder: recipeOrder
        ) {
            [weak self] kind, payload in
            self?.events.append(Observation(kind, edge: payload.edge))
        }
    }

    func stop() {
        observation?.stop()
        handler.cleanup()
        controller.layoutRefreshController.resetState()
    }

    func moved(_ frame: CGRect) -> CGRect {
        frame.offsetBy(dx: initialFrame.width / 8, dy: initialFrame.height / 8)
    }

    func resized(_ frame: CGRect) -> CGRect {
        CGRect(
            origin: frame.origin,
            size: CGSize(width: frame.width + initialFrame.width / 4, height: frame.height)
        )
    }

    func info(_ frame: CGRect) -> WindowServerInfo {
        WindowServerInfo(id: windowId, pid: token.pid, level: 0, frame: frame)
    }

    func queue(_ frames: [CGRect]) {
        var pending = frames.map(info).makeIterator()
        handler.frameObservations.query = { _ in pending.next() }
    }

    func start() {
        handler.handleFrameChanged(windowId: windowId)
    }

    func observe(_ frame: CGRect?) async {
        queue(frame.map { [$0] } ?? [])
        start()
        await task?.value
    }

    func observeCoalescing(_ frames: [CGRect]) async throws {
        queue(frames)
        start()
        let first = try XCTUnwrap(task)
        for _ in frames.dropFirst() {
            start()
        }
        await first.value
        await task?.value
    }
}

@MainActor
private final class QueryGate {
    private let intake = AsyncStream<Void>.makeStream()
    private var continuation: CheckedContinuation<Void, Never>?

    func wait(with info: WindowServerInfo) async -> WindowServerInfo {
        await withCheckedContinuation {
            continuation = $0
            intake.continuation.finish()
        }
        return info
    }

    func started() async {
        var events = intake.stream.makeAsyncIterator()
        _ = await events.next()
    }

    func finish() {
        continuation?.resume()
        continuation = nil
    }
}
