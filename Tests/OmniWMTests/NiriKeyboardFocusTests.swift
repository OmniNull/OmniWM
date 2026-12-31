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

    private enum ScrollCoverage {
        case landing
        case live
        case disjoint
        case below
        case moves
    }

    private final class FocusRecorder {
        var operations: [FocusOperation] = []
        var queuedRaises: [(job: RunLoopJob, completion: @MainActor @Sendable () -> Void)] = []
        var allowsLayoutHiddenRaises: [Bool] = []
        var coveredByFloat: ((UInt32, Set<UInt32>, CGRect?) -> Bool?)?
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

    func testFocusColumnCommandSubmitsFocusWithoutBlockingTheScroll() throws {
        try withFixture { fixture in
            let controller = fixture.controller
            XCTAssertNotEqual(fixture.state.selectedNodeId, fixture.windows[0].id)

            let result = controller.commandHandler.performCommand(.focusNavigation(.columnFirst), source: .ipc)
            XCTAssertEqual(result, .executed)

            let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
            XCTAssertEqual(request.token, fixture.windows[0].token)
            XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(request.token)])
            XCTAssertTrue(controller.intentLedger.defersRetryRaise(for: request))
            XCTAssertNotNil(controller.layoutRefreshController.layoutState.pendingRefresh)
        }
    }

    func testTraverseShortcutsSubmitFocusWhenChangingColumns() throws {
        for (action, targetIndex) in [(FocusNavigationAction.downOrLeft, 0), (.upOrRight, 2)] {
            try withFixture(selection: 1) { fixture in
                let controller = fixture.controller
                let hotkey = HotkeyInvocation(command: .focusNavigation(action), trigger: nil)
                let target = fixture.windows[targetIndex].token

                XCTAssertEqual(controller.commandHandler.handleHotkeyInvocation(hotkey), .executed)

                let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
                XCTAssertEqual(request.token, target)
                XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target)])
                XCTAssertTrue(controller.intentLedger.defersRetryRaise(for: request))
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
                fixture.recorder.coveredByFloat = { window, candidates, _ in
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

    func testPrimaryNavigationKeepsAFloatAboveATileScrollingIntoIt() throws {
        try checkScrollCoverage(.landing, sharedPid: true)
        try checkScrollCoverage(.landing, sharedPid: false)
    }

    func testPrimaryNavigationStillChecksTheLiveFrame() throws {
        try checkScrollCoverage(.live)
    }

    func testPrimaryNavigationRaisesWhenTheFloatIsDisjointOrBelowTheTile() throws {
        try checkScrollCoverage(.disjoint)
        try checkScrollCoverage(.below)
    }

    func testSameAppHandoffResamplesTheFloatAfterItMoves() throws {
        try checkScrollCoverage(.moves)
    }

    func testScrollingKeepsARevealedScratchpadAboveTheIncomingColumn() throws {
        try checkScrollCoverage(.landing, navigation: .wheel)
        try checkScrollCoverage(.landing, sharedPid: false, navigation: .wheel)
        try checkScrollCoverage(.landing, navigation: .edge)
    }

    private enum Navigation {
        case keyboard, wheel, edge
    }

    private func checkScrollCoverage(
        _ coverage: ScrollCoverage, sharedPid: Bool = true, navigation: Navigation = .keyboard
    ) throws {
        try withFixture(selection: 1, sharedPid: sharedPid, halfWidthColumns: true) { fixture in
            let controller = fixture.controller
            controller.setFocusFollowsMouse(false)
            let manager = controller.workspaceManager
            let monitor = try XCTUnwrap(manager.monitor(for: fixture.workspaceId))
            let source = fixture.windows[1].token
            let target = fixture.windows[2]
            let geometry = controller.niriInteractionGeometry(for: monitor)
            let area = WorkingAreaContext(
                workingFrame: geometry.workingFrame, viewFrame: monitor.frame, scale: geometry.scale
            )
            @MainActor

            func draw(_ state: ViewportState)
                -> (frames: [WindowToken: CGRect], hiddenHandles: [WindowToken: HideSide])
            {
                fixture.engine.calculateCombinedLayoutUsingPools(
                    in: fixture.workspaceId,
                    monitor: monitor,
                    gaps: LayoutGaps(horizontal: geometry.innerGap, vertical: geometry.innerGap),
                    state: state,
                    workingArea: area,
                    isSettled: true
                )
            }

            var settledState = fixture.state
            manager.withEngineMutationScope {
                fixture.engine.ensureSelectionVisible(
                    node: target,
                    context: .init(
                        workspaceId: fixture.workspaceId, motion: .disabled,
                        workingFrame: geometry.workingFrame, gaps: geometry.innerGap, orientation: .horizontal
                    ),
                    state: &settledState
                )
            }
            settledState.selectedNodeId = target.id
            let landing = try XCTUnwrap(draw(settledState).frames[target.token])
            let initialDraw = draw(fixture.state)
            let live = try XCTUnwrap(initialDraw.frames[target.token])
            let parkedSide = try XCTUnwrap(initialDraw.hiddenHandles[target.token])
            let firstTile = try XCTUnwrap(initialDraw.frames[fixture.windows[0].token])
            XCTAssertTrue(geometry.workingFrame.contains(landing.center))
            XCTAssertFalse(live.intersects(landing))
            manager.setHiddenState(
                HiddenState(
                    proportionalPosition: .zero,
                    referenceMonitorId: monitor.id,
                    reason: .layoutTransient(parkedSide)
                ),
                for: target.token
            )

            let floating = WindowToken(pid: 980_950, windowId: 981_050)
            _ = manager.addWindow(
                WindowAdmissionTestSupport.axRef(for: floating), pid: floating.pid, windowId: floating.windowId,
                to: fixture.workspaceId, mode: .floating
            )
            if navigation != .keyboard {
                XCTAssertTrue(manager.setScratchpadMembership(floating, to: 1))
                XCTAssertTrue(manager.setRevealedScratchpad(1))
            }
            let floatingId = UInt32(floating.windowId)
            let disjoint = floatFrame(inside: firstTile)
            XCTAssertFalse(disjoint.intersects(live))
            XCTAssertFalse(disjoint.intersects(landing))
            var currentFloatFrame = switch coverage {
            case .live: floatFrame(inside: live)
            case .disjoint: disjoint
            case .landing,
                 .below,
                 .moves: floatFrame(inside: landing)
            }
            let targetRow = windowOrderInfo(id: UInt32(target.token.windowId), frame: live, monitor: monitor)
            var landingSamples: [CGRect?] = []
            fixture.recorder.coveredByFloat = { windowId, candidates, frame in
                let floatRow = self.windowOrderInfo(id: floatingId, frame: currentFloatFrame, monitor: monitor)
                let rows = coverage == .below ? [targetRow, floatRow] : [floatRow, targetRow]
                XCTAssertEqual(windowId, UInt32(target.token.windowId))
                XCTAssertEqual(candidates, [floatingId])
                landingSamples.append(frame)
                return SkyLight.hasOverlappingWindowsAbove(
                    windowId,
                    among: candidates,
                    landingFrame: frame.map { self.windowServerRect($0, monitor: monitor) }
                ) { OnScreenWindow.visit(rows, $0) }
            }
            XCTAssertTrue(manager.confirmManagedFocus(
                source,
                in: fixture.workspaceId,
                activateWorkspaceOnMonitor: false
            ))
            fixture.recorder.operations.removeAll()

            switch navigation {
            case .keyboard:
                XCTAssertTrue(controller.niriLayoutHandler.focusNeighbor(direction: .right))
                XCTAssertEqual(manager.animationDriver.navigationSpring(in: fixture.workspaceId), .forward)
            case .wheel:
                controller.settings.gestures.scrollEnabled = true
                controller.mouseEventHandler.handleScrollWheelFromTap(MouseScrollIntake(
                    location: monitor.frame.center, deltaX: niriWheelScrollTickAmount, deltaY: 0,
                    momentumPhase: 0, phase: 0,
                    modifiersRawValue: controller.settings.gestures.scrollModifierKey.cgEventFlag.rawValue
                ))
            case .edge:
                XCTAssertTrue(controller.niriLayoutHandler.focusColumnBeyondView(
                    step: 1, in: fixture.workspaceId, on: monitor
                ))
            }

            let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
            XCTAssertEqual(request.token, target.token)
            XCTAssertEqual(fixture.state.selectedNodeId, target.id)
            XCTAssertEqual(fixture.state.viewOffset, settledState.viewOffset)
            XCTAssertTrue(manager.animationDriver.hasMotion(in: fixture.workspaceId))
            XCTAssertNotNil(controller.layoutRefreshController.layoutState.pendingRefresh)
            XCTAssertEqual(landingSamples, [landing])
            if coverage == .disjoint || coverage == .below {
                XCTAssertEqual(fixture.recorder.operations, [.submittedFocus(target.token)])
                XCTAssertFalse(try XCTUnwrap(fixture.recorder.queuedRaises.first).job.isCancelled)
                XCTAssertEqual(fixture.recorder.queuedRaises.count, 1)
                return
            }

            let firstFocus: FocusOperation = if sharedPid {
                .deactivate(source)
            } else if navigation == .keyboard {
                .submittedFocus(target.token)
            } else {
                .focus(target.token)
            }
            XCTAssertEqual(fixture.recorder.operations, [firstFocus])
            XCTAssertTrue(fixture.recorder.queuedRaises.isEmpty)
            if coverage == .moves { currentFloatFrame = disjoint }

            let adjacent = try XCTUnwrap(manager.monitors.first { $0.id != monitor.id })
            _ = controller.layoutRefreshController.buildMonitorSnapshot(for: adjacent)
            controller.axEventHandler.handleIntentExpired(request.requestId)

            XCTAssertEqual(landingSamples, [landing, landing])
            let completed: [FocusOperation] = if coverage == .moves {
                [.activate(target.token.pid), .activateSameApp(target.token), .raise]
            } else if sharedPid {
                [.activateSameApp(target.token)]
            } else {
                [.focus(target.token)]
            }
            XCTAssertEqual(fixture.recorder.operations, [firstFocus] + completed)
            XCTAssertTrue(fixture.recorder.queuedRaises.isEmpty)
        }
    }

    private func floatFrame(inside tile: CGRect) -> CGRect {
        let width = tile.width / 2
        let height = tile.height / 4
        return CGRect(x: tile.midX - width / 2, y: tile.minY + height / 2, width: width, height: height)
    }

    private func windowOrderInfo(id: UInt32, frame: CGRect, monitor: Monitor) -> [String: Any] {
        [
            kCGWindowNumber as String: id,
            kCGWindowOwnerPID as String: pid_t(1),
            kCGWindowLayer as String: Int32(0),
            kCGWindowBounds as String: windowServerRect(frame, monitor: monitor).dictionaryRepresentation
        ]
    }

    private func windowServerRect(_ rect: CGRect, monitor: Monitor) -> CGRect {
        CGRect(x: rect.minX, y: monitor.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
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
        fixture.recorder.coveredByFloat = { _, candidates, _ in candidates.contains(UInt32(floating.windowId)) }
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
            fixture.recorder.coveredByFloat = { _, _, _ in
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
        halfWidthColumns: Bool = false,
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
                hasOverlappingWindowsAbove: { recorder.coveredByFloat?($0, $1, $2) },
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
        let monitors: [Monitor] = if halfWidthColumns {
            [
                monitor,
                Monitor(
                    id: .init(displayId: monitor.displayId + 1),
                    displayId: monitor.displayId + 1,
                    frame: monitor.frame.offsetBy(dx: monitor.frame.width, dy: 0),
                    visibleFrame: monitor.visibleFrame.offsetBy(dx: monitor.frame.width, dy: 0),
                    hasNotch: false,
                    name: "Adjacent Display"
                )
            ]
        } else {
            [monitor]
        }
        controller.workspaceManager.applyMonitorConfigurationChange(monitors)
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        controller.workspaceManager.assignWorkspaceToMonitor(workspaceId, monitorId: monitor.id)
        _ = controller.workspaceManager.setActiveWorkspace(workspaceId, on: monitor.id)
        _ = controller.workspaceManager.focusWorkspace(id: workspaceId)
        controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(controller.niriEngine)
        var windows: [NiriWindow] = []
        let geometry = controller.niriInteractionGeometry(for: monitor)
        let widths: [CGFloat] = halfWidthColumns
            ? Array(repeating: (geometry.workingFrame.width - geometry.innerGap) / 2, count: 3)
            : [834, 1_010, 938, 834]
        for index in widths.indices {
            let token = WindowToken(
                pid: sharedPid ? 980_900 : 980_900 + pid_t(index),
                windowId: 981_000 + index
            )
            _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
            windows.append(engine.addWindow(token: token, to: workspaceId, afterSelection: windows.last?.id))
        }
        for (column, width) in zip(engine.columns(in: workspaceId), widths) {
            column.width = .fixed(width)
            column.cachedWidth = width
        }
        let gap = geometry.innerGap
        let position = engine.columns(in: workspaceId).prefix(selection).reduce(CGFloat.zero) {
            $0 + $1.cachedWidth + gap
        }
        let state = ViewportState(
            activeColumnIndex: selection,
            viewOffset: (halfWidthColumns ? 0 : 1_800) - position,
            selectedNodeId: windows[selection].id
        )
        controller.workspaceManager.updateNiriViewportState(state, for: workspaceId)
        if !halfWidthColumns {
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
        }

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
