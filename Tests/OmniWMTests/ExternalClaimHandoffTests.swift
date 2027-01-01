// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMExternalClaims
import XCTest

@MainActor
final class ExternalClaimHandoffTests: XCTestCase {
    private typealias Window = NiriInitialPlacementFixture.Window

    private func snapshot(
        for window: Window, producers: [UUID], session: UUID = UUID(), revision: UInt64 = 1
    ) throws -> ClaimSnapshot {
        let process = try XCTUnwrap(ClaimProcess(livePID: getpid()))
        let resource = ClaimedWindow(id: window.windowId, ownerPID: window.token.pid)
        return ClaimSnapshot(session: session, revision: revision, producers: producers.map {
            ProducerClaims(producerID: $0, process: process, generation: revision, windows: [resource])
        })
    }

    private func platform(for window: Window) -> ClaimPlatform {
        ClaimPlatform(
            screens: { [] },
            inventory: { ids in ids.contains(window.windowId) ? [window.windowId: window.info] : [:] },
            settledInventory: { ids in ids.contains(window.windowId) ? [window.windowId: window.info] : [:] },
            resolve: { id, pid in id == window.windowId && pid == window.token.pid ? window.axRef : nil }
        )
    }

    private func apply(_ snapshot: ClaimSnapshot, to runtime: ExternalClaims) async {
        runtime.snapshot = snapshot
        await runtime.apply(snapshot)
    }

