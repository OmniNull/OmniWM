// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMExternalClaims
import XCTest

@MainActor
final class ExternalClaimAdmissionRegressionTests: XCTestCase {
    private typealias Window = NiriInitialPlacementFixture.Window

    private func install(
        _ fixture: NiriInitialPlacementFixture,
        display: Monitor? = nil,
        window: Window? = nil,
        owner: pid_t? = nil
    ) async throws -> ExternalClaims {
        let screens = display.map { monitor in
            [ClaimDisplay(
                monitor: monitor, windowServerFrame: ScreenCoordinateSpace.toWindowServer(rect: monitor.frame),
                vendor: 1, product: 2, serial: monitor.displayId
            )]
        } ?? []
        let producer = ProducerClaims(
            producerID: UUID(), process: try XCTUnwrap(ClaimProcess(livePID: getpid())), generation: 1,
            displays: screens.map(\.identity),
            windows: window.map { [ClaimedWindow(id: $0.windowId, ownerPID: $0.token.pid)] } ?? [],
            ownerReservations: owner.map { [ClaimedOwnerReservation(token: UUID().uuidString, ownerPID: $0)] } ?? []
        )
        let snapshot = ClaimSnapshot(session: UUID(), revision: producer.generation, producers: [producer])
        let inventory = window.map { [$0.windowId: $0.info] } ?? [:]
        let platform = ClaimPlatform(
            screens: { screens }, inventory: { _ in inventory }, settledInventory: { _ in inventory },
            resolve: { id, pid in
                guard let window, id == window.windowId, pid == window.token.pid else { return nil }
                return window.axRef
            },
            wait: { duration in
                XCTAssertEqual(duration, ClaimWire.provisionalHoldLimit)
                let (events, deadline) = AsyncStream.makeStream(of: Void.self)
                defer { deadline.finish() }
                var iterator = events.makeAsyncIterator()
                _ = await iterator.next()
            }
        )
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform)
        runtime.snapshot = snapshot
        await runtime.apply(snapshot)
        return runtime
    }

    func testReplacementGetsItsOwnProvisionalHoldAfterOldExpiryIsCancelled() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let runtime = try await install(fixture, display: fixture.secondary)
        let window = fixture.window(on: fixture.secondary)
        let replacement = AXWindowRef(element: fixture.window().axRef.element, windowId: window.token.windowId)
        XCTAssertFalse(sameAXWindowIdentity(window.axRef, replacement))
        XCTAssertTrue(fixture.handler.isExternallyHeld(window.token, axRef: window.axRef, frame: window.info.frame))
        let old = try XCTUnwrap(runtime.windows.bindings[window.token]?.expiry)
        XCTAssertTrue(fixture.handler.isExternallyHeld(window.token, axRef: replacement, frame: window.info.frame))
        guard old.isCancelled else {
            await runtime.stop()
            return XCTFail("The replaced window still owns its expiry")
        }
        await old.value
        await runtime.scheduled?.value
        let binding = try XCTUnwrap(runtime.windows.bindings[window.token])
        XCTAssertEqual(binding.ref, replacement)
        XCTAssertNotNil(binding.provisionalRevision)
        let current = try XCTUnwrap(binding.expiry)
        XCTAssertFalse(current.isCancelled)
        await runtime.stop()
        guard current.isCancelled else { return XCTFail("Stopping left the replacement expiry active") }
        await current.value
    }

    func testNewWindowWithoutAServerSizeIsHeldOnAClaimedDisplay() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let runtime = try await install(fixture, display: fixture.secondary)
        let window = fixture.window(on: fixture.secondary).reporting(serverFrame: .zero)
        fixture.beginCreate(window)
        await fixture.finishCreates()
        XCTAssertNil(fixture.manager.entry(for: window.token))
        XCTAssertNotNil(runtime.windows.bindings[window.token])
        await runtime.stop()
    }

    func testReplacementCannotInheritAnExactWindowClaim() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window()
        let runtime = try await install(fixture, window: window)
        XCTAssertEqual(runtime.windows.bindings[window.token]?.state, .settled)
        let replacement = AXWindowRef(element: fixture.window().axRef.element, windowId: window.token.windowId)
        XCTAssertFalse(sameAXWindowIdentity(window.axRef, replacement))
        XCTAssertFalse(fixture.handler.isExternallyHeld(window.token, axRef: replacement, frame: window.info.frame))
        await runtime.scheduled?.value
        XCTAssertNil(runtime.windows.bindings[window.token])
        XCTAssertFalse(fixture.handler.isExternallyHeld(window.token, axRef: replacement, frame: window.info.frame))
        await runtime.stop()
    }

    func testOwnerReservedWindowTakesExternalFocusAndKeepsSiblingManaged() async throws {
        try await checkHeldWindowFocus(ownerReservation: true)
    }

    func testExactlyClaimedWindowTakesExternalFocusAndKeepsSiblingManaged() async throws {
        try await checkHeldWindowFocus(ownerReservation: false)
    }

    private func checkHeldWindowFocus(ownerReservation: Bool) async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let controller = fixture.controller
        let pid = getpid()
        let sibling = fixture.window(pid: pid)
        let held = fixture.window(pid: pid)
        _ = WindowAdmissionTestSupport.track(sibling.token, in: fixture.source, controller: controller)
        XCTAssertTrue(fixture.manager.confirmManagedFocus(
            sibling.token, in: fixture.source, activateWorkspaceOnMonitor: false
        ))
        let runtime = try await install(
            fixture,
            window: ownerReservation ? nil : held,
            owner: ownerReservation ? pid : nil
        )
        XCTAssertEqual(runtime.hasOwner(pid), ownerReservation)
        if !ownerReservation { XCTAssertEqual(runtime.windows.bindings[held.token]?.state, .settled) }
        XCTAssertNil(controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(fixture.manager.nativeFocusOwner, .managed(sibling.token))
        let handler = fixture.handler
        handler.frontmostApplicationPIDProvider = { pid }
        controller.hasStartedServices = true
        let generation = handler.beginActivationObservation(
            pid: pid, source: .focusedWindowChanged, causalGeneration: nil, controller: controller
        )
        handler.handleActivationFactsResolved(ActivationFacts(
            pid: pid, source: .focusedWindowChanged, origin: .external,
            observationGeneration: generation, requestedAtSeq: EventIntake.currentSeq(),
            focusedWindow: FocusedWindowFact(axRef: held.axRef, isFullscreen: false, isSystemModalSurface: false),
            appVisibilityGeneration: fixture.manager.appVisibilityGeneration(for: pid)
        ))
        XCTAssertEqual(runtime.windows.bindings[held.token]?.ref, held.axRef)
        XCTAssertNil(fixture.manager.entry(for: held.token))
        XCTAssertNotNil(fixture.manager.entry(for: sibling.token))
        XCTAssertEqual(fixture.manager.nativeFocusOwner, .external(pid: pid, windowId: held.token.windowId))
        controller.hasStartedServices = false
        await runtime.stop()
    }

    func testRescanUsesAXGeometryBelowMainWhenServerFrameIsEmptyOrMissing() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let secondary = fixture.secondary
        let frame = fixture.primary.frame.offsetBy(dx: 0, dy: -fixture.primary.frame.height)
        let below = Monitor(
            id: secondary.id, displayId: secondary.displayId, frame: frame, visibleFrame: frame,
            hasNotch: false, name: secondary.name, isMain: false
        )
        let runtime = try await install(fixture, display: below)
        let screens = [fixture.primary.frame, below.frame]
        let sibling = fixture.window(on: fixture.primary)
        rescan(sibling, info: emptyFrameInfo(sibling), screens: screens, fixture: fixture)
        XCTAssertNotNil(fixture.manager.entry(for: sibling.token))
        for hasInfo in [true, false] {
            let window = fixture.window(on: below)
            let axFrame = try XCTUnwrap(window.geometry.frame)
            XCTAssertTrue(below.frame.contains(axFrame))
            XCTAssertFalse(ScreenCoordinateSpace.toWindowServer(rect: below.frame).intersects(axFrame))
            let info = hasInfo ? emptyFrameInfo(window) : nil
            rescan(window, info: info, screens: screens, fixture: fixture)
            XCTAssertNotNil(runtime.windows.bindings[window.token]?.provisionalRevision)
            XCTAssertNil(fixture.manager.entry(for: window.token))
        }
        await runtime.stop()
    }

    private func emptyFrameInfo(_ window: Window) -> WindowServerInfo {
        WindowServerInfo(id: window.windowId, pid: window.token.pid, level: window.info.level, frame: .zero)
    }

    private func rescan(
        _ window: Window, info: WindowServerInfo?, screens: [CGRect], fixture: NiriInitialPlacementFixture
    ) {
        let evidence = window.decisionEvidence
        let candidate = FullRescanWindowCandidate(
            enumeratedWindow: AXEnumeratedWindow(
                axRef: window.axRef, axPid: window.token.pid,
                role: evidence.facts.role, subrole: evidence.facts.subrole,
                admissionGeometry: window.geometry, fullscreenAttribute: window.fullscreen,
                minimizedAttribute: false, decisionEvidence: evidence
            ),
            logicalPID: window.token.pid, windowServerInfo: info,
            windowServerOwnerPID: window.token.pid, enumerationRoute: .persistent
        )
        let snapshot = AXManager.FullRescanEnumerationSnapshot(
            windows: [candidate], successfullyEnumeratedPIDs: [candidate.pid], failedPIDs: [],
            authoritativeTargetPIDs: [candidate.pid], exactWindowIds: [candidate.windowId],
            identityAliasesByWindowId: [candidate.windowId: .init(pids: [candidate.pid], axRefs: [candidate.axRef])],
            windowServerInfoByWindowId: info.map { [candidate.windowId: $0] } ?? [:]
        )
        var progress = FullRescanProgress(affectedWorkspaceIds: [])
        fixture.controller.layoutRefreshController.reconcileFullRescanCandidate(
            candidate,
            context: FullRescanMutationContext(
                controller: fixture.controller, enumerationSnapshot: snapshot, scope: .all,
                focusedWorkspaceId: fixture.source, screenFrames: screens
            ),
            progress: &progress
        )
    }
}
