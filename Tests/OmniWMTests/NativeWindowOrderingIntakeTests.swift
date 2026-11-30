// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class NativeWindowOrderingIntakeTests: XCTestCase {
    private let token = WindowToken(pid: 491_501, windowId: 491_502)

    private func isBorderSuppressedByOrderOut(in controller: WMController) throws -> Bool {
        let admission = try XCTUnwrap(controller.workspaceManager.withEntry(token) { $0.admission })
        return controller.axEventHandler.isBorderSuppressedByOrderOut(for: token, admission: admission)
    }

    private func controller() throws -> WMController {
        let controller = WindowAdmissionTestSupport.controller()
        let workspace = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = WindowAdmissionTestSupport.track(token, in: workspace, controller: controller)
        controller.layoutRefreshController.resetState()
        return controller
    }

    private func cleanup(_ controller: WMController) {
        controller.hasStartedServices = false
        controller.axEventHandler.cleanup()
        controller.layoutRefreshController.resetState()
        controller.axManager.cleanup()
    }

    private func info(orderedIn: Bool?) -> WindowServerInfo {
        WindowServerInfo(
            id: UInt32(token.windowId), pid: token.pid, level: 0,
            frame: CGRect(x: 10, y: 10, width: 800, height: 600), isOrderedIn: orderedIn
        )
    }

    private func facts(controller: WMController) throws -> ActivationFacts {
        let entry = try XCTUnwrap(controller.workspaceManager.entry(for: token))
        let reference = try XCTUnwrap(entry.axRef)
        return ActivationFacts(
            pid: token.pid,
            source: .focusedWindowChanged,
            origin: .external,
            observationGeneration: controller.axEventHandler.beginActivationObservation(
                pid: token.pid, source: .focusedWindowChanged, causalGeneration: nil, controller: controller
            ),
            requestedAtSeq: EventIntake.currentSeq(),
            focusedWindow: FocusedWindowFact(
                axRef: reference, isFullscreen: false, isSystemModalSurface: false
            )
        )
    }

    func testOrderChangesPreserveIdentityAndUnknownOrderingPreservesWithdrawal() async throws {
        let controller = try controller()
        defer { cleanup(controller) }
        let handle = controller.workspaceManager.handle(for: token)
        let workspace = controller.workspaceManager.entry(for: token)?.workspaceId
        let handler = controller.axEventHandler
        for (sample, expected) in [(false as Bool?, true), (nil, true), (true, false)] {
            let windowInfo = info(orderedIn: sample)
            handler.lifecycleQueries.query = { _ in windowInfo }
            handler.handleCGSEvent(.orderChanged(windowId: UInt32(token.windowId)))
            await handler.lifecycleQueries.task?.value
            XCTAssertEqual(controller.workspaceManager.entry(for: token)?.observedState.isNativeWithdrawn, expected)
            XCTAssertTrue(controller.workspaceManager.handle(for: token) === handle)
            XCTAssertEqual(controller.workspaceManager.entry(for: token)?.workspaceId, workspace)
        }
    }

    func testDelayedOrderSampleCannotWithdrawReplacementWithSameToken() async throws {
        let controller = try controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "ordering query started")
        handler.lifecycleQueries.query = { _ in
            started.fulfill()
            return await gate.wait()
        }
        handler.handleCGSEvent(.orderChanged(windowId: UInt32(token.windowId)))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        let workspace = try XCTUnwrap(controller.workspaceManager.entry(for: token)?.workspaceId)
        _ = controller.workspaceManager.removeWindow(pid: token.pid, windowId: token.windowId)
        _ = WindowAdmissionTestSupport.track(token, in: workspace, controller: controller)
        gate.resume(info(orderedIn: false))
        await task.value
        XCTAssertEqual(controller.workspaceManager.entry(for: token)?.observedState.isNativeWithdrawn, false)
    }

    func testVisibilityCycleInvalidatesPendingOrderSample() async throws {
        for minimize in [true, false] {
            let controller = try controller()
            defer { cleanup(controller) }
            let handler = controller.axEventHandler
            let gate = LifecycleQueryGate()
            defer { gate.resume() }
            let started = expectation(description: "ordering query started before visibility cycle")
            handler.lifecycleQueries.query = { _ in
                started.fulfill()
                return await gate.wait()
            }
            handler.handleCGSEvent(.orderChanged(windowId: UInt32(token.windowId)))
            let task = try XCTUnwrap(handler.lifecycleQueries.task)
            await fulfillment(of: [started], timeout: failureBound)
            for hidden in [true, false] {
                if minimize {
                    handler.updateWindowMinimizedState(hidden, token: token, requestRefresh: false)
                } else {
                    controller.workspaceManager.setAppHidden(hidden, pid: token.pid, source: .ax)
                }
            }
            gate.resume(info(orderedIn: false))
            await task.value
            XCTAssertEqual(controller.workspaceManager.entry(for: token)?.observedState.isNativeWithdrawn, false)
        }
    }

    func testFullRescanSamplesSelectedAXCandidatesAndPreservesVisibleDialogTiling() async throws {
        let controller = try controller()
        defer { cleanup(controller) }
        let originalEntry = try XCTUnwrap(controller.workspaceManager.entry(for: token))
        let originalReference = try XCTUnwrap(originalEntry.axRef)
        let originalHandle = controller.workspaceManager.handle(for: token)
        let enumeratedWindow = AXEnumeratedWindow(
            axRef: originalReference,
            axPid: token.pid,
            role: kAXWindowRole as String,
            subrole: kAXDialogSubrole as String,
            admissionGeometry: .init(isSizeSettable: true, frame: info(orderedIn: nil).frame),
            fullscreenAttribute: false,
            minimizedAttribute: false,
            decisionEvidence: .init(
                facts: AXWindowFacts(
                    role: kAXWindowRole as String,
                    subrole: kAXDialogSubrole as String,
                    title: nil,
                    hasCloseButton: true,
                    hasFullscreenButton: true,
                    fullscreenButtonEnabled: true,
                    hasZoomButton: true,
                    hasMinimizeButton: true,
                    appPolicy: .regular,
                    bundleId: "org.example.visible-dialog",
                    attributeFetchSucceeded: true
                ),
                sizeConstraints: .unconstrained
            )
        )
        let enumeration = FullRescanEnumeration(
            appTargets: [],
            results: [.init(
                pid: token.pid, route: .persistent, windows: [enumeratedWindow],
                failed: false, callbackGeneration: nil
            )],
            coverage: .init(
                targetPIDs: [token.pid], dependencyPIDs: [], targetPIDsByDependencyPID: [:],
                unavailableTargetPIDs: [], unavailableDependencyPIDs: [], exactWindowIds: nil
            ),
            discoveryEvidence: .init(
                pidsWithWindows: [token.pid],
                windowServerInfoByWindowId: [token.windowId: info(orderedIn: true)],
                ownerPIDByWindowId: [token.windowId: token.pid]
            )
        )
        var sampledIds: [Set<UInt32>] = []
        for (sample, expected) in [(true as Bool?, false), (false, true), (nil, true), (true, false)] {
            let windowInfo = info(orderedIn: sample)
            controller.axManager.fullRescanWindowOrderingProvider = { ids in
                sampledIds.append(ids)
                return [windowInfo.id: windowInfo]
            }
            let snapshot = try await controller.axManager.finalizeFullRescanSnapshot(
                enumeration, preservingPIDsByWindowId: [token.windowId: token.pid]
            )
            let candidate = try XCTUnwrap(snapshot.windows.first)
            XCTAssertEqual(snapshot.windows.count, 1)
            XCTAssertEqual(candidate.windowServerInfo?.isOrderedIn, sample)
            var progress = FullRescanProgress(affectedWorkspaceIds: [])
            controller.layoutRefreshController.reconcileFullRescanCandidate(
                candidate,
                context: .init(
                    controller: controller, enumerationSnapshot: snapshot, scope: .all,
                    focusedWorkspaceId: originalEntry.workspaceId, screenFrames: []
                ),
                progress: &progress
            )
            let entry = try XCTUnwrap(controller.workspaceManager.entry(for: token))
            XCTAssertEqual(entry.observedState.isNativeWithdrawn, expected)
            XCTAssertEqual(entry.mode, .tiling)
            XCTAssertEqual(entry.workspaceId, originalEntry.workspaceId)
            XCTAssertTrue(controller.workspaceManager.handle(for: token) === originalHandle)
        }
        XCTAssertEqual(sampledIds, Array(repeating: [UInt32(token.windowId)], count: 4))
    }

    func testOrderedOutOnKnownInactiveNativeSpaceDoesNotWithdraw() throws {
        let controller = try controller()
        defer { cleanup(controller) }
        var topology = SpaceTopology()
        topology.displays = [.init(displayIdentifier: "display", spaceIds: [1, 2], currentSpaceId: 1)]
        topology.windowSpace[token.windowId] = 2
        controller.workspaceManager.commitSpaceTopology(topology)
        controller.axEventHandler.applyObservedWindowOrdering(info(orderedIn: false), token: token)
        XCTAssertEqual(controller.workspaceManager.entry(for: token)?.observedState.isNativeWithdrawn, false)
    }

    func testFocusedOrderOutOnAnExemptNativeSpaceDoesNotSuppressBorder() throws {
        for fullscreen in [false, true] {
            let controller = try controller()
            defer { cleanup(controller) }
            let manager = controller.workspaceManager
            var topology = SpaceTopology()
            topology.displays = [.init(displayIdentifier: "display", spaceIds: [1, 2], currentSpaceId: 1)]
            topology.windowSpace[token.windowId] = fullscreen ? 1 : 2
            topology.fullscreenSpaceIds = fullscreen ? [1] : []
            manager.commitSpaceTopology(topology)
            let workspace = try XCTUnwrap(manager.entry(for: token)?.workspaceId)
            XCTAssertTrue(manager.setManagedFocus(token, in: workspace))

            let handler = controller.axEventHandler
            handler.applyWindowVisibilityChanged(windowId: UInt32(token.windowId), windowInfo: info(orderedIn: false))

            XCTAssertFalse(try isBorderSuppressedByOrderOut(in: controller), "fullscreen=\(fullscreen)")
            XCTAssertEqual(manager.entry(for: token)?.observedState.isNativeWithdrawn, false)
        }
    }

    func testCurrentFullscreenEvidencePreventsWithdrawalBeforeModelUpdate() throws {
        let controller = try controller()
        defer { cleanup(controller) }
        controller.axEventHandler.applyObservedWindowOrdering(
            info(orderedIn: false), token: token, appFullscreen: true
        )
        XCTAssertEqual(controller.workspaceManager.entry(for: token)?.observedState.isNativeWithdrawn, false)
    }

    func testTrustedActivationQueriesAndRestoresWithdrawnWindow() async throws {
        let controller = try controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        controller.hasStartedServices = true
        handler.updateWindowNativeWithdrawalState(true, token: token, requestRefresh: false)
        let windowInfo = info(orderedIn: true)
        var queries = 0
        handler.lifecycleQueries.query = { _ in
            queries += 1
            return windowInfo
        }
        handler.handleActivationFactsResolved(try facts(controller: controller))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await task.value
        XCTAssertEqual(queries, 1)
        XCTAssertEqual(controller.workspaceManager.entry(for: token)?.observedState.isNativeWithdrawn, false)
    }

    func testNewerActivationInvalidatesPendingWithdrawalRestore() async throws {
        let controller = try controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        controller.hasStartedServices = true
        handler.updateWindowNativeWithdrawalState(true, token: token, requestRefresh: false)
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "activation ordering query started")
        handler.lifecycleQueries.query = { _ in
            started.fulfill()
            return await gate.wait()
        }
        handler.handleActivationFactsResolved(try facts(controller: controller))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        _ = handler.beginActivationObservation(
            pid: token.pid + 1, source: .workspaceDidActivateApplication,
            causalGeneration: nil, controller: controller
        )
        gate.resume(info(orderedIn: true))
        await task.value
        XCTAssertEqual(controller.workspaceManager.entry(for: token)?.observedState.isNativeWithdrawn, true)
    }

    func testVisibilityEventsWithdrawAndRestoreWindowHiddenByItsApp() async throws {
        let controller = try controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        let handle = controller.workspaceManager.handle(for: token)
        for (orderedIn, withdrawn) in [(false, true), (true, false)] {
            let windowInfo = info(orderedIn: orderedIn)
            handler.lifecycleQueries.query = { _ in windowInfo }
            handler.handleCGSEvent(.visibilityChanged(windowId: UInt32(token.windowId), orderedIn: orderedIn))
            await handler.lifecycleQueries.task?.value
            XCTAssertEqual(controller.workspaceManager.entry(for: token)?.observedState.isNativeWithdrawn, withdrawn)
            XCTAssertTrue(controller.workspaceManager.handle(for: token) === handle)
        }
    }

    func testRaisingVisibleWindowDoesNotQueryVisibility() async throws {
        let controller = try controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        var queries = 0
        handler.lifecycleQueries.query = { _ in
            queries += 1
            return nil
        }
        handler.handleCGSEvent(.visibilityChanged(windowId: UInt32(token.windowId), orderedIn: true))
        XCTAssertNil(handler.lifecycleQueries.task)
        XCTAssertEqual(queries, 0)
    }

    func testShowArrivingDuringHideSampleRestoresWindow() async throws {
        let controller = try controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "hide sample started")
        let shown = info(orderedIn: true)
        var queries = 0
        handler.lifecycleQueries.query = { _ in
            queries += 1
            guard queries == 1 else { return shown }
            started.fulfill()
            return await gate.wait()
        }
        handler.handleCGSEvent(.visibilityChanged(windowId: UInt32(token.windowId), orderedIn: false))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        handler.handleCGSEvent(.visibilityChanged(windowId: UInt32(token.windowId), orderedIn: true))
        gate.resume(info(orderedIn: false))
        await task.value
        XCTAssertEqual(queries, 2)
        XCTAssertEqual(controller.workspaceManager.entry(for: token)?.observedState.isNativeWithdrawn, false)
    }

    func testFocusedFloatingWindowBorderTracksNativeVisibilityBeforeFocusChanges() async throws {
        let shown = info(orderedIn: true)
        try await assertFocusedFloatingWindowBorderRecovers { _ in shown }
    }

    func testFocusedBorderHidesWhileWindowOrderingQueryIsPending() async throws {
        let controller = try focusedFloatingWindowController()
        defer { cleanup(controller) }
        let manager = controller.workspaceManager
        let handler = controller.axEventHandler
        let windowId = UInt32(token.windowId)
        let world = WorldView(controller: controller, liveBoundsProvider: { _ in nil })
        let initialBorder = try XCTUnwrap(SurfaceDerivation.deriveBorder(world: world))
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "older ordering query started")
        let hidden = info(orderedIn: false)
        var queries = 0
        handler.lifecycleQueries.query = { _ in
            queries += 1
            if queries == 1 {
                started.fulfill()
                return await gate.wait()
            }
            return hidden
        }

        handler.handleCGSEvent(.orderChanged(windowId: windowId))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)

        handler.handleCGSEvent(.visibilityChanged(windowId: windowId, orderedIn: false))

        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))
        XCTAssertNil(SurfaceDerivation.deriveAnimationBorder(world: world, previous: initialBorder))
        XCTAssertEqual(manager.nativeManagedFocusToken, token)
        XCTAssertEqual(manager.entry(for: token)?.observedState.isNativeWithdrawn, false)

        gate.resume(info(orderedIn: true))
        await task.value
        XCTAssertEqual(queries, 2)
        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))
    }

    func testFocusedFloatingWindowBorderRecoversWhenReopenVisibilityQueryThrows() async throws {
        try await assertFocusedFloatingWindowBorderRecovers { _ in
            throw AXEventHandler.LifecycleQueryError.unavailable
        }
    }

    func testFocusedFloatingWindowBorderRecoversWhenReopenVisibilityQueryReturnsNoWindow() async throws {
        try await assertFocusedFloatingWindowBorderRecovers { _ in nil }
    }

    func testFocusedFloatingWindowBorderRecoversWhenReopenOrderingIsUnknown() async throws {
        let unknown = info(orderedIn: nil)
        try await assertFocusedFloatingWindowBorderRecovers { _ in unknown }
    }

    func testVisibilityRecheckPreservesQueuedOrderInEvidence() async throws {
        let controller = try focusedFloatingWindowController()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        let windowId = UInt32(token.windowId)
        let world = WorldView(controller: controller, liveBoundsProvider: { _ in nil })
        handler.applyWindowVisibilityChanged(windowId: windowId, windowInfo: info(orderedIn: false))
        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))

        handler.lifecycleQueries.query = { _ in nil }
        handler.handleCGSEvent(.visibilityChanged(windowId: windowId, orderedIn: true))
        handler.enqueueLifecycleQuery(windowId: windowId, kind: .visibilityChanged(cause: .recheck))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await task.value

        XCTAssertFalse(try isBorderSuppressedByOrderOut(in: controller))
        XCTAssertEqual(SurfaceDerivation.deriveBorder(world: world)?.token, token)
    }

    func testNewerOrderOutCancelsBorderRecoveryWhenReopenSampleIsUnavailable() async throws {
        let controller = try focusedFloatingWindowController()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        let windowId = UInt32(token.windowId)
        let world = WorldView(controller: controller, liveBoundsProvider: { _ in nil })
        handler.applyWindowVisibilityChanged(windowId: windowId, windowInfo: info(orderedIn: false))
        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))

        handler.lifecycleQueries.query = { _ in nil }
        handler.handleCGSEvent(.visibilityChanged(windowId: windowId, orderedIn: true))
        handler.handleCGSEvent(.visibilityChanged(windowId: windowId, orderedIn: false))
        let query = try XCTUnwrap(handler.lifecycleQueries.task)
        await query.value

        XCTAssertTrue(try isBorderSuppressedByOrderOut(in: controller))
        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))
    }

    func testNewerOrderOutKeepsBorderHiddenAfterStaleVisibleSample() async throws {
        try await assertNewerOrderOutKeepsBorderHidden(
            after: .visibilityChanged(windowId: UInt32(token.windowId), orderedIn: true)
        )
    }

    func testNewerOrderOutKeepsBorderHiddenAfterStaleRestackSample() async throws {
        try await assertNewerOrderOutKeepsBorderHidden(after: .orderChanged(windowId: UInt32(token.windowId)))
    }

    private func assertNewerOrderOutKeepsBorderHidden(after event: CGSWindowEvent) async throws {
        let controller = try focusedFloatingWindowController()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        let windowId = UInt32(token.windowId)
        let world = WorldView(controller: controller, liveBoundsProvider: { _ in nil })
        handler.applyWindowVisibilityChanged(windowId: windowId, windowInfo: info(orderedIn: false))
        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))

        let olderSample = LifecycleQueryGate()
        let hideSample = LifecycleQueryGate()
        defer {
            olderSample.resume()
            hideSample.resume()
        }
        let olderStarted = expectation(description: "older sample started")
        let hideStarted = expectation(description: "order-out sample started")
        var queries = 0
        handler.lifecycleQueries.query = { _ in
            queries += 1
            switch queries {
            case 1:
                olderStarted.fulfill()
                return await olderSample.wait()
            case 2:
                hideStarted.fulfill()
                return await hideSample.wait()
            default:
                return nil
            }
        }

        handler.handleCGSEvent(event)
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [olderStarted], timeout: failureBound)
        handler.handleCGSEvent(.visibilityChanged(windowId: windowId, orderedIn: false))
        olderSample.resume(info(orderedIn: true))
        await fulfillment(of: [hideStarted], timeout: failureBound)
        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))

        hideSample.resume()
        await task.value
        XCTAssertEqual(queries, 2)
        XCTAssertTrue(try isBorderSuppressedByOrderOut(in: controller))
        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))
    }

    func testOrderedOutParentBorderStaysHiddenWhileExternalChildHasFocus() throws {
        let controller = try focusedFloatingWindowController()
        defer { cleanup(controller) }
        let manager = controller.workspaceManager
        let child = WindowToken(pid: token.pid, windowId: token.windowId + 1)
        XCTAssertTrue(manager.recordExternalFocus(
            pid: child.pid,
            windowId: child.windowId,
            verifiedManagedParentToken: token
        ))
        XCTAssertEqual(manager.borderFocusToken, token)
        XCTAssertNil(manager.nativeManagedFocusToken)
        let world = WorldView(controller: controller, liveBoundsProvider: { _ in nil })
        let previous = try XCTUnwrap(SurfaceDerivation.deriveBorder(world: world))
        let handler = controller.axEventHandler
        handler.lifecycleQueries.query = { _ in nil }

        handler.handleCGSEvent(.visibilityChanged(windowId: UInt32(token.windowId), orderedIn: false))

        XCTAssertNotNil(handler.lifecycleQueries.task)
        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))
        XCTAssertNil(SurfaceDerivation.deriveAnimationBorder(world: world, previous: previous))
    }

    private func focusedFloatingWindowController() throws -> WMController {
        let controller = WindowAdmissionTestSupport.controller()
        let manager = controller.workspaceManager
        let workspace = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        _ = manager.focusWorkspace(named: "1")
        _ = manager.addWindow(
            WindowAdmissionTestSupport.axRef(for: token),
            pid: token.pid,
            windowId: token.windowId,
            to: workspace,
            mode: .floating
        )
        manager.updateFloatingGeometry(frame: info(orderedIn: true).frame, for: token)
        controller.settings.borders.enabled = true
        XCTAssertTrue(manager.setManagedFocus(token, in: workspace))
        return controller
    }

    private func assertFocusedFloatingWindowBorderRecovers(
        reopenQuery: @escaping @MainActor (UInt32) async throws -> WindowServerInfo?
    ) async throws {
        let controller = try focusedFloatingWindowController()
        defer { cleanup(controller) }
        let manager = controller.workspaceManager
        let world = WorldView(controller: controller, liveBoundsProvider: { _ in nil })
        let initialBorder = try XCTUnwrap(SurfaceDerivation.deriveBorder(world: world))
        XCTAssertEqual(initialBorder.token, token)

        let handler = controller.axEventHandler
        let windowId = UInt32(token.windowId)
        let hidden = info(orderedIn: false)
        handler.lifecycleQueries.query = { _ in hidden }
        handler.handleCGSEvent(.visibilityChanged(windowId: windowId, orderedIn: false))
        await handler.lifecycleQueries.task?.value

        XCTAssertEqual(manager.nativeManagedFocusToken, token)
        XCTAssertEqual(manager.entry(for: token)?.observedState.isNativeWithdrawn, false)
        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))
        XCTAssertNil(SurfaceDerivation.deriveAnimationBorder(world: world, previous: initialBorder))

        handler.lifecycleQueries.query = reopenQuery
        handler.handleCGSEvent(.visibilityChanged(windowId: windowId, orderedIn: true))
        let showQuery = try XCTUnwrap(handler.lifecycleQueries.task)
        await showQuery.value

        XCTAssertEqual(manager.nativeManagedFocusToken, token)
        XCTAssertEqual(manager.entry(for: token)?.observedState.isNativeWithdrawn, false)
        XCTAssertFalse(try isBorderSuppressedByOrderOut(in: controller))
        XCTAssertEqual(SurfaceDerivation.deriveBorder(world: world)?.token, token)
    }

    func testFocusedWindowHiddenByItsAppIsWithdrawnOnceNativeFocusMovesAway() async throws {
        for movesToOwnedSurface in [false, true] {
            let controller = try controller()
            defer { cleanup(controller) }
            let handler = controller.axEventHandler
            let workspace = try XCTUnwrap(controller.workspaceManager.entry(for: token)?.workspaceId)
            XCTAssertTrue(controller.workspaceManager.setManagedFocus(token, in: workspace))
            let hidden = info(orderedIn: false)
            var queries = 0
            handler.lifecycleQueries.query = { _ in
                queries += 1
                return hidden
            }

            handler.handleCGSEvent(.visibilityChanged(windowId: UInt32(token.windowId), orderedIn: false))
            await handler.lifecycleQueries.task?.value
            XCTAssertEqual(controller.workspaceManager.entry(for: token)?.observedState.isNativeWithdrawn, false)
            XCTAssertEqual(controller.workspaceManager.nativeManagedFocusToken, token)

            handler.handleAppDeactivated(pid: token.pid)
            XCTAssertNil(handler.lifecycleQueries.task)
            XCTAssertEqual(queries, 1)

            if movesToOwnedSurface {
                XCTAssertTrue(controller.workspaceManager.recordOwnedSurfaceFocus())
            } else {
                XCTAssertTrue(controller.workspaceManager.recordExternalFocus(pid: token.pid + 1))
            }
            await handler.lifecycleQueries.task?.value
            XCTAssertEqual(queries, 2)
            XCTAssertEqual(controller.workspaceManager.entry(for: token)?.observedState.isNativeWithdrawn, true)

            _ = controller.workspaceManager.recordExternalFocus(pid: token.pid + 2)
            XCTAssertNil(handler.lifecycleQueries.task)
            XCTAssertEqual(queries, 2)
        }
    }

    func testFocusLossRechecksAfterInFlightVisibilityQueryFails() async throws {
        let controller = try focusedFloatingWindowController()
        defer { cleanup(controller) }
        let manager = controller.workspaceManager
        let handler = controller.axEventHandler
        let windowId = UInt32(token.windowId)
        let hidden = info(orderedIn: false)
        handler.applyWindowVisibilityChanged(windowId: windowId, windowInfo: hidden)
        XCTAssertTrue(try isBorderSuppressedByOrderOut(in: controller))

        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "order-out query started")
        var queries = 0
        handler.lifecycleQueries.query = { _ in
            queries += 1
            if queries == 1 {
                started.fulfill()
                _ = await gate.wait()
                throw AXEventHandler.LifecycleQueryError.unavailable
            }
            return hidden
        }

        handler.handleCGSEvent(.visibilityChanged(windowId: windowId, orderedIn: false))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        XCTAssertTrue(manager.recordExternalFocus(pid: token.pid + 1))
        XCTAssertEqual(manager.entry(for: token)?.observedState.isNativeWithdrawn, false)

        gate.resume()
        await task.value
        XCTAssertEqual(queries, 2)
        XCTAssertEqual(manager.entry(for: token)?.observedState.isNativeWithdrawn, true)
        XCTAssertFalse(try isBorderSuppressedByOrderOut(in: controller))
    }

    func testFailedFocusLossRecheckIsNotRepeatedOnSessionChanges() async throws {
        let controller = try focusedFloatingWindowController()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        handler.applyWindowVisibilityChanged(windowId: UInt32(token.windowId), windowInfo: info(orderedIn: false))
        var queries = 0
        handler.lifecycleQueries.query = { _ in
            queries += 1
            return nil
        }

        XCTAssertTrue(controller.workspaceManager.recordExternalFocus(pid: token.pid + 1))
        let recheck = try XCTUnwrap(handler.lifecycleQueries.task)
        await recheck.value
        XCTAssertTrue(try isBorderSuppressedByOrderOut(in: controller))

        controller.handleSessionStateChanged(surfaceScope: .border)
        XCTAssertNil(handler.lifecycleQueries.task)
        XCTAssertEqual(queries, 1)
    }

    func testResolvedOrRetiredDeferredWindowIsNotRequeried() async throws {
        for retires in [false, true] {
            let controller = try controller()
            defer { cleanup(controller) }
            let handler = controller.axEventHandler
            let workspace = try XCTUnwrap(controller.workspaceManager.entry(for: token)?.workspaceId)
            XCTAssertTrue(controller.workspaceManager.setManagedFocus(token, in: workspace))
            let hidden = info(orderedIn: false)
            var queries = 0
            handler.lifecycleQueries.query = { _ in
                queries += 1
                return hidden
            }
            handler.handleCGSEvent(.visibilityChanged(windowId: UInt32(token.windowId), orderedIn: false))
            await handler.lifecycleQueries.task?.value
            XCTAssertTrue(try isBorderSuppressedByOrderOut(in: controller))

            if retires {
                _ = controller.workspaceManager.removeWindow(pid: token.pid, windowId: token.windowId)
            } else {
                handler.applyObservedWindowOrdering(info(orderedIn: true), token: token)
            }
            _ = controller.workspaceManager.recordExternalFocus(pid: token.pid + 1)

            XCTAssertNil(handler.lifecycleQueries.task)
            XCTAssertEqual(queries, 1)
            XCTAssertTrue(handler.lifecycleQueries.borderSuppressions.isEmpty)
        }
    }

    func testHideSampleWaitsForQueuedDestruction() async throws {
        let controller = try controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        let manager = controller.workspaceManager
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "hide sample started")
        let hidden = info(orderedIn: false)
        let token = token
        var queries = 0
        var withdrawnBeforeDestruction: Bool?
        handler.lifecycleQueries.query = { _ in
            queries += 1
            switch queries {
            case 1:
                started.fulfill()
                return await gate.wait()
            case 2:
                withdrawnBeforeDestruction = manager.entry(for: token)?.observedState.isNativeWithdrawn
                return nil
            default:
                return hidden
            }
        }
        handler.handleCGSEvent(.visibilityChanged(windowId: UInt32(token.windowId), orderedIn: false))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        handler.handleCGSEvent(.closed(windowId: UInt32(token.windowId)))
        gate.resume(hidden)
        await task.value
        XCTAssertEqual(withdrawnBeforeDestruction, false)
        XCTAssertNil(manager.entry(for: token))
        XCTAssertEqual(queries, 3)
    }

    func testWithdrawnSlotMovedToNewWindowRechecksThatWindow() async throws {
        let controller = try controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        handler.updateWindowNativeWithdrawalState(true, token: token, requestRefresh: false)
        let replacement = WindowToken(pid: token.pid, windowId: token.windowId + 1)
        let shown = WindowServerInfo(
            id: UInt32(replacement.windowId), pid: replacement.pid, level: 0,
            frame: CGRect(x: 10, y: 10, width: 800, height: 600), isOrderedIn: true
        )
        var queriedWindowIds: [UInt32] = []
        handler.lifecycleQueries.query = { windowId in
            queriedWindowIds.append(windowId)
            return shown
        }

        let result = handler.rekeyManagedWindowIdentity(
            from: token, to: replacement, windowId: UInt32(replacement.windowId),
            axRef: WindowAdmissionTestSupport.axRef(for: replacement)
        )
        XCTAssertEqual(result.committedEntry?.observedState.isNativeWithdrawn, true)
        await handler.lifecycleQueries.task?.value
        XCTAssertEqual(queriedWindowIds, [UInt32(replacement.windowId)])
        XCTAssertEqual(controller.workspaceManager.entry(for: replacement)?.observedState.isNativeWithdrawn, false)
    }

    func testParkedWindowHiddenByItsAppIsWithdrawn() async throws {
        let controller = try controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        controller.workspaceManager.setHiddenState(
            HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: .workspaceInactive),
            for: token
        )
        let hidden = info(orderedIn: false)
        handler.lifecycleQueries.query = { _ in hidden }
        handler.handleCGSEvent(.visibilityChanged(windowId: UInt32(token.windowId), orderedIn: false))
        await handler.lifecycleQueries.task?.value
        XCTAssertEqual(controller.workspaceManager.entry(for: token)?.observedState.isNativeWithdrawn, true)
    }

    func testVisibilitySampleOverlappingWorkspaceSwitchIsResampled() async throws {
        let controller = try controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "visibility query started")
        let hidden = info(orderedIn: false)
        var queries = 0
        handler.lifecycleQueries.query = { _ in
            queries += 1
            guard queries == 1 else { return hidden }
            started.fulfill()
            return await gate.wait()
        }
        handler.handleCGSEvent(.visibilityChanged(windowId: UInt32(token.windowId), orderedIn: false))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        controller.workspaceManager.setHiddenState(
            HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: .workspaceInactive),
            for: token
        )
        gate.resume(info(orderedIn: true))
        await task.value
        XCTAssertEqual(queries, 2)
        XCTAssertEqual(controller.workspaceManager.entry(for: token)?.observedState.isNativeWithdrawn, true)
    }
}