    func testSharedTransferKeepsSiblingAndReturnsOnlyOnFinalWithdrawal() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window()
        let sibling = fixture.window(pid: window.token.pid)
        await fixture.admit(window)
        await fixture.admit(sibling)
        let original = try XCTUnwrap(fixture.manager.entry(for: window.token))
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform(for: window))
        let producers = [UUID(), UUID()]
        let shared = try snapshot(for: window, producers: producers)
        await apply(shared, to: runtime)
        XCTAssertEqual(runtime.windows.bindings[window.token]?.state, .settled)
        XCTAssertNil(fixture.manager.entry(for: window.token))
        XCTAssertNotNil(fixture.manager.entry(for: sibling.token))
        XCTAssertEqual(
            fixture.handler.admissionExclusion(for: window.token, axRef: window.axRef, frame: window.info.frame),
            .externallyHeld
        )
        XCTAssertNil(fixture.handler.admissionExclusion(
            for: sibling.token,
            axRef: sibling.axRef,
            frame: sibling.info.frame
        ))
        let last = try XCTUnwrap(shared.producers.last)
        await apply(.init(session: shared.session, revision: shared.revision + 1, producers: [last]), to: runtime)
        XCTAssertNil(fixture.manager.entry(for: window.token))
        let empty = ClaimSnapshot(session: shared.session, revision: shared.revision + 2, producers: [])
        await apply(empty, to: runtime)
        let returned = try XCTUnwrap(fixture.manager.entry(for: window.token))
        XCTAssertEqual(returned.workspaceId, original.workspaceId)
        XCTAssertEqual(returned.mode, original.mode)
        XCTAssertNil(fixture.handler.externalAdmission)
        XCTAssertTrue(runtime.windows.byID.isEmpty)
        let handle = try XCTUnwrap(fixture.manager.handle(for: window.token))
        await apply(empty, to: runtime)
        XCTAssertEqual(fixture.manager.handle(for: window.token), handle)
    }

    func testDwindleTransferRemovesOnlyTheClaimedLeafAndExcludesItFromProbes() async throws {
        let fixture = try NiriInitialPlacementFixture(layout: .dwindle)
        defer { fixture.stop() }
        let window = fixture.window()
        let sibling = fixture.window(pid: window.token.pid)
        let unmanaged = fixture.window(pid: window.token.pid)
        await fixture.admit(window)
        await fixture.admit(sibling)
        _ = try fixture.plan()
        let engine = try XCTUnwrap(fixture.controller.dwindleEngine)
        XCTAssertTrue(engine.containsWindow(window.token, in: fixture.source))
        XCTAssertTrue(engine.containsWindow(sibling.token, in: fixture.source))
        XCTAssertFalse(fixture.controller.permitsForeignWindowProbe(window.info))
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform(for: window))
        let transfer = try snapshot(for: window, producers: [UUID()])
        await apply(transfer, to: runtime)
        XCTAssertEqual(runtime.windows.bindings[window.token]?.state, .settled)
        XCTAssertNil(fixture.manager.entry(for: window.token))
        XCTAssertFalse(engine.containsWindow(window.token, in: fixture.source))
        XCTAssertNotNil(fixture.manager.entry(for: sibling.token))
        XCTAssertTrue(engine.containsWindow(sibling.token, in: fixture.source))
        XCTAssertFalse(fixture.controller.permitsForeignWindowProbe(window.info))
        XCTAssertFalse(fixture.controller.permitsForeignWindowProbe(sibling.info))
        XCTAssertTrue(fixture.controller.permitsForeignWindowProbe(unmanaged.info))
        await apply(.init(session: transfer.session, revision: transfer.revision + 1, producers: []), to: runtime)
        _ = try fixture.plan()
        XCTAssertTrue(engine.containsWindow(window.token, in: fixture.source))
        XCTAssertTrue(engine.containsWindow(sibling.token, in: fixture.source))
    }

    func testHideIntendedDuringAScrollDoesNotDelayTheHandoff() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window()
        await fixture.admit(window)
        let axManager = fixture.controller.axManager
        axManager.confirmFrameWrite(
            for: window.token.windowId, frame: ScreenCoordinateSpace.toAppKit(rect: window.info.frame)
        )
        fixture.controller.layoutRefreshController.applyLayoutTransientHides(
            [(try XCTUnwrap(fixture.manager.entry(for: window.token)), .left)],
            monitor: fixture.primary, isAnimationTick: true, preserveWorkspaceInactive: false
        )
        XCTAssertNotNil(axManager.parkIntentOrigin(for: window.token.windowId))
        XCTAssertNil(axManager.pendingParkFrameRequest(for: window.token.windowId))
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform(for: window))
        let claim = try snapshot(for: window, producers: [UUID()])

        await apply(claim, to: runtime)

        XCTAssertEqual(runtime.windows.bindings[window.token]?.state, .settled)
        var outcomes = ClaimOutcomes()
        runtime.finishDecisions(claim, outcomes: &outcomes)
        XCTAssertEqual(outcomes.decisions(for: claim).map(\.producerID), claim.producers.map(\.producerID))
        await runtime.stop()
    }

    func testSubmittedParkSuppressesSuccessUntilIndependentFrameObservation() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window()
        await fixture.admit(window)
        let target = ScreenCoordinateSpace.toAppKit(rect: window.info.frame)
        let old = WindowServerInfo(
            id: window.windowId,
            pid: window.token.pid,
            level: window.info.level,
            frame: window.info.frame.offsetBy(dx: target.width, dy: 0)
        )
        var platform = platform(for: window)
        var observed = old
        platform.settledInventory = { _ in [window.windowId: observed] }
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform)
        let snapshot = try snapshot(for: window, producers: [UUID()])
        XCTAssertEqual(fixture.controller.axManager.prepareParkFrameApplications([
            .init(pid: window.token.pid, window: window.axRef, frame: target)
        ]).count, 1)
        await apply(snapshot, to: runtime)
        XCTAssertEqual(runtime.windows.bindings[window.token]?.state, .waitingForFrame)
        var before = ClaimOutcomes()
        runtime.finishDecisions(snapshot, outcomes: &before)
        XCTAssertTrue(before.decisions(for: snapshot).isEmpty)
        observed = window.info
        await apply(snapshot, to: runtime)
        var after = ClaimOutcomes()
        runtime.finishDecisions(snapshot, outcomes: &after)
        XCTAssertEqual(after.decisions(for: snapshot).map(\.producerID), snapshot.producers.map(\.producerID))
        XCTAssertTrue(after.skipped.isEmpty)
        XCTAssertEqual(runtime.windows.bindings[window.token]?.state, .settled)
        await runtime.stop()
    }

    @MainActor
    private final class FrameReadback {
        var info: WindowServerInfo?
    }

    func testTransferRequiresFreshOwnershipAfterIndependentRead() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window()
        await fixture.admit(window)
        let differentProcess = fixture.window().token.pid
        let replaced = WindowServerInfo(
            id: window.windowId, pid: differentProcess, level: window.info.level, frame: window.info.frame
        )
        let readback = FrameReadback()
        var platform = platform(for: window)
        platform.settledInventory = { _ in readback.info.map { [window.windowId: $0] } }
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform)
        let snapshot = try snapshot(for: window, producers: [UUID()])
        for observation in [nil, replaced] {
            readback.info = observation
            await apply(snapshot, to: runtime)
            XCTAssertEqual(runtime.windows.bindings[window.token]?.state, .waitingForFrame)
            var decisions = ClaimOutcomes()
            runtime.finishDecisions(snapshot, outcomes: &decisions)
            XCTAssertTrue(decisions.decisions(for: snapshot).isEmpty)
        }
        readback.info = window.info
        await apply(snapshot, to: runtime)
        XCTAssertEqual(runtime.windows.bindings[window.token]?.state, .settled)
        await runtime.stop()
    }

    func testRepeatedTransfersDoNotAccumulateCloseAnimationsOrRecoverFocus() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window()
        await fixture.admit(window)
        var platform = platform(for: window)
        platform.screens = {
            XCTFail("Window-only requests should leave the display observer alone")
            return []
        }
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform)
        let producer = UUID()
        let session = UUID()
        let refresh = fixture.controller.layoutRefreshController
        var revision: UInt64 = 1
        for _ in ["initial", "repeated"] {
            let claim = try snapshot(for: window, producers: [producer], session: session, revision: revision)
            await apply(claim, to: runtime)
            XCTAssertEqual(runtime.windows.bindings[window.token]?.state, .settled)
            let pending = try XCTUnwrap(refresh.layoutState.pendingRefresh)
            XCTAssertTrue(pending.windowRemovalPayloads.isEmpty)
            XCTAssertTrue(pending.suppressesWindowActivation)
            XCTAssertTrue(pending.affectedWorkspaceIds.contains(fixture.source))
            XCTAssertTrue(runtime.intercept(.cgs(.frameChanged(windowId: window.windowId))))
            revision += 1
            let release = ProducerClaims(
                producerID: producer, process: try XCTUnwrap(claim.producers.first?.process), generation: revision
            )
            await apply(.init(session: session, revision: revision, producers: [release]), to: runtime)
            XCTAssertEqual(fixture.manager.entry(for: window.token)?.workspaceId, fixture.source)
            XCTAssertFalse(runtime.installed)
            XCTAssertNil(fixture.handler.externalAdmission)
            revision += 1
        }
        await runtime.stop()
    }

    func testReleaseOfFocusWatermarkIsRequiredForSuccess() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window()
        let (arrivals, gate) = AsyncStream.makeStream(of: Void.self)
        var finish: (@MainActor () -> Void)?
        let controller = WindowAdmissionTestSupport.controller(windowFocusOperations: WindowFocusOperations(
            activateApp: { _ in }, focusSpecificWindow: { _, _, _ in },
            afterSubmittedFocus: { callback in
                finish = callback
                gate.yield()
                gate.finish()
            }, raiseWindow: { _ in }
        ))
        controller.axEventHandler.windowSubscriptionProvider = { _ in true }
        let runtime = ExternalClaims(controller: controller, platform: platform(for: window))
        let snapshot = try snapshot(for: window, producers: [UUID()])
        runtime.snapshot = snapshot
        let handoff = Task { await runtime.apply(snapshot) }
        var iterator = arrivals.makeAsyncIterator()
        _ = await iterator.next()
        var before = ClaimOutcomes()
        runtime.finishDecisions(snapshot, outcomes: &before)
        XCTAssertTrue(before.decisions(for: snapshot).isEmpty)
        XCTAssertEqual(runtime.windows.bindings[window.token]?.state, .draining)
        try XCTUnwrap(finish)()
        await handoff.value
        XCTAssertEqual(runtime.windows.bindings[window.token]?.state, .settled)
        await runtime.stop()
    }

    func testRetiredIdentityCannotRebindUntilProducerOmitsIt() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window()
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform(for: window))
        let snapshot = try snapshot(for: window, producers: [UUID()])
        await apply(snapshot, to: runtime)
        runtime.retire(window.token)
        var outcomes = ClaimOutcomes()
        let transfers = runtime.prepareWindows(snapshot, controller: fixture.controller, outcomes: &outcomes)
        XCTAssertTrue(transfers.isEmpty)
        XCTAssertEqual(outcomes.skipped.keys.sorted(), snapshot.producers.map(\.producerID))
        XCTAssertFalse(runtime.withhold(window.token, axRef: window.axRef, frame: window.info.frame))
        await runtime.stop()
    }
}

