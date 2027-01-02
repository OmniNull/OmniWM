// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
@testable import OmniWM
import XCTest

@MainActor
final class FocusWithoutRaiseTests: XCTestCase {
    private enum FocusOperation: Equatable {
        case activate(pid_t)
        case focus(WindowToken)
        case submittedFocus(WindowToken)
        case deactivate(WindowToken)
        case activateSameApp(WindowToken)
        case raise
        case order(UInt32)
    }

    private final class ExpiryRecordingSink: EventIntakeSink {
        var expired: [(intentId: IntentID, generation: UInt64)] = []

        func handleIntakeEvent(_ stamped: StampedIntakeEvent) {
            guard case let .intentExpired(intentId, generation) = stamped.event else { return }
            expired.append((intentId, generation))
        }
    }

    private final class FocusRecorder {
        var operations: [FocusOperation] = []
        var deactivateSucceeds = true
        var activateSameAppSucceeds = true
        var onActivateSameApp: ((WindowToken) -> Void)?
        var queuedRaises: [(job: RunLoopJob, completion: @MainActor @Sendable () -> Void)] = []
        var workerAvailable = true
        var coverage: Bool?
        var coverageQueries: [(windowId: UInt32, candidates: Set<UInt32>)] = []
        var heldFocusCompletions: [@MainActor () -> Void]?
    }

    func testCoveredTiledMouseFocusRechecksCoverageOnRetry() throws {
        let fixture = try makeFixture(raiseOnMouseFocus: true)
        let target = addWindow(pid: 820_050, windowId: 820_150, to: fixture.workspaceId, controller: fixture.controller)
        let floating = addWindow(
            pid: 820_051, windowId: 820_151, to: fixture.workspaceId, controller: fixture.controller, mode: .floating
        )
        fixture.recorder.coverage = true

        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let request = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
        fixture.controller.retryManagedFocusFronting(request)

        XCTAssertEqual(fixture.recorder.operations, [.focus(target), .focus(target)])
        XCTAssertEqual(
            fixture.recorder.coverageQueries.map(\.windowId),
            [UInt32(target.windowId), UInt32(target.windowId)]
        )
        XCTAssertEqual(
            fixture.recorder.coverageQueries.map(\.candidates),
            [Set([UInt32(floating.windowId)]), Set([UInt32(floating.windowId)])]
        )

        for coverage: Bool? in [false, nil] {
            fixture.recorder.coverage = coverage
            fixture.recorder.operations.removeAll()
            fixture.controller.retryManagedFocusFronting(request)
            XCTAssertEqual(fixture.recorder.operations, [.focus(target), .raise])
        }
    }

    func testCoverageQuerySkipsIneligibleFocusRequests() throws {
        let cases: [(ManagedFocusOrigin, Bool, TrackedWindowMode, Bool)] = [
            (.focusFollowsMouse, false, .tiling, true),
            (.focusFollowsMouse, true, .floating, true),
            (.focusFollowsMouse, true, .tiling, false),
            (.keyboardOrProgrammatic, true, .tiling, true),
            (.pointerSelection, true, .tiling, true),
            (.pointerHover, true, .tiling, true)
        ]
        for (origin, raiseOnMouseFocus, mode, hasFloat) in cases {
            let fixture = try makeFixture(raiseOnMouseFocus: raiseOnMouseFocus)
            let target = addWindow(
                pid: 820_052, windowId: 820_152, to: fixture.workspaceId, controller: fixture.controller, mode: mode
            )
            if hasFloat {
                _ = addWindow(
                    pid: 820_053, windowId: 820_153, to: fixture.workspaceId, controller: fixture.controller,
                    mode: .floating
                )
            }
            fixture.recorder.coverage = true

            fixture.controller.focusWindow(target, origin: origin)

            XCTAssertTrue(fixture.recorder.coverageQueries.isEmpty)
            XCTAssertEqual(
                fixture.recorder.operations,
                origin == .focusFollowsMouse && !raiseOnMouseFocus
                    ? [.focus(target)] : [.focus(target), .raise]
            )
        }
    }

    func testCoverageCandidatesExcludeInactiveAndMinimizedFloats() throws {
        let fixture = try makeFixture(raiseOnMouseFocus: true)
        let target = addWindow(pid: 820_054, windowId: 820_154, to: fixture.workspaceId, controller: fixture.controller)
        let inactiveWorkspace = try XCTUnwrap(fixture.controller.workspaceManager.workspaceId(
            for: "2",
            createIfMissing: true
        ))
        _ = addWindow(
            pid: 820_055, windowId: 820_155, to: inactiveWorkspace, controller: fixture.controller, mode: .floating
        )
        let minimized = addWindow(
            pid: 820_056, windowId: 820_156, to: fixture.workspaceId, controller: fixture.controller, mode: .floating
        )
        fixture.controller.workspaceManager.setWindowMinimized(true, token: minimized)
        fixture.recorder.coverage = true

        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)

