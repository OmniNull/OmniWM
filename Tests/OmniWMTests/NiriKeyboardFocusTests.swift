// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class NiriKeyboardFocusTests: XCTestCase {
    private enum FocusOperation: Equatable {
        case activate(pid_t)
        case focus(WindowToken)
        case submittedFocus(WindowToken)
        case deactivate(WindowToken)
        case activateSameApp(WindowToken)
        case raise
    }

    private final class FocusRecorder {
        var operations: [FocusOperation] = []
        var queuedRaises: [(job: RunLoopJob, completion: @MainActor @Sendable () -> Void)] = []
        var allowsLayoutHiddenRaises: [Bool] = []
        var coveredByFloat: ((UInt32, Set<UInt32>) -> Bool?)?
        var onFocus: (() -> Void)?
        var heldFocusCompletions: [@MainActor () -> Void]?
    }

    @MainActor private struct Fixture {
        let controller: WMController
        let workspaceId: WorkspaceDescriptor.ID
        let engine: NiriLayoutEngine
        let windows: [NiriWindow]
        let gap: CGFloat
        let recorder: FocusRecorder

        var state: ViewportState {
            controller.workspaceManager.niriViewportState(for: workspaceId)
        }
    }

    func testPrimaryNavigationFocusesImmediatelyAndDefersRetryRaise() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            try withFixture(orientation: orientation) { fixture in
                let direction: Direction = orientation == .horizontal ? .left : .down

                XCTAssertTrue(fixture.controller.niriLayoutHandler.focusNeighbor(direction: direction))

                let target = fixture.windows[2].token
                let expected: [FocusOperation] = [.submittedFocus(target)]
                XCTAssertEqual(fixture.recorder.operations, expected)
                XCTAssertEqual(fixture.state.selectedNodeId, fixture.windows[2].id)
                XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.token, target)
                XCTAssertNotNil(fixture.controller.layoutRefreshController.layoutState.pendingRefresh)
                let request = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
                XCTAssertEqual(
                    fixture.controller.intentLedger.defersRetryRaise(for: request),
                    true
                )
            }
        }
    }

    func testKeyboardTraceLinksIntakeSequenceToSelectedAndPendingWindow() throws {
        try withFixture { fixture in
            let controller = fixture.controller
            let source = controller.workspaceManager.selectedManagedToken
            let target = fixture.windows[2].token
            InputTrace.shared.beginCapture()
            defer { InputTrace.shared.endCapture() }

            controller.eventInterpreter.handleIntakeEvent(StampedIntakeEvent(
                seq: 77,
                event: .hotkeyInvocation(HotkeyInvocation(
                    command: .focus(.left),
                    trigger: PhysicalHotkeyTrigger(keyCode: 123, modifiers: 0, isRepeat: true)
                ))
            ))

            let dump = InputTrace.shared.dump()
            XCTAssertTrue(dump.contains("t_ns="), dump)
            XCTAssertTrue(dump.contains("hotkey.dispatch.begin seq=77 source=\(TraceFormat.token(source))"), dump)
            XCTAssertTrue(dump.contains("repeat=true"), dump)
            XCTAssertTrue(dump.contains("hotkey.dispatch.end seq=77 selected=\(TraceFormat.token(source))"), dump)
            XCTAssertTrue(dump.contains("pending=\(TraceFormat.token(target))"), dump)
            XCTAssertEqual(controller.workspaceManager.selectedManagedToken, source)
            XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, target)
        }
    }

    func testPrimaryNavigationCommitsOneEngineMutationBeforeSemanticSelectionAndFocus() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            try withFixture(orientation: orientation) { fixture in
                let manager = fixture.controller.workspaceManager
                let initialTraceCount = manager.reconcileTraceDump().split(separator: "\n").count
                let target = fixture.windows[2]
                var observedFocus = false
                fixture.recorder.onFocus = {
                    observedFocus = true
                    let records = manager.reconcileTraceDump().split(separator: "\n").dropFirst(initialTraceCount)
                    XCTAssertEqual(records.count, 5)
                    let events = records.compactMap { line in
                        line.split(separator: " ").first(where: { $0.hasPrefix("event=") }).map(String.init)
                    }
                    XCTAssertEqual(events, [
                        "event=user_command",
                        "event=selection_changed",
                        "event=focus_remembered",
                        "event=viewport_committed",
                        "event=managed_focus_requested"
                    ])
                    XCTAssertEqual(manager.niriViewportState(for: fixture.workspaceId).selectedNodeId, target.id)
                    XCTAssertEqual(manager.lastFocusedToken(in: fixture.workspaceId), target.token)
                    XCTAssertNotNil(target.lastFocusedTime)
                }
                defer { fixture.recorder.onFocus = nil }

                let direction: Direction = orientation == .horizontal ? .left : .down
                XCTAssertTrue(fixture.controller.niriLayoutHandler.focusNeighbor(direction: direction))
                XCTAssertTrue(observedFocus)
            }
        }
    }

    func testNavigationWithoutTargetDoesNotCommitSelectionOrFocus() throws {
        try withFixture(selection: 0) { fixture in
            let manager = fixture.controller.workspaceManager
            let initialSeq = manager.worldSeq
            let initialState = fixture.state
            let initialFocusTime = fixture.windows[0].lastFocusedTime

            XCTAssertFalse(fixture.controller.niriLayoutHandler.focusNeighbor(direction: .left))

            XCTAssertEqual(manager.worldSeq, initialSeq + 1)
            XCTAssertEqual(fixture.state.selectedNodeId, initialState.selectedNodeId)
            XCTAssertEqual(fixture.state.viewOffset, initialState.viewOffset)
            XCTAssertEqual(fixture.windows[0].lastFocusedTime, initialFocusTime)
            XCTAssertTrue(fixture.recorder.operations.isEmpty)
            XCTAssertTrue(fixture.recorder.queuedRaises.isEmpty)
            XCTAssertNil(fixture.controller.layoutRefreshController.layoutState.pendingRefresh)
        }
    }

    func testSameAppPrimaryNavigationQueuesWorkerRaiseImmediately() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            try withFixture(orientation: orientation, sharedPid: true) { fixture in
                let controller = fixture.controller
                let source = fixture.windows[3].token
                let target = fixture.windows[2].token
                XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
                    source, in: fixture.workspaceId, activateWorkspaceOnMonitor: false
                ))
                XCTAssertEqual(fixture.state.selectedNodeId, fixture.windows[3].id)
                fixture.recorder.operations.removeAll()
                let direction: Direction = orientation == .horizontal ? .left : .down

                XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: direction))

                XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
                XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
                let queued = try XCTUnwrap(fixture.recorder.queuedRaises.first)
                XCTAssertFalse(queued.job.isCancelled)
                let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
                XCTAssertEqual(request.token, target)
                XCTAssertEqual(request.phase, .awaitingConfirmation)
                XCTAssertTrue(controller.intentLedger.defersRetryRaise(for: request))
                XCTAssertEqual(controller.workspaceManager.nativeManagedFocusToken, source)

                controller.axEventHandler.handleIntentExpired(request.requestId)

                XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
                XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
            }
        }
    }

    func testSameAppWorkerRaiseIsQueuedBeforeMainFocusCompletion() throws {
        try withFixture(sharedPid: true) { fixture in
            let controller = fixture.controller
            let source = fixture.windows[3].token
            let target = fixture.windows[2].token
            XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
                source, in: fixture.workspaceId, activateWorkspaceOnMonitor: false
            ))
            fixture.recorder.operations.removeAll()
            fixture.recorder.heldFocusCompletions = []

            XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: .left))

            XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
            XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
            XCTAssertFalse(try XCTUnwrap(fixture.recorder.queuedRaises.first).job.isCancelled)
            let held = try XCTUnwrap(fixture.recorder.heldFocusCompletions)
            XCTAssertEqual(held.count, 1)
            fixture.recorder.heldFocusCompletions = nil
            held.forEach { $0() }

            XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
            XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, target)
        }
    }

    func testPrimaryNavigationKeepsAnOverlappingFloatInFrontAcrossAppBoundaries() throws {
        for sharedPid in [false, true] {
            try withFixture(sharedPid: sharedPid) { fixture in
                let controller = fixture.controller
                controller.setFocusFollowsMouse(false)
                let source = fixture.windows[3].token
                let target = fixture.windows[2].token
                let floating = WindowToken(pid: 980_950, windowId: 981_050)
                _ = controller.workspaceManager.addWindow(
                    WindowAdmissionTestSupport.axRef(for: floating), pid: floating.pid, windowId: floating.windowId,
                    to: fixture.workspaceId, mode: .floating
                )
                var coverageQueries = 0
                fixture.recorder.coveredByFloat = { window, candidates in
                    XCTAssertEqual(window, UInt32(target.windowId))
                    XCTAssertTrue(candidates.contains(UInt32(floating.windowId)))
                    coverageQueries += 1
                    return true
                }
                XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
                    source, in: fixture.workspaceId, activateWorkspaceOnMonitor: false
                ))
                fixture.recorder.operations.removeAll()

                XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: .left))
                let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
                XCTAssertEqual(request.token, target)
                XCTAssertEqual(
                    fixture.recorder.operations,
                    sharedPid ? [.deactivate(source)] : [.submittedFocus(target)]
                )
                XCTAssertTrue(fixture.recorder.queuedRaises.isEmpty)
                XCTAssertEqual(coverageQueries, 1)

                controller.axEventHandler.handleIntentExpired(request.requestId)
                XCTAssertEqual(
                    fixture.recorder.operations,
                    sharedPid
                        ? [.deactivate(source), .activateSameApp(target)]
                        : [.submittedFocus(target), .focus(target)]
                )
                XCTAssertTrue(fixture.recorder.queuedRaises.isEmpty)
                XCTAssertEqual(coverageQueries, 2)
            }
        }
    }

    func testPrimaryNavigationWithoutTheDirectionalCommandKeepsCoveredCrossAppFocusOnTheMainThread() throws {
        try withFixture { fixture in
            let controller = fixture.controller
            controller.setFocusFollowsMouse(false)
            let source = fixture.windows[3].token
            let target = fixture.windows[2].token
            addCoveringFloat(to: fixture)
            XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
                source, in: fixture.workspaceId, activateWorkspaceOnMonitor: false
            ))
            var state = fixture.state
            state.selectedNodeId = fixture.windows[2].id
            controller.workspaceManager.updateNiriViewportState(state, for: fixture.workspaceId)
            fixture.recorder.operations.removeAll()

            controller.niriLayoutHandler.focusSelectedWindowAndRequestRelayout(
                in: fixture.workspaceId, raisesWindow: false, defersRetryRaise: true
            )

            let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
            XCTAssertEqual(request.token, target)
            XCTAssertEqual(request.origin, .primaryNavigation)
            XCTAssertEqual(fixture.recorder.operations, [.focus(target)])
        }
    }

    func testDirectionalNavigationWithoutAKnownSourceKeepsCoveredFocusOnTheMainThread() throws {
        try withFixture { fixture in
            let controller = fixture.controller
            controller.setFocusFollowsMouse(false)
            let target = fixture.windows[2].token
            addCoveringFloat(to: fixture)
            XCTAssertNil(controller.workspaceManager.renderableFocusToken)
            fixture.recorder.operations.removeAll()

            XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: .left))

            let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
            XCTAssertEqual(request.token, target)
            XCTAssertEqual(request.origin, .primaryNavigation)
            XCTAssertEqual(fixture.recorder.operations, [.focus(target)])
        }
    }

    private func addCoveringFloat(to fixture: Fixture) {
        let floating = WindowToken(pid: 980_950, windowId: 981_050)
        _ = fixture.controller.workspaceManager.addWindow(
            WindowAdmissionTestSupport.axRef(for: floating), pid: floating.pid, windowId: floating.windowId,
            to: fixture.workspaceId, mode: .floating
        )
        fixture.recorder.coveredByFloat = { _, candidates in candidates.contains(UInt32(floating.windowId)) }
    }

    func testPrimaryNavigationRetryUsesOneCoverageSampleForFocusAndWorkerRaise() throws {
        try withFixture { fixture in
            let controller = fixture.controller
            let source = fixture.windows[3].token
            let target = fixture.windows[2].token
            let floating = WindowToken(pid: 980_950, windowId: 981_050)
            _ = controller.workspaceManager.addWindow(
                WindowAdmissionTestSupport.axRef(for: floating), pid: floating.pid, windowId: floating.windowId,
                to: fixture.workspaceId, mode: .floating
            )
            var coverageQueries = 0
            fixture.recorder.coveredByFloat = { _, _ in
                coverageQueries += 1
                return coverageQueries > 2
            }
            XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
                source, in: fixture.workspaceId, activateWorkspaceOnMonitor: false
            ))
            fixture.recorder.operations.removeAll()

            XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: .left))
            let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
            XCTAssertEqual(coverageQueries, 1)

            controller.axEventHandler.handleIntentExpired(request.requestId)
            XCTAssertEqual(coverageQueries, 2)
            XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target), .submittedFocus(target)])
            XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
        }
    }

    func testOnlyVerticalParkedFocusAllowsLayoutHiddenWorkerRaise() throws {
        let hiddenReasons: [HiddenReason?] = [
            nil, .layoutTransient(AxisHideEdge.maximum.encodedHideSide),
            .layoutTransient(AxisHideEdge.minimum.encodedHideSide), .workspaceInactive, .scratchpad
        ]
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for reason in hiddenReasons {
                try withFixture(selection: 1, orientation: orientation, sharedPid: true) { fixture in
                    let controller = fixture.controller
                    let source = fixture.windows[1].token
                    let target = fixture.windows[2].token
                    XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
                        source, in: fixture.workspaceId, activateWorkspaceOnMonitor: false
                    ))
                    controller.workspaceManager.setHiddenState(reason.map {
                        HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: $0)
                    }, for: target)
                    fixture.recorder.operations.removeAll()
                    let direction: Direction = orientation == .horizontal ? .right : .up

                    XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: direction))

                    XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
                    let isLayoutHidden = reason == .layoutTransient(AxisHideEdge.maximum.encodedHideSide)
                        || reason == .layoutTransient(AxisHideEdge.minimum.encodedHideSide)
                    XCTAssertEqual(fixture.recorder.allowsLayoutHiddenRaises, [
                        orientation == .vertical && isLayoutHidden
                    ])
                    XCTAssertFalse(try XCTUnwrap(fixture.recorder.queuedRaises.first).job.isCancelled)
                }
            }
        }
    }

    func testSupersededSameAppWorkerRaiseIsCancelled() throws {
        try withFixture(sharedPid: true) { fixture in
            let controller = fixture.controller
            let source = fixture.windows[3].token
            let latest = fixture.windows[1].token
            XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
                source, in: fixture.workspaceId, activateWorkspaceOnMonitor: false
            ))
            fixture.recorder.operations.removeAll()
            fixture.recorder.heldFocusCompletions = []

            XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: .left))
            XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: .left))

            XCTAssertEqual(
                fixture.recorder.operations,
                [.submittedFocus(fixture.windows[2].token), .submittedFocus(latest)]
            )
            XCTAssertEqual(fixture.recorder.queuedRaises.map(\.job.isCancelled), [true, false])
            let held = try XCTUnwrap(fixture.recorder.heldFocusCompletions)
            XCTAssertEqual(held.count, 2)
            fixture.recorder.heldFocusCompletions = nil
            held.forEach { $0() }

            XCTAssertEqual(fixture.recorder.queuedRaises.map(\.job.isCancelled), [true, false])
            XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, latest)
        }
    }

    func testCrossAppPrimaryNavigationDefersWorkerRaiseUntilDeadline() throws {
        try withFixture { fixture in
            let controller = fixture.controller
            XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
                fixture.windows[3].token, in: fixture.workspaceId, activateWorkspaceOnMonitor: false
            ))
            fixture.recorder.operations.removeAll()
            let target = fixture.windows[2].token

            XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: .left))

            XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
            XCTAssertTrue(fixture.recorder.queuedRaises.isEmpty)
            let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)

            controller.axEventHandler.handleIntentExpired(request.requestId)

            XCTAssertEqual(
                fixture.recorder.operations,
                [.submittedFocus(target), .submittedFocus(target)]
            )
            XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
        }
    }

    func testPrimaryNavigationAcrossFullscreenQueuesOneWorkerRaise() throws {
        for sharedPid in [false, true] {
            for fullscreenIndex in [2, 3] {
                try withFixture(sharedPid: sharedPid) { fixture in
                    try prepareFullscreenOverlap(fixture, fullscreenIndex: fullscreenIndex)
                    let controller = fixture.controller
                    let target = fixture.windows[2].token

                    XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: .left))

                    XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
                    XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
                    let queued = try XCTUnwrap(fixture.recorder.queuedRaises.first)
                    XCTAssertFalse(queued.job.isCancelled)
                    let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
                    XCTAssertEqual(request.token, target)
                    XCTAssertTrue(controller.intentLedger.defersRetryRaise(for: request))

                    controller.axEventHandler.handleIntentExpired(request.requestId)

                    XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
                    XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
                    XCTAssertNotNil(controller.intentLedger.confirmManagedRequest(
                        token: target, source: .focusedWindowChanged
                    ))
                    XCTAssertFalse(queued.job.isCancelled)

                    queued.completion()

                    XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
                    XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
                    XCTAssertNil(controller.intentLedger.activeManagedRequest)
                }
            }
        }
    }

    func testPrimaryNavigationBetweenNormalWindowsUnderFullscreenQueuesWorkerRaise() throws {
        try withFixture { fixture in
            try prepareFullscreenOverlap(fixture, fullscreenIndex: 1)
            let target = fixture.windows[2].token

            XCTAssertTrue(fixture.controller.niriLayoutHandler.focusNeighbor(direction: .left))

            XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
            XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
            XCTAssertFalse(try XCTUnwrap(fixture.recorder.queuedRaises.first).job.isCancelled)
        }
    }

    func testPrimaryNavigationIgnoresHiddenFullscreenOverlap() throws {
        for reason in [HiddenReason.workspaceInactive, .layoutTransient(.left), .scratchpad] {
            try withFixture { fixture in
                try prepareFullscreenOverlap(fixture, fullscreenIndex: 0)
                fixture.controller.workspaceManager.setHiddenState(
                    HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: reason),
                    for: fixture.windows[0].token
                )

                XCTAssertTrue(fixture.controller.niriLayoutHandler.focusNeighbor(direction: .left))

                XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(fixture.windows[2].token)])
                XCTAssertTrue(fixture.recorder.queuedRaises.isEmpty)
            }
        }
    }

    func testFocusingAnOffscreenNeighborOfVisibleFullscreenQueuesItsRaise() throws {
        for isParked in [false, true] {
            try withFixture { fixture in
                try prepareFullscreenOverlap(fixture, fullscreenIndex: 3)
                let target = fixture.windows[2]
                let shown = try XCTUnwrap(target.renderedFrame)
                let monitor = try XCTUnwrap(fixture.controller.workspaceManager.monitor(for: fixture.workspaceId))
                target.renderedFrame = shown.offsetBy(dx: monitor.frame.minX - shown.maxX, dy: 0)
                if isParked {
                    fixture.controller.workspaceManager.setHiddenState(
                        HiddenState(
                            proportionalPosition: .zero,
                            referenceMonitorId: nil,
                            reason: .layoutTransient(.left)
                        ),
                        for: target.token
                    )
                }

                XCTAssertTrue(fixture.controller.niriLayoutHandler.focusNeighbor(direction: .left))

                XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target.token)])
                XCTAssertEqual(fixture.recorder.allowsLayoutHiddenRaises, [isParked])
            }
        }
    }

    func testPrimaryNavigationIgnoresOffscreenFullscreen() throws {
        try withFixture { fixture in
            try prepareFullscreenOverlap(fixture, fullscreenIndex: 0)
            fixture.windows[0].renderedFrame = CGRect(x: -3_000, y: 0, width: 2_560, height: 1_440)

            XCTAssertTrue(fixture.controller.niriLayoutHandler.focusNeighbor(direction: .left))

            XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(fixture.windows[2].token)])
            XCTAssertTrue(fixture.recorder.queuedRaises.isEmpty)
        }
    }

    func testPrimaryNavigationIgnoresNativeFullscreenOverlap() throws {
        try withFixture { fixture in
            try prepareFullscreenOverlap(fixture, fullscreenIndex: 0)
            fixture.controller.workspaceManager.setLayoutReason(.nativeFullscreen, for: fixture.windows[0].token)

            XCTAssertTrue(fixture.controller.niriLayoutHandler.focusNeighbor(direction: .left))

            XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(fixture.windows[2].token)])
            XCTAssertTrue(fixture.recorder.queuedRaises.isEmpty)
        }
    }

    func testFinishedWorkerRaiseOrdersTheBorderAgain() throws {
        try withFixture { fixture in
            let controller = fixture.controller
            XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
                fixture.windows[3].token, in: fixture.workspaceId, activateWorkspaceOnMonitor: false
            ))
            XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: .left))
            let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
            controller.axEventHandler.handleIntentExpired(request.requestId)
            let queued = try XCTUnwrap(fixture.recorder.queuedRaises.first)
            controller.surfaceReconciler.reconcileNow()
            XCTAssertFalse(controller.surfaceReconciler.forceOrderingOnNextReconcile)

            queued.completion()

            XCTAssertTrue(controller.surfaceReconciler.forceOrderingOnNextReconcile)
        }
    }

    func testCrossAppRetryRaiseIsQueuedBeforeMainFocusCompletion() throws {
        try withFixture { fixture in
            let controller = fixture.controller
            XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
                fixture.windows[3].token, in: fixture.workspaceId, activateWorkspaceOnMonitor: false
            ))
            fixture.recorder.operations.removeAll()
            let target = fixture.windows[2].token
            XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: .left))
            let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
            fixture.recorder.heldFocusCompletions = []

            controller.axEventHandler.handleIntentExpired(request.requestId)

            XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target), .submittedFocus(target)])
            XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
            XCTAssertEqual(fixture.recorder.heldFocusCompletions?.count, 0)
        }
    }

    func testFocusProbeIsHeldUntilSubmittedFocusCompletes() throws {
        try withFixture { fixture in
            let controller = fixture.controller
            XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
                fixture.windows[3].token, in: fixture.workspaceId, activateWorkspaceOnMonitor: false
            ))
            let target = fixture.windows[2].token
            let probed = expectation(description: "Post-fronting probe reads the target app")
            controller.hasStartedServices = true
            controller.factResolver.factProvider = { pid in
                if pid == target.pid {
                    probed.fulfill()
                }
                return nil
            }
            fixture.recorder.heldFocusCompletions = []

            XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: .left))

            let held = try XCTUnwrap(fixture.recorder.heldFocusCompletions)
            XCTAssertEqual(held.count, 1)
            fixture.recorder.heldFocusCompletions = nil
            held.forEach { $0() }
            wait(for: [probed], timeout: failureBound)
        }
    }

    func testSecondaryNavigationRetainsFullFronting() throws {
        try withFixture { fixture in
            let controller = fixture.controller
            let monitor = try XCTUnwrap(controller.workspaceManager.monitor(for: fixture.workspaceId))
            let column = try XCTUnwrap(fixture.engine.column(of: fixture.windows[2]))
            var state = fixture.state
            XCTAssertTrue(controller.workspaceManager.withEngineMutationScope {
                fixture.engine.consumeWindow(
                    fixture.windows[3],
                    into: column,
                    enteringFrom: .right,
                    context: .init(
                        workspaceId: fixture.workspaceId,
                        motion: .disabled,
                        workingFrame: controller.insetWorkingFrame(for: monitor),
                        gaps: fixture.gap,
                        orientation: .horizontal
                    ),
                    state: &state
                )
            })
            state.activeColumnIndex = 2
            state.selectedNodeId = fixture.windows[2].id
            controller.workspaceManager.updateNiriViewportState(state, for: fixture.workspaceId)
            fixture.recorder.operations.removeAll()

            XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: .down))

            let target = fixture.windows[3].token
            XCTAssertEqual(fixture.state.selectedNodeId, fixture.windows[3].id)
            XCTAssertEqual(fixture.recorder.operations, [.focus(target), .raise])
        }
    }

    func testOrdinaryFocusRetainsFullFronting() throws {
        try withFixture { fixture in
            let target = fixture.windows[2].token

            fixture.controller.focusWindow(target)

            XCTAssertEqual(fixture.recorder.operations, [.focus(target), .raise])
            XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.token, target)
        }
    }

    private func withFixture(
        selection: Int = 3,
        orientation: Monitor.Orientation = .horizontal,
        sharedPid: Bool = false,
        _ body: (Fixture) throws -> Void
    ) throws {
        let recorder = FocusRecorder()
        let controller = WindowAdmissionTestSupport.controller(
            prefix: "OmniWMNiriKeyboardFocusTests",
            windowFocusOperations: WindowFocusOperations(
                activateApp: { recorder.operations.append(.activate($0)) },
                focusSpecificWindow: { pid, windowId, _ in
                    recorder.onFocus?()
                    recorder.operations.append(.focus(WindowToken(pid: pid, windowId: Int(windowId))))
                },
                submitFocusSpecificWindow: { pid, windowId, _ in
                    recorder.onFocus?()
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
                    return true
                },
                activateAndFocusSameAppWindow: { pid, windowId, _ in
                    recorder.operations.append(.activateSameApp(WindowToken(pid: pid, windowId: Int(windowId))))
                    return true
                },
                raiseWindow: { _ in recorder.operations.append(.raise) },
                hasOverlappingWindowsAbove: { recorder.coveredByFloat?($0, $1) },
                enqueueRetryRaise: { _, _, job, allowsLayoutHiddenWindow, completion in
                    recorder.allowsLayoutHiddenRaises.append(allowsLayoutHiddenWindow)
                    recorder.queuedRaises.append((job, completion))
                    return true
                }
            )
        )
        controller.settings.niri.visibleContainerCount = 3
        controller.settings.niri.infiniteLoop = false
        controller.settings.niri.centerFocusedColumn = .never
        controller.motionPolicy.animationsEnabled = true
        controller.layoutRefreshController.displayLinkActivationForTests = { _ in true }
        let monitor = Monitor(
            id: .init(displayId: 980_811),
            displayId: 980_811,
            frame: CGRect(x: 0, y: 0, width: 2_560, height: 1_440),
            visibleFrame: CGRect(x: 0, y: 0, width: 2_560, height: 1_440),
            hasNotch: false,
            name: "Keyboard Focus"
        )
        controller.settings.monitors.updateOrientationSettings(
            MonitorOrientationSettings(
                monitorName: monitor.name,
                monitorDisplayId: monitor.displayId,
                orientation: orientation
            ),
            for: monitor
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        controller.workspaceManager.assignWorkspaceToMonitor(workspaceId, monitorId: monitor.id)
        _ = controller.workspaceManager.setActiveWorkspace(workspaceId, on: monitor.id)
        _ = controller.workspaceManager.focusWorkspace(id: workspaceId)
        controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(controller.niriEngine)
        var windows: [NiriWindow] = []
        for index in 0 ..< 4 {
            let token = WindowToken(
                pid: sharedPid ? 980_900 : 980_900 + pid_t(index),
                windowId: 981_000 + index
            )
            _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
            windows.append(engine.addWindow(token: token, to: workspaceId, afterSelection: windows.last?.id))
        }
        for (column, width) in zip(engine.columns(in: workspaceId), [834, 1_010, 938, 834]) {
            column.width = .fixed(CGFloat(width))
            column.cachedWidth = CGFloat(width)
        }
        let gap = controller.innerGap(for: monitor)
        let position = engine.columns(in: workspaceId).prefix(selection).reduce(CGFloat.zero) {
            $0 + $1.cachedWidth + gap
        }
        let state = ViewportState(
            activeColumnIndex: selection,
            viewOffset: 1_800 - position,
            selectedNodeId: windows[selection].id
        )
        controller.workspaceManager.updateNiriViewportState(state, for: workspaceId)
        var pending = state
        pending.springOffset(to: state.viewOffset)
        let startingOffset = 900 - position
        var previous = state
        previous.viewOffset = startingOffset
        controller.workspaceManager.animationDriver.reconcileViewportCommit(
            workspaceId: workspaceId,
            previous: previous,
            next: state,
            transition: pending.offsetTransition
        )

        controller.layoutRefreshController.layoutState.activeRefreshTask?.cancel()
        let blocker = Task { @MainActor in }
        controller.layoutRefreshController.layoutState.activeRefreshTask = blocker
        controller.layoutRefreshController.layoutState.activeRefresh = .init(
            kind: .immediateRelayout,
            reason: .layoutCommand,
            affectedWorkspaceIds: [workspaceId]
        )
        controller.layoutRefreshController.layoutState.pendingRefresh = nil
        defer {
            blocker.cancel()
            controller.layoutRefreshController.layoutState.activeRefreshTask = nil
            controller.layoutRefreshController.layoutState.activeRefresh = nil
            controller.layoutRefreshController.layoutState.pendingRefresh = nil
        }
        try body(Fixture(
            controller: controller,
            workspaceId: workspaceId,
            engine: engine,
            windows: windows,
            gap: gap,
            recorder: recorder
        ))
    }

    private func prepareFullscreenOverlap(_ fixture: Fixture, fullscreenIndex: Int) throws {
        let manager = fixture.controller.workspaceManager
        let monitor = try XCTUnwrap(manager.monitor(for: fixture.workspaceId))
        fixture.windows[2].renderedFrame = CGRect(x: 1_000, y: 16, width: 938, height: 1_408)
        fixture.windows[3].renderedFrame = CGRect(x: 1_954, y: 16, width: 834, height: 1_408)
        fixture.windows[fullscreenIndex].sizingMode = .fullscreen
        fixture.windows[fullscreenIndex].renderedFrame = monitor.frame
        XCTAssertTrue(manager.confirmManagedFocus(
            fixture.windows[3].token, in: fixture.workspaceId, activateWorkspaceOnMonitor: false
        ))
        fixture.recorder.operations.removeAll()
    }
}
