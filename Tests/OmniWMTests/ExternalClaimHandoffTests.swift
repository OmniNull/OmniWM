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

    func testUnsettledMoveSuppressesSuccessUntilIndependentFrameObservation() async throws {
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
        fixture.controller.axManager.recordSkyLightMove(windowId: window.token.windowId, origin: target.origin)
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
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window(on: fixture.primary)
        await fixture.admit(window)
        let original = try XCTUnwrap(fixture.manager.entry(for: window.token))
        let display = ClaimDisplay(
            monitor: fixture.secondary,
            windowServerFrame: ScreenCoordinateSpace.toWindowServer(rect: fixture.secondary.frame),
            vendor: 1, product: 2, serial: fixture.secondary.displayId
        )
        var platform = platform(for: window)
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
        await apply(returned, to: runtime)
        let handle = try XCTUnwrap(fixture.manager.handle(for: window.token))
        XCTAssertEqual(fixture.manager.entry(for: window.token)?.workspaceId, original.workspaceId)
        XCTAssertEqual(fixture.manager.entry(for: window.token)?.mode, original.mode)
        XCTAssertEqual(runtime.screens.excluded, [display.monitor.displayId])
        XCTAssertNil(runtime.windows.bindings[window.token])
        await apply(returned, to: runtime)
        XCTAssertEqual(fixture.manager.handle(for: window.token), handle)
        await runtime.stop()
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
        platform.waitForExpiry = { duration in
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

    func testReservationHidesOnlyNewMatchingDisplayAndProtectsMain() throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let primary = ClaimDisplay(
            monitor: fixture.primary,
            windowServerFrame: ScreenCoordinateSpace.toWindowServer(rect: fixture.primary.frame),
            vendor: 1, product: 2, serial: fixture.primary.displayId
        )
        let second = ClaimDisplay(
            monitor: fixture.secondary,
            windowServerFrame: ScreenCoordinateSpace.toWindowServer(rect: fixture.secondary.frame),
            vendor: primary.vendor,
            product: primary.product,
            serial: fixture.secondary.displayId
        )
        let reservation = ClaimedDisplayReservation(
            token: UUID().uuidString,
            vendorID: second.vendor,
            productID: second.product,
            serialNumber: second.serial,
            name: second.monitor.name
        )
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
        XCTAssertTrue(screens.containsCenter(of: bounds))
        XCTAssertFalse(screens.containsCenter(of: .zero))
        for boundary in [bounds.minX, bounds.maxX] {
            let window = bounds.offsetBy(dx: boundary - bounds.midX, dy: 0)
            XCTAssertEqual(screens.containsCenter(of: window), bounds.contains(window.center))
        }
        let empty = ClaimSnapshot(session: snapshot.session, revision: snapshot.revision + 1, producers: [])
        XCTAssertEqual(
            screens.resolve(empty, on: [primary, second], outcomes: &outcomes),
            [primary.monitor, second.monitor]
        )
    }
}