extension ExternalClaimHandoffTests {
    func testPhysicalWindowReturnsOnceWhenWithdrawnWithDisplayStillReserved() async throws {
        try await verifyReturn()
    }

    func testWindowOnClaimedDisplayReturnsOnFirstPhysicalFrameAfterWithdrawal() async throws {
        try await verifyReturn(leftOnClaimedDisplay: \.self)
        try await verifyReturn(leftOnClaimedDisplay: \.unsizedAtCenter)
    }

    private func verifyReturn(leftOnClaimedDisplay frame: KeyPath<CGRect, CGRect>? = nil) async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window(on: fixture.primary)
        await fixture.admit(window)
        let original = try XCTUnwrap(fixture.manager.entry(for: window.token))
        let display = display(fixture.secondary)
        let observation = FrameReadback()
        observation.info = window.info
        var platform = platform(for: window)
        platform.inventory = { _ in
            guard let info = observation.info else { return [:] }
            return [window.windowId: info]
        }
        platform.screens = { [display] }
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform)
        let session = UUID()
        let owner = UUID()
        let process = try XCTUnwrap(ClaimProcess(livePID: getpid()))
        func publication(_ generation: UInt64, windows: [ClaimedWindow]) -> ClaimSnapshot {
            let claim = ProducerClaims(
                producerID: owner, process: process, generation: generation,
                displays: [display.identity], windows: windows
            )
            return ClaimSnapshot(session: session, revision: generation, producers: [claim])
        }
        let resource = ClaimedWindow(id: window.windowId, ownerPID: window.token.pid)
        let transfer = publication(1, windows: [resource])
        await apply(transfer, to: runtime)
        let spare = publication(transfer.revision + 1, windows: [resource])
        await apply(spare, to: runtime)
        XCTAssertNil(fixture.manager.entry(for: window.token))
        XCTAssertEqual(fixture.handler.admissionExclusion(
            for: window.token, axRef: window.axRef, frame: window.info.frame
        ), .externallyHeld)
        let returned = publication(spare.revision + 1, windows: [])
        if let frame {
            observation.info = WindowServerInfo(
                id: window.windowId, pid: window.token.pid, level: window.info.level,
                frame: display.windowServerFrame[keyPath: frame]
            )
        }
        await apply(returned, to: runtime)
        if frame != nil {
            XCTAssertNil(fixture.manager.entry(for: window.token))
            XCTAssertEqual(runtime.windows.bindings[window.token]?.state, .returning)
            XCTAssertFalse(fixture.controller.permitsForeignWindowProbe(window.info))
            observation.info = window.info
            XCTAssertTrue(runtime.intercept(.cgs(.frameChanged(windowId: window.windowId))))
            let scheduled = try XCTUnwrap(runtime.scheduled)
            await scheduled.value
            XCTAssertFalse(runtime.intercept(.cgs(.frameChanged(windowId: window.windowId))))
        }
        let handle = try XCTUnwrap(fixture.manager.handle(for: window.token))
        XCTAssertEqual(fixture.manager.entry(for: window.token)?.workspaceId, original.workspaceId)
        XCTAssertEqual(fixture.manager.entry(for: window.token)?.mode, original.mode)
        XCTAssertEqual(runtime.screens.excluded, [display.monitor.displayId])
        XCTAssertNil(runtime.windows.bindings[window.token])
        await apply(returned, to: runtime)
        XCTAssertEqual(fixture.manager.handle(for: window.token), handle)
        await runtime.stop()
    }

    func testTurningADisplayOnReturnsTheWindowLeftOnIt() async throws {
        for frame in [\CGRect.self, \.unsizedAtCenter] {
            try await verifyReturnFromADisplayThatIsOff(leftAt: frame) { fixture in
                fixture.controller.settings.monitors.unmanaged = []
                XCTAssertTrue(fixture.controller.updateManagedDisplays())
            }
        }
    }

    func testDisconnectingADisplayThatIsOffReturnsTheWindowLeftOnIt() async throws {
        try await verifyReturnFromADisplayThatIsOff(leftAt: \.self) { fixture in
            fixture.controller.serviceLifecycleManager.monitorConfiguration.applyMonitorConfigurationChanged(
                currentMonitors: [fixture.primary, fixture.secondary]
            )
        }
    }

    private func verifyReturnFromADisplayThatIsOff(
        leftAt frame: KeyPath<CGRect, CGRect>, after change: (NiriInitialPlacementFixture) -> Void
    ) async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window()
        await fixture.admit(window)
        fixture.manager.setWorkspace(for: window.token, to: fixture.destination)
        let agent = fixture.display(named: "Agent Desktop", leftOf: fixture.primary)
        let connected = [fixture.primary, fixture.secondary, agent]
        fixture.controller.settings.monitors.unmanaged = [OutputId(from: agent)]
        _ = fixture.controller.withholdUnmanagedDisplays(from: connected)
        let observation = FrameReadback()
        observation.info = window.info
        var platform = platform(for: window)
        platform.inventory = { _ in observation.info.map { [window.windowId: $0] } ?? [:] }
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform)
        fixture.controller.serviceLifecycleManager.externalClaims = runtime
        let claimed = try snapshot(for: window, producers: [UUID()])
        await apply(claimed, to: runtime)
        let left = window.reporting(
            serverFrame: ScreenCoordinateSpace.toWindowServer(rect: agent.frame)[keyPath: frame], axFrame: agent.frame
        )
        fixture.stage(left)
        observation.info = left.info
        let producer = try XCTUnwrap(claimed.producers.first)
        let withdrawn = ProducerClaims(
            producerID: producer.producerID, process: producer.process, generation: claimed.revision + 1,
            ownerReservations: [.init(token: UUID().uuidString, ownerPID: producer.process.pid)]
        )
        await apply(
            .init(session: claimed.session, revision: withdrawn.generation, producers: [withdrawn]), to: runtime
        )
        XCTAssertEqual(runtime.windows.bindings[window.token]?.state, .returning)

        let inventory = fixture.controller.serviceLifecycleManager.topologyInventory
        inventory.sampleProvider = { nil }
        inventory.sleeper = { _ in throw CancellationError() }
        fixture.controller.hasStartedServices = true
        change(fixture)
        fixture.controller.hasStartedServices = false
        await runtime.scheduled?.value

        XCTAssertEqual(fixture.manager.workspace(for: window.token), fixture.destination)
        inventory.cancel()
        await runtime.stop()
    }

    func testReleasingAClaimKeepsADisplayThatIsOffWithheld() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let controller = fixture.controller
        let agent = fixture.display(named: "Agent Desktop", leftOf: fixture.primary)
        let displays = [agent, fixture.primary, fixture.secondary].map {
            ClaimDisplay(
                monitor: $0, windowServerFrame: ScreenCoordinateSpace.toWindowServer(rect: $0.frame),
                vendor: 1, product: 2, serial: $0.displayId
            )
        }
        var platform = platform(for: fixture.window())
        platform.screens = { displays }
        let runtime = ExternalClaims(controller: controller, platform: platform)
        controller.serviceLifecycleManager.externalClaims = runtime
        let producer = UUID()
        let process = try XCTUnwrap(ClaimProcess(livePID: getpid()))
        func claim(_ monitors: [Monitor], revision: UInt64) async {
            let ids = Set(monitors.map(\.displayId))
            let claims = ProducerClaims(
                producerID: producer, process: process, generation: revision,
                displays: displays.map(\.identity).filter { ids.contains($0.id) }
            )
            await apply(ClaimSnapshot(session: producer, revision: revision, producers: [claims]), to: runtime)
        }
        controller.settings.monitors.unmanaged = [OutputId(from: agent)]
        controller.hasStartedServices = true

        await claim([agent, fixture.secondary], revision: 1)
        XCTAssertEqual(fixture.manager.monitors.map(\.id), [fixture.primary.id])
        XCTAssertTrue(fixture.handler.unmanagedDisplays.bounds.isEmpty)
        XCTAssertEqual(fixture.engine.withheldDisplays.map(\.appKit), [agent.frame, fixture.secondary.frame])

        await claim([fixture.secondary], revision: 2)
        XCTAssertEqual(fixture.manager.monitors.map(\.id), [fixture.primary.id])
        XCTAssertEqual(fixture.handler.unmanagedDisplays.bounds.map(\.appKit), [agent.frame])
        XCTAssertEqual(fixture.engine.withheldDisplays.map(\.appKit), [fixture.secondary.frame, agent.frame])
        XCTAssertEqual(controller.layoutRefreshController.parkingObstacles, fixture.engine.withheldDisplays)
        XCTAssertFalse(runtime.dirty)

        controller.hasStartedServices = false
        await runtime.stop()
        XCTAssertEqual(controller.pointerEdgeBarrier.requestedPlacement, .headInsertEventTap)
        XCTAssertEqual(fixture.engine.withheldDisplays.map(\.appKit), [agent.frame])
    }

    func testEnabledIdleSessionStopsAndRestartsWithFreshIdentity() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let controller = fixture.controller
        let root = TestTemporaryDirectory.make(prefix: "ExternalClaims").appendingPathComponent("external-claims")
        let paths = ClaimPaths(root: root)
        XCTAssertFalse(controller.settings.externalClaimsEnabled)
        XCTAssertNil(controller.serviceLifecycleManager.externalClaims)
        XCTAssertNil(controller.axEventHandler.externalAdmission)
        XCTAssertEqual(ClaimSession.removeStaleAdvertisement(root: root), .absent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.root))
        controller.hasStartedServices = true
        defer { controller.hasStartedServices = false }
        var previous: UUID?
        for _ in ["initial", "restart"] {
            controller.settings.externalClaimsEnabled = true
            let runtime = ExternalClaims(controller: controller)
            try await runtime.start(root: root)
            let workerReleased = { [weak worker = runtime.session] in worker == nil }
            let id = try XCTUnwrap(runtime.session?.id)
            XCTAssertNotEqual(id, previous)
            previous = id
            XCTAssertTrue(FileManager.default.fileExists(atPath: paths.capability))
            XCTAssertFalse(runtime.installed)
            XCTAssertNil(controller.axEventHandler.externalAdmission)
            controller.settings.externalClaimsEnabled = false
            await runtime.stop()
            XCTAssertFalse(FileManager.default.fileExists(atPath: paths.capability))
            XCTAssertNil(runtime.session)
            XCTAssertTrue(workerReleased())
            XCTAssertNil(runtime.scheduled)
            XCTAssertNil(controller.axEventHandler.externalAdmission)
        }
    }

    func testProvisionalExpiryReadmitsAWindowEvenIfItHasNotMoved() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window(on: fixture.secondary)
        fixture.captureCreate(window)
        let second = ClaimDisplay(
            monitor: fixture.secondary,
            windowServerFrame: ScreenCoordinateSpace.toWindowServer(rect: fixture.secondary.frame),
            vendor: 1,
            product: 2,
            serial: fixture.secondary.displayId
        )
        let producer = ProducerClaims(
            producerID: UUID(),
            process: try XCTUnwrap(.init(livePID: getpid())),
            generation: 1,
            displays: [second.identity]
        )
        let snapshot = ClaimSnapshot(session: UUID(), revision: producer.generation, producers: [producer])
        let (events, deadline) = AsyncStream.makeStream(of: Void.self)
        var platform = platform(for: window)
        platform.screens = { [second] }
        platform.wait = { duration in
            XCTAssertEqual(duration, ClaimWire.provisionalHoldLimit)
            var iterator = events.makeAsyncIterator()
            _ = await iterator.next()
        }
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform)
        await apply(snapshot, to: runtime)
        let sibling = fixture.window(on: fixture.primary)
        XCTAssertFalse(fixture.handler.isExternallyHeld(sibling.token, axRef: sibling.axRef, frame: sibling.info.frame))
        XCTAssertTrue(fixture.handler.isExternallyHeld(window.token, axRef: window.axRef, frame: window.info.frame))
        XCTAssertNil(fixture.manager.entry(for: window.token))
        let expiry = try XCTUnwrap(runtime.windows.bindings[window.token]?.expiry)
        deadline.yield()
        deadline.finish()
        await expiry.value
        await runtime.scheduled?.value
        XCTAssertNotNil(fixture.manager.entry(for: window.token))
        XCTAssertFalse(runtime.withhold(window.token, axRef: window.axRef, frame: window.info.frame))
        await runtime.stop()
    }

    @MainActor
    private final class OwnerInstance {
        var process: ClaimProcess?
    }

    func testRefusedOwnerReservationCannotBindToALaterProcess() throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let instance = OwnerInstance()
        let owner = try XCTUnwrap(ClaimProcess(livePID: getpid()))
        let producer = UUID()
        let session = UUID()
        var platform = ClaimPlatform()
        platform.process = { _ in instance.process }
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform)
        func update(_ token: String, generation: UInt64) -> [ClaimSkip] {
            let claim = ProducerClaims(
                producerID: producer, process: owner, generation: generation,
                ownerReservations: [.init(token: token, ownerPID: owner.pid)]
            )
            var outcomes = ClaimOutcomes()
            runtime.updateOwners(
                ClaimSnapshot(session: session, revision: generation, producers: [claim]), outcomes: &outcomes
            )
            return outcomes.skipped[producer] ?? []
        }
        let token = UUID().uuidString
        let refusal = ClaimSkip(.reservation(token: token), reason: "ownerInstanceUnavailable")
        let first: UInt64 = 1
        XCTAssertEqual(update(token, generation: first), [refusal])
        XCTAssertFalse(runtime.hasOwner(owner.pid))
        instance.process = owner
        XCTAssertEqual(update(token, generation: first + 1), [refusal])
        XCTAssertFalse(runtime.hasOwner(owner.pid))
        XCTAssertEqual(update(UUID().uuidString, generation: first + 2), [])
        XCTAssertTrue(runtime.hasOwner(owner.pid))
    }

    func testPIDReuseDoesNotInheritAReservation() throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let owner = try XCTUnwrap(ClaimProcess(livePID: getpid()))
        let reservation = ClaimedOwnerReservation(token: UUID().uuidString, ownerPID: owner.pid)
        let producer = ProducerClaims(
            producerID: UUID(),
            process: owner,
            generation: 1,
            ownerReservations: [reservation]
        )
        let snapshot = ClaimSnapshot(session: UUID(), revision: producer.generation, producers: [producer])
        let instance = OwnerInstance()
        instance.process = owner
        var platform = ClaimPlatform()
        platform.process = { _ in instance.process }
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform)
        var outcomes = ClaimOutcomes()
        runtime.updateOwners(snapshot, outcomes: &outcomes)
        XCTAssertTrue(runtime.hasOwner(owner.pid))
        instance.process = ClaimProcess(
            pid: owner.pid,
            startSeconds: owner.startSeconds + 1,
            startMicroseconds: owner.startMicroseconds
        )
        XCTAssertFalse(runtime.hasOwner(owner.pid))
        runtime.updateOwners(snapshot, outcomes: &outcomes)
        XCTAssertEqual(outcomes.skipped[producer.producerID]?.map(\.resource), [.reservation(token: reservation.token)])
        XCTAssertFalse(runtime.hasOwner(owner.pid))
    }

    func testSettingDefaultsOffAndRequiresABoolean() throws {
        let omitted = try SettingsLuauDocument(Data("return {}".utf8))
        XCTAssertFalse(omitted.export.externalClaimsEnabled)
        for enabled in [true, false] {
            let source = "return { general = { externalClaimsEnabled = \(enabled) } }"
            let document = try SettingsLuauDocument(Data(source.utf8))
            XCTAssertEqual(document.export.externalClaimsEnabled, enabled)
        }
        let invalid = "return { general = { externalClaimsEnabled = 'true' } }"
        XCTAssertThrowsError(try SettingsLuauDocument(Data(invalid.utf8)))
    }

    func testAmbiguousReservationsCannotExcludeANewDisplay() throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let primary = display(fixture.primary)
        let second = display(fixture.secondary)
        let reservations = [reservation(for: second), reservation(for: second)]
        let claim = ProducerClaims(
            producerID: UUID(), process: try XCTUnwrap(ClaimProcess(livePID: getpid())),
            generation: 1, displayReservations: reservations
        )
        let next = ClaimSnapshot(session: UUID(), revision: claim.generation, producers: [claim])
        var screens = ClaimedScreens()
        var outcomes = ClaimOutcomes()
        XCTAssertEqual(screens.resolve(next, on: [primary], outcomes: &outcomes), [primary.monitor])
        XCTAssertTrue(outcomes.skipped.isEmpty)
        XCTAssertEqual(
            screens.resolve(next, on: [primary, second], outcomes: &outcomes),
            [primary.monitor, second.monitor]
        )
        XCTAssertEqual(outcomes.skipped[claim.producerID], reservations.map {
            ClaimSkip(.reservation(token: $0.token), reason: "ambiguousDisplayReservation")
        })
        XCTAssertTrue(screens.excluded.isEmpty)
        XCTAssertTrue(screens.bounds.isEmpty)
    }

    func testReservationArrivalKeepsNativeHidesOffClaimedDisplayUntilWithdrawal() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let primary = display(fixture.primary)
        let second = display(fixture.secondary)
        fixture.manager.applyMonitorConfigurationChange([fixture.primary])
        let frame = fixture.primary.frame.insetBy(
            dx: fixture.primary.frame.width / 4,
            dy: fixture.primary.frame.height / 4
        )
        let refresh = fixture.controller.layoutRefreshController
        func parked(_ reason: LayoutRefreshController.HideReason) throws -> CGRect {
            let origin = try XCTUnwrap(refresh.liveFrameHideOrigin(
                for: frame, monitor: fixture.primary, side: .right, reason: reason
            ))
            return CGRect(origin: origin, size: frame.size)
        }
        let before = try parked(.workspaceInactive)
        XCTAssertTrue(before.intersects(fixture.secondary.frame))
        let runtime = ExternalClaims(
            controller: fixture.controller, platform: ClaimPlatform(screens: { [primary, second] })
        )
        let producer = UUID()
        let process = try XCTUnwrap(ClaimProcess(livePID: getpid()))
        let reserved = reservation(for: second)
        let initial = ProducerClaims(
            producerID: producer, process: process, generation: 1, displayReservations: [reserved]
        )
        let next = ClaimSnapshot(session: UUID(), revision: initial.generation, producers: [initial])
        runtime.sampleDisplays(next, raw: [primary])
        XCTAssertTrue(runtime.screens.excluded.isEmpty)
        let mismatch = ClaimedDisplay(id: second.identity.id, uuid: UUID())
        let bound = ProducerClaims(
            producerID: producer, process: process, generation: initial.generation + 1,
            displayReservations: [reserved], displays: [mismatch]
        )
        await apply(.init(session: next.session, revision: bound.generation, producers: [bound]), to: runtime)
        XCTAssertEqual(runtime.displayOutcomes.skipped[producer], [
            ClaimSkip(.display(id: mismatch.id), reason: "displayMismatch")
        ])
        XCTAssertEqual(runtime.effectiveMonitors, [fixture.primary])
        XCTAssertEqual(runtime.screens.excluded, [fixture.secondary.displayId])
        for reason in [LayoutRefreshController.HideReason.workspaceInactive, .layoutTransient, .scratchpad] {
            let rect = try parked(reason)
            XCTAssertFalse(rect.intersects(fixture.secondary.frame))
            XCTAssertTrue(rect.intersects(fixture.primary.frame))
        }
        await apply(.init(session: next.session, revision: bound.generation + 1, producers: []), to: runtime)
        XCTAssertEqual(try parked(.workspaceInactive), before)
    }

    private func display(_ monitor: Monitor) -> ClaimDisplay {
        ClaimDisplay(
            monitor: monitor, windowServerFrame: ScreenCoordinateSpace.toWindowServer(rect: monitor.frame),
            vendor: 1, product: 2, serial: monitor.displayId
        )
    }

    private func reservation(for display: ClaimDisplay) -> ClaimedDisplayReservation {
        ClaimedDisplayReservation(
            token: UUID().uuidString, vendorID: display.vendor, productID: display.product,
            serialNumber: display.serial, name: display.monitor.name
        )
    }

    func testReservationHidesOnlyNewMatchingDisplayAndProtectsMain() throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let primary = display(fixture.primary)
        let second = display(fixture.secondary)
        let reservation = reservation(for: second)
        let producer = ProducerClaims(
            producerID: UUID(),
            process: try XCTUnwrap(ClaimProcess(livePID: getpid())),
            generation: 1,
            displayReservations: [reservation],
            displays: [primary.identity]
        )
        let snapshot = ClaimSnapshot(session: UUID(), revision: producer.generation, producers: [producer])
        var screens = ClaimedScreens()
        var outcomes = ClaimOutcomes()
        XCTAssertEqual(screens.resolve(snapshot, on: [primary], outcomes: &outcomes), [primary.monitor])
        XCTAssertEqual(outcomes.skipped[producer.producerID]?.map(\.reason), ["mainDisplay"])
        XCTAssertEqual(screens.resolve(snapshot, on: [primary, second], outcomes: &outcomes), [primary.monitor])
        XCTAssertEqual(screens.excluded, [second.monitor.displayId])
        let bounds = second.windowServerFrame
        XCTAssertTrue(screens.bounds.containsCenter(of: bounds))
        XCTAssertFalse(screens.bounds.containsCenter(of: .zero))
        for boundary in [bounds.minX, bounds.maxX] {
            let window = bounds.offsetBy(dx: boundary - bounds.midX, dy: 0)
            XCTAssertEqual(screens.bounds.containsCenter(of: window), bounds.contains(window.center))
        }
        let empty = ClaimSnapshot(session: snapshot.session, revision: snapshot.revision + 1, producers: [])
        XCTAssertEqual(
            screens.resolve(empty, on: [primary, second], outcomes: &outcomes),
            [primary.monitor, second.monitor]
        )
    }
}