        XCTAssertTrue(fixture.recorder.coverageQueries.isEmpty)
        XCTAssertEqual(fixture.recorder.operations, [.focus(target), .raise])
    }

    func testCoveredMouseFocusPromotionRetainsKeyboardAndClickRaising() throws {
        for origin: ManagedFocusOrigin in [.keyboardOrProgrammatic, .pointerSelection, .pointerHover] {
            let fixture = try makeFixture(raiseOnMouseFocus: true)
            let target = addWindow(
                pid: 820_057,
                windowId: 820_157,
                to: fixture.workspaceId,
                controller: fixture.controller
            )
            _ = addWindow(
                pid: 820_058, windowId: 820_158, to: fixture.workspaceId, controller: fixture.controller,
                mode: .floating
            )
            fixture.recorder.coverage = true

            fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
            fixture.controller.focusWindow(target, origin: origin)

            XCTAssertEqual(fixture.recorder.operations, [.focus(target), .focus(target), .raise])
            XCTAssertEqual(fixture.recorder.coverageQueries.count, 1)
            XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.origin, origin)
        }
    }

    func testCoveredSameAppHandoffRechecksCoverageBeforeActivation() throws {
        for remainsCovered in [true, false] {
            let fixture = try makeFixture(raiseOnMouseFocus: true)
            let source = addWindow(
                pid: 820_059,
                windowId: 820_159,
                to: fixture.workspaceId,
                controller: fixture.controller
            )
            let target = addWindow(
                pid: source.pid,
                windowId: 820_160,
                to: fixture.workspaceId,
                controller: fixture.controller
            )
            _ = addWindow(
                pid: 820_060, windowId: 820_161, to: fixture.workspaceId, controller: fixture.controller,
                mode: .floating
            )
            setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
            fixture.recorder.coverage = true

            fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
            let request = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
            XCTAssertEqual(fixture.recorder.operations, [.deactivate(source)])
            XCTAssertEqual(request.phase, .awaitingSameAppActivation(sourceToken: source))
            fixture.recorder.coverage = remainsCovered
            fixture.controller.axEventHandler.handleIntentExpired(request.requestId)

            XCTAssertEqual(
                fixture.recorder.operations,
                remainsCovered
                    ? [.deactivate(source), .activateSameApp(target)]
                    : [.deactivate(source), .activate(target.pid), .activateSameApp(target), .raise]
            )
            XCTAssertEqual(fixture.recorder.coverageQueries.count, 2)
        }
    }

    func testCoverageQueriesOnlyWhenConfirmationWouldOrderWindow() throws {
        let fixture = try makeFixture(raiseOnMouseFocus: true)
        let target = addWindow(pid: 820_061, windowId: 820_162, to: fixture.workspaceId, controller: fixture.controller)
        _ = addWindow(
            pid: 820_062, windowId: 820_163, to: fixture.workspaceId, controller: fixture.controller, mode: .floating
        )
        fixture.recorder.coverage = true
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let requestId = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest?.requestId)
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: target))
        fixture.controller.axEventHandler.frontmostApplicationPIDProvider = { target.pid }
        fixture.recorder.operations.removeAll()
        fixture.recorder.coverageQueries.removeAll()

        fixture.controller.axEventHandler.handleManagedAppActivation(
            entry: entry, isWorkspaceActive: true, appFullscreen: false,
            source: .focusedWindowChanged, origin: .retry, activeRequestId: requestId
        )

        XCTAssertTrue(fixture.recorder.coverageQueries.isEmpty)
        XCTAssertTrue(fixture.recorder.operations.isEmpty)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        fixture.controller.workspaceManager.setSystemModalFocus(target)

        fixture.controller.axEventHandler.handleManagedAppActivation(
            entry: entry, isWorkspaceActive: true, appFullscreen: false,
            source: .focusedWindowChanged, origin: .retry
        )

        XCTAssertEqual(fixture.recorder.coverageQueries.count, 1)
        XCTAssertTrue(fixture.recorder.operations.isEmpty)
        fixture.recorder.coverage = false

        fixture.controller.axEventHandler.handleManagedAppActivation(
            entry: entry, isWorkspaceActive: true, appFullscreen: false,
            source: .focusedWindowChanged, origin: .retry
        )

        XCTAssertEqual(fixture.recorder.coverageQueries.count, 2)
        XCTAssertEqual(fixture.recorder.operations, [.order(UInt32(target.windowId))])
    }

    func testSameAppHandoffUsesDedicatedPhaseAndDoesNotConsumeRetryBudget() throws {
        let ledger = IntentLedger()
        let workspaceId = WorkspaceDescriptor.ID()
        let sourceToken = WindowToken(pid: 820_001, windowId: 820_101)
        let targetToken = WindowToken(pid: sourceToken.pid, windowId: 820_102)
        let initial = ledger.beginManagedRequest(
            token: targetToken,
            workspaceId: workspaceId,
            origin: .focusFollowsMouse
        )
        ledger.beginManagedFocusRetryRuntimeCapture()

        let staged = try XCTUnwrap(ledger.beginSameAppActivationHandoff(
            requestId: initial.requestId,
            sourceToken: sourceToken
        ))

        XCTAssertEqual(
            staged.phase,
            .awaitingSameAppActivation(sourceToken: sourceToken)
        )
        XCTAssertEqual(staged.retryCount, 0)
        XCTAssertNil(ledger.recordRetry(
            requestId: staged.requestId,
            source: .focusedWindowChanged,
            retryLimit: 5
        ))

        let completed = try XCTUnwrap(ledger.completeSameAppActivationHandoff(
            requestId: staged.requestId
        ))
        ledger.endManagedFocusRetryRuntimeCapture()

        XCTAssertEqual(completed.phase, .awaitingConfirmation)
        XCTAssertEqual(completed.retryCount, 0)
        XCTAssertEqual(ledger.managedFocusRetryRuntimeSnapshot().attempts, 0)
        XCTAssertEqual(ledger.managedFocusRetryRuntimeSnapshot().deadlineRearms, 0)
    }

    func testSameAppHandoffArmsItsOwnDeadlineThenTheSettleDeadline() throws {
        let intake = EventIntake()
        let sink = ExpiryRecordingSink()
        intake.open(sink: sink)
        defer { intake.close() }
        let start = ContinuousClock().now
        let resolution = ContinuousClock().minimumResolution
        var now = start
        let wheel = DeadlineWheel()
        wheel.clock = { now }
        wheel.sleepUntil = { _ in throw CancellationError() }
        defer { wheel.stop() }
        let ledger = IntentLedger()
        ledger.deadlineWheel = wheel
        let sourceToken = WindowToken(pid: 820_003, windowId: 820_301)
        let request = ledger.beginManagedRequest(
            token: WindowToken(pid: sourceToken.pid, windowId: 820_302),
            workspaceId: WorkspaceDescriptor.ID(),
            origin: .focusFollowsMouse
        )
        _ = try XCTUnwrap(ledger.beginSameAppActivationHandoff(
            requestId: request.requestId,
            sourceToken: sourceToken
        ))

        func expire(at instant: ContinuousClock.Instant) -> [(intentId: IntentID, generation: UInt64)] {
            now = instant
            wheel.tick()
            intake.drainNow()
            defer { sink.expired.removeAll() }
            return sink.expired
        }

        let handoffDeadline = start + IntentLedger.sameAppActivationHandoffDeadline
        XCTAssertTrue(expire(at: handoffDeadline - resolution).isEmpty)
        let handoffExpiry = expire(at: handoffDeadline)
        XCTAssertEqual(handoffExpiry.map(\.intentId), [request.requestId])
        let generation = try XCTUnwrap(handoffExpiry.first?.generation)
        XCTAssertTrue(wheel.consumeExpiration(intentId: request.requestId, generation: generation))

        _ = try XCTUnwrap(ledger.completeSameAppActivationHandoff(requestId: request.requestId))
        let settleDeadline = handoffDeadline + IntentLedger.activationSettleDeadline
        XCTAssertTrue(expire(at: settleDeadline - resolution).isEmpty)
        XCTAssertEqual(expire(at: settleDeadline).map(\.intentId), [request.requestId])
    }

    func testStrongerOriginPromotesSameAppHandoffToConfirmationPhase() throws {
        let origins: [ManagedFocusOrigin] = [.pointerHover, .keyboardOrProgrammatic]

        for origin in origins {
            let ledger = IntentLedger()
            let workspaceId = WorkspaceDescriptor.ID()
            let sourceToken = WindowToken(pid: 820_002, windowId: 820_201)
            let targetToken = WindowToken(pid: sourceToken.pid, windowId: 820_202)
            let initial = ledger.beginManagedRequest(
                token: targetToken,
                workspaceId: workspaceId,
                origin: .focusFollowsMouse
            )
            _ = try XCTUnwrap(ledger.beginSameAppActivationHandoff(
                requestId: initial.requestId,
                sourceToken: sourceToken
            ))

            let promoted = ledger.beginManagedRequest(
                token: targetToken,
                workspaceId: workspaceId,
                origin: origin
            )

            XCTAssertEqual(promoted.requestId, initial.requestId)
            XCTAssertEqual(promoted.origin, origin)
            XCTAssertEqual(promoted.phase, .awaitingConfirmation)
        }
    }

    func testSameAppHandoffSourceRekeyPreservesSamePIDAndCancelsCrossPID() throws {
        let workspaceId = WorkspaceDescriptor.ID()
        let source = WindowToken(pid: 820_002, windowId: 820_231)
        let target = WindowToken(pid: source.pid, windowId: 820_232)
        let samePIDSource = WindowToken(pid: source.pid, windowId: 820_233)
        let samePIDLedger = IntentLedger()
        let samePIDRequest = samePIDLedger.beginManagedRequest(
            token: target,
            workspaceId: workspaceId,
            origin: .focusFollowsMouse
        )
        _ = try XCTUnwrap(samePIDLedger.beginSameAppActivationHandoff(
            requestId: samePIDRequest.requestId,
            sourceToken: source
        ))

        samePIDLedger.rekeyManagedRequest(from: source, to: samePIDSource)

        XCTAssertEqual(samePIDLedger.activeManagedRequest?.requestId, samePIDRequest.requestId)
        XCTAssertEqual(samePIDLedger.activeManagedRequest?.token, target)
        XCTAssertEqual(
            samePIDLedger.activeManagedRequest?.phase,
            .awaitingSameAppActivation(sourceToken: samePIDSource)
        )

        let crossPIDLedger = IntentLedger()
        let deadlineWheel = DeadlineWheel()
        crossPIDLedger.deadlineWheel = deadlineWheel
        let crossPIDRequest = crossPIDLedger.beginManagedRequest(
            token: target,
            workspaceId: workspaceId,
            origin: .focusFollowsMouse
        )
        _ = try XCTUnwrap(crossPIDLedger.beginSameAppActivationHandoff(
            requestId: crossPIDRequest.requestId,
            sourceToken: source
        ))
        let deadlineGeneration = deadlineWheel.schedule(
            intentId: crossPIDRequest.requestId,
            after: .seconds(10)
        )

        crossPIDLedger.rekeyManagedRequest(
            from: source,
            to: WindowToken(pid: source.pid + 1, windowId: source.windowId)
        )

        XCTAssertNil(crossPIDLedger.activeManagedRequest)
        XCTAssertEqual(crossPIDLedger.intent(id: crossPIDRequest.requestId)?.phase, .cancelled)
        XCTAssertFalse(deadlineWheel.consumeExpiration(
            intentId: crossPIDRequest.requestId,
            generation: deadlineGeneration
        ))
    }

    func testStrongerRequestPromotesSameAppHandoffToImmediateFronting() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_002,
            windowId: 820_211,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_212,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)

        fixture.controller.focusWindow(target, origin: .pointerHover)

        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(source), .focus(target), .raise]
        )
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.origin, .pointerHover)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.phase, .awaitingConfirmation)
    }

    func testDifferentTargetSupersedesHandoffWithoutSourceRestoreAndIgnoresLateSourceEcho() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_002,
            windowId: 820_241,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let firstTarget = addWindow(
            pid: source.pid,
            windowId: 820_242,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let replacementTarget = addWindow(
            pid: source.pid,
            windowId: 820_243,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let sourceEntry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: source))
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(firstTarget, origin: .focusFollowsMouse)
        let supersededRequestId = try XCTUnwrap(
            fixture.controller.intentLedger.activeManagedRequest?.requestId
        )

        fixture.controller.focusWindow(replacementTarget, origin: .focusFollowsMouse)

        let replacementRequest = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNotEqual(replacementRequest.requestId, supersededRequestId)
        XCTAssertEqual(replacementRequest.token, replacementTarget)
        XCTAssertEqual(
            replacementRequest.phase,
            .awaitingSameAppActivation(sourceToken: source)
        )
        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(source), .deactivate(source)]
        )
        XCTAssertEqual(fixture.controller.intentLedger.intent(id: supersededRequestId)?.phase, .cancelled)
        XCTAssertEqual(fixture.controller.workspaceManager.pendingFocusedToken, replacementTarget)

        let sourceReference = try XCTUnwrap(sourceEntry.axRef)
        fixture.controller.hasStartedServices = true
        fixture.controller.axEventHandler.handleActivationFactsResolved(
            ActivationFacts(
                pid: source.pid,
                source: .focusedWindowChanged,
                origin: .external,
                observationGeneration: 0,
                requestedAtSeq: 0,
                focusedWindow: FocusedWindowFact(
                    axRef: sourceReference,
                    isFullscreen: false,
                    isSystemModalSurface: false
                )
            )
        )
        fixture.controller.hasStartedServices = false

        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest, replacementRequest)
        XCTAssertEqual(fixture.controller.workspaceManager.pendingFocusedToken, replacementTarget)
        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(source), .deactivate(source)]
        )
    }

    func testGestureReversalSupersedesUnconfirmedCrossAppFocus() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let workspace = fixture.workspaceId
        let source = addWindow(pid: 820_002, windowId: 820_241, to: workspace, controller: controller)
        let destination = addWindow(pid: 820_003, windowId: 820_242, to: workspace, controller: controller)
        setFocused(source, in: workspace, controller: controller)
        fixture.recorder.heldFocusCompletions = []
        fixture.recorder.operations.removeAll()

        func land(on token: WindowToken) {
            controller.mouseEventHandler.focusViewportSelectionAfterGesture(
                NiriWindow(token: token), in: workspace, orientation: .horizontal
            )
        }

        land(on: source)
        XCTAssertTrue(fixture.recorder.operations.isEmpty)
        land(on: destination)
        let outgoing = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(outgoing.token, destination)
        XCTAssertEqual(manager.selectedManagedToken, source)
        XCTAssertEqual(manager.pendingFocusedToken, destination)
        fixture.recorder.operations.removeAll()
        land(on: destination)
        XCTAssertTrue(fixture.recorder.operations.isEmpty)
        XCTAssertEqual(controller.intentLedger.activeManagedRequest?.requestId, outgoing.requestId)

        land(on: source)
        let reversal = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(reversal.token, source)
        XCTAssertEqual(manager.pendingFocusedToken, source)
        XCTAssertNotEqual(reversal.requestId, outgoing.requestId)
        XCTAssertFalse(manager.confirmManagedFocus(
            destination, in: workspace, activateWorkspaceOnMonitor: false, requestId: outgoing.requestId
        ))
        XCTAssertEqual(manager.selectedManagedToken, source)
        XCTAssertEqual(manager.pendingFocusedToken, source)
    }

    func testNewFocusFollowsMouseTargetUsesAttemptedCrossAppTargetAsHandoffSource() throws {
        let fixture = try makeFixture()
        let staleWorldFocus = addWindow(
            pid: 820_002,
            windowId: 820_251,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let attemptedTarget = addWindow(
            pid: 820_003,
            windowId: 820_252,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let replacementTarget = addWindow(
            pid: attemptedTarget.pid,
            windowId: 820_253,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(staleWorldFocus, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(attemptedTarget, origin: .focusFollowsMouse)

        XCTAssertEqual(fixture.recorder.operations, [.focus(attemptedTarget)])
        XCTAssertEqual(
            fixture.controller.intentLedger.activeManagedRequest?.phase,
            .awaitingConfirmation
        )
        XCTAssertEqual(fixture.controller.workspaceManager.renderableFocusToken, staleWorldFocus)

        fixture.controller.focusWindow(replacementTarget, origin: .focusFollowsMouse)

        XCTAssertEqual(
            fixture.recorder.operations,
            [.focus(attemptedTarget), .deactivate(attemptedTarget)]
        )
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.token, replacementTarget)
        XCTAssertEqual(
            fixture.controller.intentLedger.activeManagedRequest?.phase,
            .awaitingSameAppActivation(sourceToken: attemptedTarget)
        )
        XCTAssertEqual(fixture.controller.workspaceManager.pendingFocusedToken, replacementTarget)
    }

    func testNewFocusFollowsMouseTargetPrefersAttemptedTargetOverStaleSameAppWorldFocus() throws {
        let fixture = try makeFixture()
        let staleWorldFocus = addWindow(
            pid: 820_004,
            windowId: 820_254,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let attemptedTarget = addWindow(
            pid: staleWorldFocus.pid,
            windowId: 820_255,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let replacementTarget = addWindow(
            pid: staleWorldFocus.pid,
            windowId: 820_256,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(staleWorldFocus, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(attemptedTarget, origin: .focusFollowsMouse)
        let attemptedRequestId = try XCTUnwrap(
            fixture.controller.intentLedger.activeManagedRequest?.requestId
        )
        fixture.controller.axEventHandler.handleIntentExpired(attemptedRequestId)

        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(staleWorldFocus), .activateSameApp(attemptedTarget)]
        )
        XCTAssertEqual(
            fixture.controller.intentLedger.activeManagedRequest?.phase,
            .awaitingConfirmation
        )
        XCTAssertEqual(fixture.controller.workspaceManager.renderableFocusToken, staleWorldFocus)

        fixture.controller.focusWindow(replacementTarget, origin: .focusFollowsMouse)

        XCTAssertEqual(
            fixture.recorder.operations,
            [
                .deactivate(staleWorldFocus),
                .activateSameApp(attemptedTarget),
                .deactivate(attemptedTarget)
            ]
        )
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.token, replacementTarget)
        XCTAssertEqual(
            fixture.controller.intentLedger.activeManagedRequest?.phase,
            .awaitingSameAppActivation(sourceToken: attemptedTarget)
        )
        XCTAssertEqual(fixture.controller.workspaceManager.pendingFocusedToken, replacementTarget)
    }

    func testCrossAppFocusOnlyEmitsOnlySpecificWindowFocus() throws {
        let fixture = try makeFixture()
        let target = addWindow(
            pid: 820_010,
            windowId: 820_110,
            to: fixture.workspaceId,
            controller: fixture.controller
        )

        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)

        XCTAssertEqual(fixture.recorder.operations, [.focus(target)])
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.origin, .focusFollowsMouse)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.phase, .awaitingConfirmation)
    }

    func testRaiseEnabledFocusFollowsMouseAndNonFFMOriginsRetainFullFronting() throws {
        let cases: [(ManagedFocusOrigin, Bool)] = [
            (.focusFollowsMouse, true),
            (.pointerHover, false),
            (.pointerSelection, false),
            (.keyboardOrProgrammatic, false)
        ]

        for (origin, raiseOnMouseFocus) in cases {
            let fixture = try makeFixture(raiseOnMouseFocus: raiseOnMouseFocus)
            let target = addWindow(
                pid: 820_011,
                windowId: 820_111,
                to: fixture.workspaceId,
                controller: fixture.controller
            )

            fixture.controller.focusWindow(target, origin: origin)

            XCTAssertEqual(
                fixture.recorder.operations,
                [.focus(target), .raise],
                "origin=\(origin), raiseOnMouseFocus=\(raiseOnMouseFocus)"
            )
        }
    }

    func testRaiseEnabledSameAppFocusFollowsMouseSkipsHandoffAndFrontsImmediately() throws {
        let fixture = try makeFixture(raiseOnMouseFocus: true)
        let source = addWindow(
            pid: 820_011,
            windowId: 820_131,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_132,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()

        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)

        XCTAssertEqual(
            fixture.recorder.operations,
            [.focus(target), .raise]
        )
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.phase, .awaitingConfirmation)
    }

    func testDeferredRetryRaisesAfterImmediateFocusAndProbesOnlyAfterWorkerCompletion() throws {
        for sameApp in [false, true] {
            let fixture = try makeFixture()
            let source = addWindow(
                pid: 830_001,
                windowId: 830_101,
                to: fixture.workspaceId,
                controller: fixture.controller
            )
            let target = addWindow(
                pid: sameApp ? source.pid : source.pid + 1,
                windowId: 830_102, to: fixture.workspaceId, controller: fixture.controller
            )
            setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
            let request = try XCTUnwrap(fixture.controller.focusWindow(
                target, raisesWindow: false, defersRetryRaise: true
            ))
            XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
            XCTAssertEqual(fixture.recorder.queuedRaises.count, sameApp ? 1 : 0)
            fixture.recorder.operations.removeAll()
            var probes = 0
            fixture.controller.hasStartedServices = true
            fixture.controller.factResolver.factProvider = { _ in probes += 1
                return nil
            }

            fixture.controller.axEventHandler.handleIntentExpired(request.requestId)
            fixture.controller.axEventHandler.handleIntentExpired(request.requestId)

            XCTAssertEqual(fixture.recorder.operations, sameApp ? [] : [.submittedFocus(target)])
            XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
            XCTAssertEqual(probes, 0)
            XCTAssertEqual(fixture.controller.workspaceManager.nativeManagedFocusToken, source)
            let queued = try XCTUnwrap(fixture.recorder.queuedRaises.first)
            queued.completion()
            queued.completion()
            XCTAssertEqual(probes, 1)
            XCTAssertFalse(fixture.recorder.operations.contains(.raise))
            fixture.recorder.operations.removeAll()

            fixture.controller.axEventHandler.handleIntentExpired(request.requestId)

            XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
            XCTAssertEqual(fixture.recorder.queuedRaises.count, 2)
            XCTAssertEqual(probes, 1)
        }
    }

    func testDeferredRetryNativeConfirmationCancelsWorkerWithoutDelayingBorderOwnership() throws {
        for immediate in [false, true] {
            let fixture = try makeFixture()
            let target = addWindow(
                pid: 830_003,
                windowId: 830_103,
                to: fixture.workspaceId,
                controller: fixture.controller
            )
            if immediate {
                let source = addWindow(
                    pid: target.pid,
                    windowId: 830_113,
                    to: fixture.workspaceId,
                    controller: fixture.controller
                )
                setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
            }
            let request = try XCTUnwrap(fixture.controller.focusWindow(
                target, raisesWindow: false, defersRetryRaise: true
            ))
            if !immediate {
                fixture.controller.axEventHandler.handleIntentExpired(request.requestId)
            }
            XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
            let queued = try XCTUnwrap(fixture.recorder.queuedRaises.first)
            let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: target))
            fixture.controller.axEventHandler.handleManagedAppActivation(
                entry: entry, isWorkspaceActive: true, appFullscreen: false, activeRequestId: request.requestId
            )
            XCTAssertTrue(queued.job.isCancelled)
            XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
            XCTAssertEqual(fixture.controller.workspaceManager.nativeManagedFocusToken, target)
            XCTAssertEqual(fixture.controller.workspaceManager.borderFocusToken, target)
            var probes = 0
            fixture.controller.hasStartedServices = true
            fixture.controller.factResolver.factProvider = { _ in probes += 1
                return nil
            }
            queued.completion()
            XCTAssertEqual(probes, 0)
        }
    }

    func testDeferredRetrySupersededOrReissuedRequestRejectsOldWorkerCompletion() throws {
        for immediate in [false, true] {
            for sameWindow in [false, true] {
                try assertSupersededOrReissuedRequestRejectsOldWorkerCompletion(
                    immediate: immediate,
                    sameWindow: sameWindow
                )
            }
        }
    }

    private func assertSupersededOrReissuedRequestRejectsOldWorkerCompletion(
        immediate: Bool,
        sameWindow: Bool
    ) throws {
        let fixture = try makeFixture()
        let target = addWindow(
            pid: 830_004,
            windowId: 830_104,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let other = addWindow(
            pid: immediate ? target.pid : 830_005,
            windowId: 830_105,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        if immediate {
            let source = addWindow(
                pid: target.pid,
                windowId: 830_114,
                to: fixture.workspaceId,
                controller: fixture.controller
            )
            setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        }
        let first = try XCTUnwrap(fixture.controller.focusWindow(
            target, raisesWindow: false, defersRetryRaise: true
        ))
        if !immediate {
            fixture.controller.axEventHandler.handleIntentExpired(first.requestId)
        }
        let old = try XCTUnwrap(fixture.recorder.queuedRaises.first)
        let current = try XCTUnwrap(fixture.controller.focusWindow(
            sameWindow ? target : other, raisesWindow: false, defersRetryRaise: true
        ))
        XCTAssertTrue(old.job.isCancelled)
        if !immediate {
            fixture.controller.axEventHandler.handleIntentExpired(current.requestId)
        }
        XCTAssertEqual(fixture.recorder.queuedRaises.count, 2)
        var probes = 0
        fixture.controller.hasStartedServices = true
        fixture.controller.factResolver.factProvider = { _ in probes += 1
            return nil
        }
        old.completion()
        XCTAssertEqual(probes, 0)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.requestId, current.requestId)
        fixture.recorder.queuedRaises[1].completion()
        XCTAssertEqual(probes, 1)
    }

    func testDeferredRetryUnavailableWorkerStillProbesWithoutMainThreadRaise() throws {
        for immediate in [false, true] {
            let fixture = try makeFixture()
            fixture.recorder.workerAvailable = false
            let target = addWindow(
                pid: 830_006,
                windowId: 830_106,
                to: fixture.workspaceId,
                controller: fixture.controller
            )
            if immediate {
                let source = addWindow(
                    pid: target.pid,
                    windowId: 830_116,
                    to: fixture.workspaceId,
                    controller: fixture.controller
                )
                setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
            }
            var probes = 0
            fixture.controller.hasStartedServices = true
            fixture.controller.factResolver.factProvider = { _ in probes += 1
                return nil
            }
            let request = try XCTUnwrap(fixture.controller.focusWindow(
                target, raisesWindow: false, defersRetryRaise: true
            ))
            if !immediate {
                XCTAssertEqual(probes, 0)
                fixture.recorder.operations.removeAll()
                fixture.controller.axEventHandler.handleIntentExpired(request.requestId)
            }
            XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
            XCTAssertEqual(probes, 1)
            XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.requestId, request.requestId)
            XCTAssertTrue(fixture.recorder.queuedRaises.isEmpty)
        }
    }

    func testSkippingInitialRaiseFocusesExactWindowWithoutActivationAndFullRetry() throws {
        for sameApp in [false, true] {
            let fixture = try makeFixture()
            let source = addWindow(
                pid: 820_050,
                windowId: 820_150,
                to: fixture.workspaceId,
                controller: fixture.controller
            )
            let target = addWindow(
                pid: sameApp ? source.pid : source.pid + 1,
                windowId: 820_151,
                to: fixture.workspaceId,
                controller: fixture.controller
            )
            setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
            fixture.recorder.operations.removeAll()

            let request = try XCTUnwrap(fixture.controller.focusWindow(target, raisesWindow: false))

            XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
            XCTAssertEqual(request.origin, .keyboardOrProgrammatic)
            XCTAssertEqual(request.phase, .awaitingConfirmation)
            XCTAssertEqual(fixture.controller.workspaceManager.pendingFocusedToken, target)
            XCTAssertEqual(fixture.controller.workspaceManager.nativeManagedFocusToken, source)
            XCTAssertEqual(fixture.controller.workspaceManager.borderFocusToken, source)
            fixture.recorder.operations.removeAll()

            fixture.controller.axEventHandler.handleIntentExpired(request.requestId)

            XCTAssertEqual(fixture.recorder.operations, [.focus(target), .raise])
        }
    }

    func testSkippingInitialRaiseRetainsNativeConfirmationAndBorderOwnership() throws {
        let fixture = try makeFixture()
        let target = addWindow(
            pid: 820_052,
            windowId: 820_152,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let request = try XCTUnwrap(fixture.controller.focusWindow(target, raisesWindow: false))
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: target))
        fixture.recorder.operations.removeAll()

        fixture.controller.axEventHandler.handleManagedAppActivation(
            entry: entry,
            isWorkspaceActive: true,
            appFullscreen: false,
            activeRequestId: request.requestId
        )

        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
        XCTAssertEqual(fixture.controller.workspaceManager.nativeManagedFocusToken, target)
        XCTAssertEqual(fixture.controller.workspaceManager.borderFocusToken, target)
        fixture.controller.axEventHandler.handleIntentExpired(request.requestId)
        fixture.controller.retryManagedFocusFronting(request)
        XCTAssertTrue(fixture.recorder.operations.isEmpty)
    }

    func testSkippingInitialRaiseCannotReviveStaleSupersededOrCancelledRetry() throws {
        let fixture = try makeFixture()
        let first = addWindow(
            pid: 820_053,
            windowId: 820_153,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let replacement = addWindow(
            pid: 820_054,
            windowId: 820_154,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let firstRequest = try XCTUnwrap(fixture.controller.focusWindow(first, raisesWindow: false))
        let staleGeneration = fixture.controller.deadlineWheel.schedule(
            intentId: firstRequest.requestId,
            after: .seconds(10)
        )
        _ = fixture.controller.deadlineWheel.schedule(intentId: firstRequest.requestId, after: .seconds(10))
        fixture.recorder.operations.removeAll()

        fixture.controller.axEventHandler.handleIntentExpired(
            firstRequest.requestId,
            deadlineGeneration: staleGeneration
        )

        XCTAssertTrue(fixture.recorder.operations.isEmpty)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.requestId, firstRequest.requestId)
        let replacementRequest = try XCTUnwrap(fixture.controller.focusWindow(replacement, raisesWindow: false))
        fixture.recorder.operations.removeAll()

        fixture.controller.axEventHandler.handleIntentExpired(firstRequest.requestId)
        fixture.controller.retryManagedFocusFronting(firstRequest)

        XCTAssertTrue(fixture.recorder.operations.isEmpty)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.requestId, replacementRequest.requestId)
        _ = fixture.controller.cancelManagedFocusRequest(replacementRequest)
        fixture.controller.axEventHandler.handleIntentExpired(replacementRequest.requestId)
        fixture.controller.retryManagedFocusFronting(replacementRequest)
        XCTAssertTrue(fixture.recorder.operations.isEmpty)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testRetriedSystemModalConfirmationOrdersUnlessFocusFollowsMouseOmitsExplicitRaise() throws {
        let cases: [(ManagedFocusOrigin, Bool, [FocusOperation])] = [
            (.focusFollowsMouse, false, []),
            (.focusFollowsMouse, true, [.order(820_141)]),
            (.pointerHover, false, [.order(820_142)])
        ]

        for (index, testCase) in cases.enumerated() {
            let (origin, raiseOnMouseFocus, expectedOperations) = testCase
            let fixture = try makeFixture(raiseOnMouseFocus: raiseOnMouseFocus)
            let target = addWindow(
                pid: pid_t(820_040 + index),
                windowId: 820_140 + index,
                to: fixture.workspaceId,
                controller: fixture.controller
            )
            fixture.controller.focusWindow(target, origin: origin)
            let requestId = try XCTUnwrap(
                fixture.controller.intentLedger.activeManagedRequest?.requestId
            )
            let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: target))
            fixture.recorder.operations.removeAll()
            fixture.controller.workspaceManager.setSystemModalFocus(target)
            fixture.controller.axEventHandler.frontmostApplicationPIDProvider = { target.pid }

            fixture.controller.axEventHandler.handleManagedAppActivation(
                entry: entry,
                isWorkspaceActive: true,
                appFullscreen: false,
                source: .focusedWindowChanged,
                origin: .retry,
                activeRequestId: requestId
            )

            XCTAssertEqual(
                fixture.recorder.operations,
                expectedOperations,
                "origin=\(origin), raiseOnMouseFocus=\(raiseOnMouseFocus)"
            )
        }
    }

    func testFocusWindowExecutesFromAuthoritativeMergedOrigin() throws {
        let fixture = try makeFixture()
        let target = addWindow(
            pid: 820_012,
            windowId: 820_112,
            to: fixture.workspaceId,
            controller: fixture.controller
        )

        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        fixture.controller.focusWindow(target, origin: .pointerHover)

        XCTAssertEqual(
            fixture.recorder.operations,
            [.focus(target), .focus(target), .raise]
        )
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.origin, .pointerHover)
    }

    func testDisablingFocusFollowsMousePreservesStrongerMergedRequest() throws {
        let fixture = try makeFixture()
        let target = addWindow(
            pid: 820_012,
            windowId: 820_122,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        fixture.controller.focusWindow(target, origin: .pointerHover)
        let requestId = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest?.requestId)

        fixture.controller.setFocusFollowsMouse(false)

        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.requestId, requestId)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.origin, .pointerHover)
        XCTAssertEqual(fixture.controller.workspaceManager.pendingFocusedToken, target)
    }

    func testRepeatedHoverLeavesSameAppModalFocusToTheApplication() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let workspace = fixture.workspaceId
        let source = addWindow(pid: 820_013, windowId: 21_410, to: workspace, controller: controller)
        let dialog = addWindow(
            pid: source.pid,
            windowId: 25_246,
            to: workspace,
            controller: controller,
            mode: .floating
        )
        setFocused(source, in: workspace, controller: controller)
        setDialogModality(true, for: dialog, in: workspace, controller: controller)
        fixture.recorder.operations.removeAll()

        try moveOverFloatingTarget(dialog, in: workspace, controller: controller)
        if let request = controller.intentLedger.activeManagedRequest {
            controller.axEventHandler.handleIntentExpired(request.requestId)
        }
        controller.mouseEventHandler.state.lastFocusFollowsMouseTime = .distantPast
        try moveOverFloatingTarget(dialog, in: workspace, controller: controller)

        XCTAssertEqual(fixture.recorder.operations, [])
        XCTAssertNil(controller.intentLedger.activeManagedRequest)
        XCTAssertNil(controller.workspaceManager.pendingFocusedToken)
        XCTAssertEqual(controller.workspaceManager.nativeManagedFocusToken, source)

        controller.focusWindow(dialog, origin: .keyboardOrProgrammatic)
        XCTAssertEqual(fixture.recorder.operations, [.focus(dialog), .raise])
    }

    func testHoveringTheWorkbookKeepsItsFocusedModalWithAndWithoutAWindowId() throws {
        for useWindowId in [true, false] {
            try assertHoverKeepsFocusedModal(useWindowId: useWindowId)
        }
    }

    private func assertHoverKeepsFocusedModal(useWindowId: Bool) throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let workspace = fixture.workspaceId
        controller.niriLayoutHandler.enableNiriLayout()
        controller.focusPolicyEngine.screenshotSelectionActiveProvider = { false }
        let workbook = addWindow(pid: 820_013, windowId: 21_410, to: workspace, controller: controller)
        let dialog = addWindow(
            pid: workbook.pid, windowId: 25_246, to: workspace, controller: controller, mode: .floating
        )
        let engine = try XCTUnwrap(controller.niriEngine)
        let node = engine.addWindow(token: workbook, to: workspace, afterSelection: nil)
        let frame = try XCTUnwrap(controller.workspaceManager.monitor(for: workspace)).visibleFrame
        node.frame = frame
        node.renderedFrame = frame
        setDialogModality(true, for: dialog, in: workspace, controller: controller)
        setFocused(dialog, in: workspace, controller: controller)
        fixture.recorder.operations.removeAll()

        controller.mouseEventHandler.dispatchMouseMoved(
            at: frame.center, windowIdUnderPointer: useWindowId ? workbook.windowId : nil
        )

        XCTAssertNil(controller.mouseEventHandler.latestFocusFollowsMouseToken())
        XCTAssertTrue(fixture.recorder.operations.isEmpty)
        XCTAssertNil(controller.intentLedger.activeManagedRequest)
        XCTAssertNil(controller.workspaceManager.pendingFocusedToken)
        XCTAssertEqual(controller.workspaceManager.nativeManagedFocusToken, dialog)

        controller.focusWindow(workbook, origin: .keyboardOrProgrammatic)
        XCTAssertEqual(fixture.recorder.operations, [.focus(workbook), .raise])
    }

    func testLearningThatTheFocusedWindowIsModalCancelsThePendingHover() throws {
        for isModal: Bool? in [nil, false] {
            let fixture = try makeFixture()
            let controller = fixture.controller
            let workspace = fixture.workspaceId
            let source = addWindow(
                pid: 820_013, windowId: 25_246, to: workspace, controller: controller, mode: .floating
            )
            let target = addWindow(
                pid: source.pid, windowId: 21_410, to: workspace, controller: controller, mode: .floating
            )
            setDialogModality(isModal, for: source, in: workspace, controller: controller)
            setFocused(source, in: workspace, controller: controller)
            fixture.recorder.operations.removeAll()

            let request = try hoverFloatingTarget(target, in: workspace, controller: controller)
            XCTAssertEqual(fixture.recorder.operations, [.deactivate(source)])
            setDialogModality(true, for: source, in: workspace, controller: controller)
            controller.axEventHandler.handleIntentExpired(request.requestId)

            XCTAssertEqual(fixture.recorder.operations, [.deactivate(source), .activateSameApp(source)])
            XCTAssertNil(controller.intentLedger.activeManagedRequest)
            XCTAssertNil(controller.workspaceManager.pendingFocusedToken)
        }
    }

    func testFocusedModalStillAllowsHoverIntoAnotherAppAndRaiseOnMouseFocus() throws {
        for sameApp in [false, true] {
            let fixture = try makeFixture(raiseOnMouseFocus: sameApp)
            let controller = fixture.controller
            let workspace = fixture.workspaceId
            let source = addWindow(
                pid: 820_013, windowId: 25_246, to: workspace, controller: controller, mode: .floating
            )
            let target = addWindow(
                pid: sameApp ? source.pid : source.pid + 1, windowId: 21_410,
                to: workspace, controller: controller, mode: .floating
            )
            setDialogModality(true, for: source, in: workspace, controller: controller)
            setFocused(source, in: workspace, controller: controller)
            fixture.recorder.operations.removeAll()

            let request = try hoverFloatingTarget(target, in: workspace, controller: controller)
            XCTAssertEqual(request.token, target)
            XCTAssertEqual(fixture.recorder.operations, sameApp ? [.focus(target), .raise] : [.focus(target)])
        }
    }

    func testHoveringASameAppPanelKeepsTheFocusedWindow() throws {
        for sameApp in [true, false] {
            let fixture = try makeFixture()
            let controller = fixture.controller
            let workspace = fixture.workspaceId
            let source = addWindow(pid: 820_013, windowId: 781, to: workspace, controller: controller, mode: .floating)
            let panel = addWindow(
                pid: sameApp ? source.pid : source.pid + 1, windowId: 790,
                to: workspace, controller: controller, mode: .floating
            )
            setPanelSubrole(for: panel, in: workspace, controller: controller)
            setFocused(source, in: workspace, controller: controller)
            fixture.recorder.operations.removeAll()

            try moveOverFloatingTarget(panel, in: workspace, controller: controller)

            XCTAssertEqual(fixture.recorder.operations, sameApp ? [] : [.focus(panel)])
            XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, sameApp ? nil : panel)
        }
    }

    func testHoverStillFocusesAPanelWithRaisingAndAnOrdinaryFloatOfTheSameApp() throws {
        for isPanel in [true, false] {
            let fixture = try makeFixture(raiseOnMouseFocus: isPanel)
            let controller = fixture.controller
            let workspace = fixture.workspaceId
            let source = addWindow(pid: 820_014, windowId: 782, to: workspace, controller: controller, mode: .floating)
            let float = addWindow(
                pid: source.pid,
                windowId: 791,
                to: workspace,
                controller: controller,
                mode: .floating
            )
            if isPanel { setPanelSubrole(for: float, in: workspace, controller: controller) }
            setFocused(source, in: workspace, controller: controller)

            try moveOverFloatingTarget(float, in: workspace, controller: controller)

            XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, float, "panel \(isPanel)")
        }
    }

    private func setPanelSubrole(
        for token: WindowToken, in workspaceId: WorkspaceDescriptor.ID, controller: WMController
    ) {
        controller.workspaceManager.setManagedReplacementMetadata(
            ManagedReplacementMetadata(
                bundleId: nil, workspaceId: workspaceId, mode: .floating,
                role: kAXWindowRole, subrole: kAXFloatingWindowSubrole
            ),
            for: token
        )
    }

    func testLearningModalityCancelsThePendingHoverAndRestoresItsSource() throws {
        for isModal: Bool? in [nil, false] {
            let fixture = try makeFixture()
            let controller = fixture.controller
            let workspace = fixture.workspaceId
            let source = addWindow(pid: 820_013, windowId: 21_410, to: workspace, controller: controller)
            let dialog = addWindow(
                pid: source.pid, windowId: 25_246, to: workspace, controller: controller, mode: .floating
            )
            setFocused(source, in: workspace, controller: controller)
            setDialogModality(isModal, for: dialog, in: workspace, controller: controller)
            fixture.recorder.operations.removeAll()

            let request = try hoverFloatingTarget(dialog, in: workspace, controller: controller)
            XCTAssertEqual(fixture.recorder.operations, [.deactivate(source)])
            setDialogModality(true, for: dialog, in: workspace, controller: controller)
            controller.axEventHandler.handleIntentExpired(request.requestId)

            XCTAssertEqual(fixture.recorder.operations, [.deactivate(source), .activateSameApp(source)])
            XCTAssertNil(controller.intentLedger.activeManagedRequest)
            XCTAssertNil(controller.workspaceManager.pendingFocusedToken)
        }
    }

    func testModalHoverStillEntersAnotherAppAndHonoursRaiseOnMouseFocus() throws {
        for sameApp in [false, true] {
            let fixture = try makeFixture(raiseOnMouseFocus: sameApp)
            let controller = fixture.controller
            let workspace = fixture.workspaceId
            let source = addWindow(pid: 820_013, windowId: 21_410, to: workspace, controller: controller)
            let dialog = addWindow(
                pid: sameApp ? source.pid : source.pid + 1, windowId: 25_246,
                to: workspace, controller: controller, mode: .floating
            )
            setFocused(source, in: workspace, controller: controller)
            setDialogModality(true, for: dialog, in: workspace, controller: controller)
            fixture.recorder.operations.removeAll()

            let request = try hoverFloatingTarget(dialog, in: workspace, controller: controller)
            XCTAssertEqual(request.token, dialog)
            XCTAssertEqual(fixture.recorder.operations, sameApp ? [.focus(dialog), .raise] : [.focus(dialog)])
        }
    }

    private func setDialogModality(
        _ isModal: Bool?, for token: WindowToken, in workspaceId: WorkspaceDescriptor.ID, controller: WMController
    ) {
        let ax = WindowAdmissionTestSupport.dialogEvidence(isModal: isModal).facts
        let facts = WindowRuleFacts(appName: nil, ax: ax, sizeConstraints: nil, windowServer: nil)
        let metadata = controller.axEventHandler.makeManagedReplacementMetadata(
            bundleId: nil, workspaceId: workspaceId, mode: .floating, facts: facts
        )
        controller.workspaceManager.setManagedReplacementMetadata(metadata, for: token)
    }

    func testSameAppFocusOnlyStagesDeactivationBeforeTargetActivation() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_013,
            windowId: 820_113,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_114,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()

        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)

        let request = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(fixture.recorder.operations, [.deactivate(source)])
        XCTAssertEqual(request.phase, .awaitingSameAppActivation(sourceToken: source))
        XCTAssertEqual(request.retryCount, 0)

        fixture.controller.axEventHandler.handleIntentExpired(request.requestId)

        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(source), .activateSameApp(target)]
        )
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.phase, .awaitingConfirmation)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.retryCount, 0)

        let ledger = fixture.controller.intentLedger
        let issued = ledger.issuanceWatermark()
        let pending = try XCTUnwrap(ledger.activeManagedRequest)
        let repeated = fixture.controller.focusWindow(target, origin: .focusFollowsMouse)

        XCTAssertEqual(repeated, pending)
        XCTAssertEqual(ledger.issuanceWatermark(), issued)
        XCTAssertEqual(ledger.activeManagedRequest, pending)
        XCTAssertEqual(fixture.recorder.operations, [.deactivate(source), .activateSameApp(target)])

        fixture.controller.axEventHandler.handleIntentExpired(request.requestId)
        XCTAssertEqual(
            ledger.activeManagedRequest?.phase,
            .awaitingSameAppActivation(sourceToken: source, isRetry: true)
        )
    }

    func testSameAppTargetActivationPrecedesConfirmationPhaseAndSettleRearm() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_013,
            windowId: 820_143,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_144,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let requestId = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest?.requestId)
        var phaseAtTargetActivation: ManagedFocusRequest.Phase?
        fixture.recorder.onActivateSameApp = { activatedToken in
            guard activatedToken == target else { return }
            phaseAtTargetActivation = fixture.controller.intentLedger.activeManagedRequest?.phase
        }

        fixture.controller.axEventHandler.handleIntentExpired(requestId)

        XCTAssertEqual(
            phaseAtTargetActivation,
            .awaitingSameAppActivation(sourceToken: source)
        )
        XCTAssertEqual(
            fixture.controller.intentLedger.activeManagedRequest?.phase,
            .awaitingConfirmation
        )
    }

    func testNilFactAfterRetriedSameAppHandoffAdvancesRetryState() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_013,
            windowId: 820_163,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_164,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let requestId = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest?.requestId)
        fixture.controller.axEventHandler.handleIntentExpired(requestId)

        fixture.controller.axEventHandler.handleIntentExpired(requestId)

        XCTAssertEqual(
            fixture.controller.intentLedger.activeManagedRequest?.phase,
            .awaitingSameAppActivation(sourceToken: source, isRetry: true)
        )
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.retryCount, 0)
        fixture.controller.factResolver.factProvider = { _ in nil }
        fixture.controller.hasStartedServices = true
        fixture.controller.eventIntake.open(sink: fixture.controller.eventInterpreter)
        defer {
            fixture.controller.hasStartedServices = false
            fixture.controller.eventIntake.close()
        }

        fixture.controller.axEventHandler.handleIntentExpired(requestId)
        fixture.controller.eventIntake.drainNow()

        XCTAssertEqual(
            fixture.recorder.operations,
            [
                .deactivate(source),
                .activateSameApp(target),
                .deactivate(source),
                .activateSameApp(target)
            ]
        )
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.phase, .awaitingConfirmation)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.retryCount, 1)
        XCTAssertEqual(fixture.controller.workspaceManager.pendingFocusedToken, target)
    }

    func testStaleHandoffDeadlineGenerationCannotRetryPromotedRequest() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_013,
            windowId: 820_153,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_154,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let requestId = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest?.requestId)
        let staleGeneration = fixture.controller.deadlineWheel.schedule(
            intentId: requestId,
            after: .seconds(10)
        )
        fixture.controller.focusWindow(target, origin: .pointerHover)
        fixture.recorder.operations.removeAll()

        fixture.controller.axEventHandler.handleIntentExpired(
            requestId,
            deadlineGeneration: staleGeneration
        )

        XCTAssertTrue(fixture.recorder.operations.isEmpty)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.requestId, requestId)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.origin, .pointerHover)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.phase, .awaitingConfirmation)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.retryCount, 0)
        XCTAssertEqual(fixture.controller.workspaceManager.pendingFocusedToken, target)
    }

    func testSameAppHandoffReadsRaiseSettingLiveAtActivation() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_013,
            windowId: 820_133,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_134,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let requestId = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest?.requestId)

        fixture.controller.settings.focus.raiseOnMouseFocus = true
        fixture.controller.axEventHandler.handleIntentExpired(requestId)

        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(source), .activate(target.pid), .activateSameApp(target), .raise]
        )
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.phase, .awaitingConfirmation)
    }

    func testIntermediateMissingFocusedWindowPreservesSameAppHandoff() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_013,
            windowId: 820_123,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_124,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let request = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
        fixture.controller.hasStartedServices = true

        fixture.controller.axEventHandler.handleActivationFactsResolved(
            ActivationFacts(
                pid: target.pid,
                source: .focusedWindowChanged,
                origin: .external,
                observationGeneration: 0,
                requestedAtSeq: 0,
                focusedWindow: nil
            )
        )

        XCTAssertEqual(fixture.recorder.operations, [.deactivate(source)])
        XCTAssertEqual(
            fixture.controller.intentLedger.activeManagedRequest?.phase,
            .awaitingSameAppActivation(sourceToken: source)
        )
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.requestId, request.requestId)
        XCTAssertEqual(fixture.controller.workspaceManager.pendingFocusedToken, target)
    }

    func testSameAppDeactivationFailureCancelsBothPendingOwners() throws {
        let fixture = try makeFixture()
        fixture.recorder.deactivateSucceeds = false
        let source = addWindow(
            pid: 820_014,
            windowId: 820_114,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_115,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()

        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)

        XCTAssertEqual(fixture.recorder.operations, [.deactivate(source)])
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
    }

    func testSameAppActivationFailureAttemptsSourceRollbackAndCancels() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_014,
            windowId: 820_124,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_125,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let requestId = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest?.requestId)
        fixture.recorder.activateSameAppSucceeds = false

        fixture.controller.axEventHandler.handleIntentExpired(requestId)

        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(source), .activateSameApp(target), .activateSameApp(source)]
        )
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
    }

    func testDisablingFocusFollowsMouseRollsBackSameAppHandoff() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_015,
            windowId: 820_115,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_116,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let requestId = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest?.requestId)

        fixture.controller.setFocusFollowsMouse(false)

        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(source), .activateSameApp(source)]
        )
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
        fixture.controller.axEventHandler.handleIntentExpired(requestId)
        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(source), .activateSameApp(source)]
        )
    }

    func testServiceStopDuringSameAppHandoffRestoresSourceAndRetiresBothOwners() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_015,
            windowId: 820_125,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_126,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.hasStartedServices = true
        fixture.controller.axEventHandler.frontmostApplicationPIDProvider = { source.pid }
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let requestId = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest?.requestId)

        fixture.controller.serviceLifecycleManager.stop()

        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(source), .activateSameApp(source)]
        )
        XCTAssertFalse(fixture.controller.hasStartedServices)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
        fixture.controller.axEventHandler.handleIntentExpired(requestId)
        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(source), .activateSameApp(source)]
        )
    }

    func testPointerLeavingPendingTargetRollsBackSameAppHandoff() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_015,
            windowId: 820_135,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_136,
            to: fixture.workspaceId,
            controller: fixture.controller,
            mode: .floating
        )
        let monitor = try XCTUnwrap(fixture.controller.workspaceManager.monitor(for: fixture.workspaceId))
        let targetFrame = CGRect(
            x: monitor.visibleFrame.minX + 40,
            y: monitor.visibleFrame.minY + 40,
            width: 240,
            height: 160
        )
        fixture.controller.workspaceManager.updateFloatingGeometry(frame: targetFrame, for: target)
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()

        fixture.controller.mouseEventHandler.dispatchMouseMoved(
            at: targetFrame.center,
            windowIdUnderPointer: target.windowId
        )
        let requestId = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest?.requestId)
        fixture.controller.mouseEventHandler.dispatchMouseMoved(
            at: CGPoint(x: monitor.visibleFrame.maxX - 1, y: monitor.visibleFrame.maxY - 1)
        )

        fixture.controller.axEventHandler.handleIntentExpired(requestId)

        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(source), .activateSameApp(source)]
        )
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
    }

    func testScreenshotSelectionCancelsPendingSameAppMouseFocusHandoff() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_015,
            windowId: 820_137,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_138,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let requestId = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest?.requestId)
        XCTAssertEqual(fixture.recorder.operations, [.deactivate(source)])
        fixture.controller.focusPolicyEngine.screenshotSelectionActiveProvider = { true }

        fixture.controller.axEventHandler.handleIntentExpired(requestId)

        XCTAssertFalse(fixture.recorder.operations.contains(.activateSameApp(target)))
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
    }

    func testMatchingPointerSampleChecksScreenshotSelectionOnceWhenCompletingSameAppHandoff() throws {
        for selectionActive in [false, true] {
            let fixture = try makeFixture()
            let source = addWindow(
                pid: 820_070,
                windowId: 820_170,
                to: fixture.workspaceId,
                controller: fixture.controller
            )
            let target = addWindow(
                pid: source.pid,
                windowId: 820_171,
                to: fixture.workspaceId,
                controller: fixture.controller,
                mode: .floating
            )
            setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
            fixture.recorder.operations.removeAll()
            let request = try hoverFloatingTarget(target, in: fixture.workspaceId, controller: fixture.controller)
            XCTAssertEqual(fixture.recorder.operations, [.deactivate(source)])
            var selectionChecks = 0
            fixture.controller.focusPolicyEngine.screenshotSelectionActiveProvider = {
                selectionChecks += 1
                return selectionActive
            }

            fixture.controller.axEventHandler.handleIntentExpired(request.requestId)

            if selectionActive {
                XCTAssertFalse(fixture.recorder.operations.contains(.activateSameApp(target)))
                XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
                XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
            } else {
                XCTAssertEqual(selectionChecks, 1)
                XCTAssertEqual(fixture.recorder.operations, [.deactivate(source), .activateSameApp(target)])
                XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.phase, .awaitingConfirmation)
            }
        }
    }

    func testMatchingPointerSampleChecksScreenshotSelectionOnceWhenRetryingMouseFocus() throws {
        for selectionActive in [false, true] {
            let fixture = try makeFixture()
            let target = addWindow(
                pid: 820_071,
                windowId: 820_172,
                to: fixture.workspaceId,
                controller: fixture.controller,
                mode: .floating
            )
            let request = try hoverFloatingTarget(target, in: fixture.workspaceId, controller: fixture.controller)
            XCTAssertEqual(fixture.recorder.operations, [.focus(target)])
            var selectionChecks = 0
            fixture.controller.focusPolicyEngine.screenshotSelectionActiveProvider = {
                selectionChecks += 1
                return selectionActive
            }

            fixture.controller.retryManagedFocusFronting(request)

            XCTAssertEqual(selectionChecks, 1, "selectionActive=\(selectionActive)")
            XCTAssertEqual(
                fixture.recorder.operations,
                selectionActive ? [.focus(target)] : [.focus(target), .focus(target)],
                "selectionActive=\(selectionActive)"
            )
            XCTAssertEqual(
                fixture.controller.intentLedger.activeManagedRequest?.token,
                selectionActive ? nil : target,
                "selectionActive=\(selectionActive)"
            )
        }
    }

    func testRetiringPendingTargetRestoresSourceBeforeRemoval() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_015,
            windowId: 820_145,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_146,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let targetEntry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: target))

        fixture.controller.axEventHandler.retireManagedWindow(
            targetEntry,
            reason: .staleIncarnation
        )

        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(source), .activateSameApp(source)]
        )
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
        XCTAssertNil(fixture.controller.workspaceManager.entry(for: target))
    }

    func testCrossPIDTargetRekeyRestoresSourceBeforeIdentityCommit() async throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_015,
            windowId: 820_155,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_156,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let targetEntry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: target))
        let replacement = WindowToken(pid: 820_016, windowId: target.windowId)
        let replacementRef = AXWindowRef(
            element: AXUIElementCreateApplication(replacement.pid),
            windowId: replacement.windowId
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        var sourceRestoredBeforeRekey = false
        fixture.recorder.onActivateSameApp = { activatedToken in
            guard activatedToken == source else { return }
            sourceRestoredBeforeRekey = fixture.controller.workspaceManager.entry(for: target) != nil
                && fixture.controller.workspaceManager.entry(for: replacement) == nil
        }
        fixture.controller.hasStartedServices = true
        fixture.controller.axEventHandler.frontmostApplicationPIDProvider = { source.pid }
        fixture.controller.axEventHandler.managedWindowIdentityRebindTargetIsAliveProvider = { _ in true }
        fixture.controller.axEventHandler.managedWindowIdentityRebindAcknowledgementProvider = { _, _ in true }
        fixture.controller.axEventHandler.managedWindowIdentityRebindFinalizationProvider = { _, _ in true }

        guard case .pending = fixture.controller.axEventHandler.rekeyManagedWindowIdentity(
            from: target,
            to: replacement,
            windowId: UInt32(replacement.windowId),
            axRef: replacementRef
        ) else {
            return XCTFail("Expected cross-PID rekey to enter acknowledgement")
        }
        var rebindState = try XCTUnwrap(
            fixture.controller.axEventHandler.admissionRetryStateByWindowId[UInt32(replacement.windowId)]
        )
        rebindState.task?.cancel()
        rebindState.task = nil
        let executionOwner: UInt64 = 820_156
        rebindState.executionPhase = .running(executionOwner)
        fixture.controller.axEventHandler.admissionRetryStateByWindowId[UInt32(replacement.windowId)] = rebindState

        let targetReference = try XCTUnwrap(targetEntry.axRef)
        await fixture.controller.axEventHandler.completeManagedWindowIdentityRebind(
            rebind: .init(
                oldWindow: AXManagedWindowIdentity(token: target, axRef: targetReference),
                newWindow: AXManagedWindowIdentity(
                    token: replacement,
                    axRef: replacementRef
                ),
                managedReplacementMetadata: nil,
                admissionHints: nil,
                sizeConstraints: nil
            ),
            execution: .init(
                windowId: UInt32(replacement.windowId),
                generation: rebindState.generation,
                executionOwner: executionOwner
            )
        )

        XCTAssertEqual(
            fixture.recorder.operations,
            [.deactivate(source), .activateSameApp(source)]
        )
        XCTAssertTrue(sourceRestoredBeforeRekey)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
        XCTAssertNil(fixture.controller.workspaceManager.entry(for: target))
        XCTAssertEqual(fixture.controller.workspaceManager.entry(for: replacement)?.token, replacement)
    }

    func testExternalActivationAbandonsSameAppHandoffWithoutRestoringSource() throws {
        let fixture = try makeFixture()
        let source = addWindow(
            pid: 820_016,
            windowId: 820_116,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        let target = addWindow(
            pid: source.pid,
            windowId: 820_117,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        setFocused(source, in: fixture.workspaceId, controller: fixture.controller)
        fixture.recorder.operations.removeAll()
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        fixture.controller.hasStartedServices = true
        fixture.controller.factResolver.factProvider = { _ in nil }

        fixture.controller.axEventHandler.handleAppActivation(
            pid: 820_017,
            source: .workspaceDidActivateApplication,
            origin: .external
        )

        XCTAssertEqual(fixture.recorder.operations, [.deactivate(source)])
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
    }

    func testDisabledFocusFollowsMouseRejectsRequestBeforeFocusOrProbe() throws {
        let fixture = try makeFixture(focusFollowsMouseEnabled: false)
        let target = addWindow(
            pid: 820_018,
            windowId: 820_118,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        var factRequestCount = 0
        fixture.controller.hasStartedServices = true
        fixture.controller.factResolver.factProvider = { _ in
            factRequestCount += 1
            return nil
        }

        fixture.recorder.heldFocusCompletions = []
        XCTAssertNil(fixture.controller.focusWindow(target, origin: .focusFollowsMouse))

        XCTAssertTrue(fixture.recorder.operations.isEmpty)
        XCTAssertEqual(fixture.recorder.heldFocusCompletions?.count, 0)
        XCTAssertEqual(factRequestCount, 0)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
    }

    func testDisablingPendingCrossAppFocusCancelsWithoutFactRetryOrDeadlineRearm() async throws {
        let fixture = try makeFixture()
        let target = addWindow(
            pid: 820_019,
            windowId: 820_119,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        var factRequestCount = 0
        var initialProbe: CheckedContinuation<Void, Never>?
        fixture.controller.hasStartedServices = true
        fixture.controller.factResolver.factProvider = { _ in
            factRequestCount += 1
            initialProbe?.resume()
            initialProbe = nil
            return nil
        }
        fixture.recorder.heldFocusCompletions = []
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let requestId = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest?.requestId)
        let completeFocus = try XCTUnwrap(fixture.recorder.heldFocusCompletions?.first)
        await withCheckedContinuation { continuation in
            initialProbe = continuation
            completeFocus()
        }
        let initialFactRequestCount = factRequestCount
        fixture.recorder.operations.removeAll()

        fixture.controller.setFocusFollowsMouse(false)
        fixture.controller.axEventHandler.handleIntentExpired(requestId)
        completeFocus()

        XCTAssertTrue(fixture.recorder.operations.isEmpty)
        XCTAssertEqual(factRequestCount, initialFactRequestCount)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
    }

    func testPendingFocusFollowsMouseRetryReadsRaiseSettingLive() throws {
        let fixture = try makeFixture()
        let target = addWindow(
            pid: 820_020,
            windowId: 820_120,
            to: fixture.workspaceId,
            controller: fixture.controller
        )
        fixture.controller.focusWindow(target, origin: .focusFollowsMouse)
        let request = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
        fixture.recorder.operations.removeAll()

        fixture.controller.settings.focus.raiseOnMouseFocus = true
        fixture.controller.retryManagedFocusFronting(request)
        fixture.controller.settings.focus.raiseOnMouseFocus = false
        fixture.controller.retryManagedFocusFronting(request)

        XCTAssertEqual(
            fixture.recorder.operations,
            [.focus(target), .raise, .focus(target)]
        )
    }

    func testFocusOnlyPreservesHiddenLockAndForeignTransientGates() throws {
        enum Gate {
            case hidden
            case lockScreen
            case foreignTransient
        }

        for gate in [Gate.hidden, .lockScreen, .foreignTransient] {
            let fixture = try makeFixture()
            let target = addWindow(
                pid: 820_021,
                windowId: 820_121,
                to: fixture.workspaceId,
                controller: fixture.controller
            )
            switch gate {
            case .hidden:
                fixture.controller.workspaceManager.setAppHidden(true, pid: target.pid, source: .ax)
            case .lockScreen:
                fixture.controller.isLockScreenActive = true
            case .foreignTransient:
                fixture.controller.focusPolicyEngine.beginLease(
                    owner: .foreignTransientUI,
                    reason: "test",
                    suppressesFocusFollowsMouse: false,
                    duration: nil
                )
            }

            fixture.controller.focusWindow(target, origin: .focusFollowsMouse)

            XCTAssertTrue(fixture.recorder.operations.isEmpty, "gate=\(gate)")
        }
    }

    private func makeFixture(
        focusFollowsMouseEnabled: Bool = true,
        raiseOnMouseFocus: Bool = false
    ) throws -> (
        controller: WMController,
        workspaceId: WorkspaceDescriptor.ID,
        recorder: FocusRecorder
    ) {
        let recorder = FocusRecorder()
        let controller = WindowAdmissionTestSupport.controller(
            prefix: "OmniWMFocusWithoutRaiseTests",
            windowFocusOperations: WindowFocusOperations(
                activateApp: { recorder.operations.append(.activate($0)) },
                focusSpecificWindow: { pid, windowId, _ in
                    recorder.operations.append(.focus(WindowToken(pid: pid, windowId: Int(windowId))))
                },
                submitFocusSpecificWindow: { pid, windowId, _ in
                    recorder.operations.append(.submittedFocus(WindowToken(pid: pid, windowId: Int(windowId))))
                },
                afterSubmittedFocus: { work in
                    if recorder.heldFocusCompletions != nil {
                        recorder.heldFocusCompletions?.append(work)
                    } else {
                        work()
                    }
                },
                deactivateSameAppWindow: { pid, windowId in
                    recorder.operations.append(.deactivate(WindowToken(pid: pid, windowId: Int(windowId))))
                    return recorder.deactivateSucceeds
                },
                activateAndFocusSameAppWindow: { pid, windowId, _ in
                    let token = WindowToken(pid: pid, windowId: Int(windowId))
                    recorder.operations.append(.activateSameApp(token))
                    recorder.onActivateSameApp?(token)
                    return recorder.activateSameAppSucceeds
                },
                raiseWindow: { _ in recorder.operations.append(.raise) },
                orderWindow: { recorder.operations.append(.order($0)) },
                hasOverlappingWindowsAbove: { windowId, candidates, _ in
                    recorder.coverageQueries.append((windowId, candidates))
                    return recorder.coverage
                },
                enqueueRetryRaise: { _, _, job, _, completion in
                    guard recorder.workerAvailable else { return false }
                    recorder.queuedRaises.append((job, completion))
                    return true
                }
            )
        )
        let workspaceId = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.settings.focus.raiseOnMouseFocus = raiseOnMouseFocus
        controller.setFocusFollowsMouse(focusFollowsMouseEnabled)
        return (controller, workspaceId, recorder)
    }

    private func addWindow(
        pid: pid_t,
        windowId: Int,
        to workspaceId: WorkspaceDescriptor.ID,
        controller: WMController,
        mode: TrackedWindowMode = .tiling
    ) -> WindowToken {
        controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid,
            windowId: windowId,
            to: workspaceId,
            mode: mode
        )
    }

    private func hoverFloatingTarget(
        _ target: WindowToken,
        in workspaceId: WorkspaceDescriptor.ID,
        controller: WMController
    ) throws -> ManagedFocusRequest {
        try moveOverFloatingTarget(target, in: workspaceId, controller: controller)
        return try XCTUnwrap(controller.intentLedger.activeManagedRequest)
    }

    private func moveOverFloatingTarget(
        _ target: WindowToken,
        in workspaceId: WorkspaceDescriptor.ID,
        controller: WMController
    ) throws {
        let monitor = try XCTUnwrap(controller.workspaceManager.monitor(for: workspaceId))
        let targetFrame = CGRect(
            x: monitor.visibleFrame.minX + 40,
            y: monitor.visibleFrame.minY + 40,
            width: 240,
            height: 160
        )
        controller.workspaceManager.updateFloatingGeometry(frame: targetFrame, for: target)
        controller.focusPolicyEngine.screenshotSelectionActiveProvider = { false }
        controller.mouseEventHandler.dispatchMouseMoved(
            at: targetFrame.center,
            windowIdUnderPointer: target.windowId
        )
    }

    private func setFocused(
        _ token: WindowToken,
        in workspaceId: WorkspaceDescriptor.ID,
        controller: WMController,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            controller.workspaceManager.confirmManagedFocus(
                token,
                in: workspaceId,
                activateWorkspaceOnMonitor: false
            ),
            file: file,
            line: line
        )
    }
}
