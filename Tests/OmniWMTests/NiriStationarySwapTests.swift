// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class NiriStationarySwapTests: XCTestCase {
    @MainActor
    private struct Fixture {
        let controller: WMController
        let workspace: WorkspaceDescriptor.ID
        let monitor: Monitor
        let engine: NiriLayoutEngine
        let stack: NiriContainer
        let neighbours: [NiriWindow]
        let orientation: Monitor.Orientation

        var handler: NiriLayoutHandler {
            controller.niriLayoutHandler
        }

        func plan(at time: TimeInterval? = nil, settled: Bool = false) throws -> WorkspaceLayoutPlan {
            let state = controller.workspaceManager.niriViewportState(for: workspace)
            var snapshot = try XCTUnwrap(handler.makeWorkspaceSnapshot(
                workspaceId: workspace,
                monitor: monitor,
                options: .init(
                    viewportState: state, useScrollAnimationPath: true, removalSeed: nil, isActiveWorkspace: true
                )
            ))
            snapshot.edgePictures = .none
            return handler.buildOnDemandLayoutPlan(
                snapshot: snapshot, engine: engine, monitor: monitor,
                animationTime: time, settlesAnimation: settled
            )
        }

        func recordNeighbourRequests(in plan: WorkspaceLayoutPlan) throws -> Int {
            let ledger = controller.axManager.frameLedger
            let peerTokens = Set(neighbours.map(\.token))
            var requests = 0
            for change in plan.diff.frameChanges where peerTokens.contains(change.token) {
                let window = try XCTUnwrap(controller.workspaceManager.entry(for: change.token)?.axRef)
                let target = AXFrameApplicationTarget(
                    pid: change.token.pid, window: window, frame: change.frame, components: change.components
                )
                let decision = ledger.prepareFrameApplication(
                    target, isRetry: false, verify: !plan.isAnimationTick, terminalObserver: nil
                )
                if let request = decision.request {
                    requests += 1
                    _ = ledger.handleFrameApplyResults([
                        WindowAdmissionTestSupport.successfulFrameResult(request: request)
                    ])
                }
            }
            return requests
        }
    }

    func testSwappingWithinAHorizontalStackKeepsBothNeighboursTucked() throws {
        try checkSwap(orientation: .horizontal, direction: .up)
    }

    func testSwappingWithinAVerticalStackKeepsBothNeighboursTucked() throws {
        try checkSwap(orientation: .vertical, direction: .right)
    }

    func testPrimaryWindowMotionKeepsTheUnsettledRevealWithoutViewportMotion() throws {
        for orientation: Monitor.Orientation in [.horizontal, .vertical] {
            let fixture = try makeFixture(orientation: orientation)
            let initial = try fixture.plan(settled: true)
            let member = try XCTUnwrap(fixture.stack.windowNodes.first)
            let peer = try XCTUnwrap(fixture.neighbours.last)
            let tucked = try XCTUnwrap(initial.diff.frameChanges.first { $0.token == peer.token }?.frame)
            let span = fixture.stack.cachedPrimarySpan(orientation: orientation)
            let displacement = orientation == .horizontal ? CGPoint(x: span, y: 0) : CGPoint(x: 0, y: span)
            let clock = try XCTUnwrap(fixture.engine.animationClock)
            member.animateMoveFrom(
                displacement: displacement, clock: clock,
                config: fixture.engine.windowMovementAnimationConfig, animated: true
            )

            XCTAssertFalse(fixture.controller.workspaceManager.animationDriver.hasMotion(in: fixture.workspace))
            XCTAssertFalse(fixture.engine.hasAnyColumnAnimationsRunning(in: fixture.workspace))
            let moving = try fixture.plan(at: clock.now())
            let revealed = try XCTUnwrap(moving.diff.frameChanges.first { $0.token == peer.token }?.frame)
            let display = fixture.monitor.frame
            switch orientation {
            case .horizontal:
                XCTAssertGreaterThan(revealed.intersection(display).width, tucked.intersection(display).width)
            case .vertical:
                XCTAssertGreaterThan(revealed.intersection(display).height, tucked.intersection(display).height)
            }
        }
    }

    func testTransferSizeFollowsSquaredClearance() throws {
        for entering in [true, false] {
            let fixture = try makeFixture(
                orientation: .horizontal,
                transfer: entering ? .consume : .expelFirst,
                next: true
            )
            let pair = fixture.engine.columns(in: fixture.workspace).flatMap(\.windowNodes)
            let before = try fixture.plan(settled: true)
            let command: WindowMovementAction = entering ? .consumeIntoColumn : .expelFromColumn
            XCTAssertEqual(fixture.controller.commandHandler.performCommand(.windowMovement(command)), .executed)
            let timing = try XCTUnwrap(pair.first?.transferResize?.timing)
            let interval = 1 / fixture.engine.displayRefreshRate(in: fixture.workspace)
            let sample = try fixture.plan(at: timing.startTime + interval)
            let end = try fixture.plan(at: timing.startTime + timing.duration + interval)
            let scale = fixture.engine.displayScale(in: fixture.workspace)
            let pixel = 1 / scale
            let response = interval * sqrt(fixture.engine.windowMovementAnimationConfig.stiffness)
            let remaining = (1 + response) * exp(-response)
            let separation = entering ? remaining : 1 - remaining
            for node in pair {
                let first = try XCTUnwrap(before.diff.frameChanges.first { $0.token == node.token }?.frame)
                let last = try XCTUnwrap(end.diff.frameChanges.first { $0.token == node.token }?.frame)
                let actual = try XCTUnwrap(sample.diff.frameChanges.first { $0.token == node.token }?.frame)
                let stacked = entering ? last : first
                let full = entering ? first : last
                let growth = (full.height - stacked.height) * separation * separation
                XCTAssertGreaterThan(full.height, stacked.height)
                XCTAssertEqual(actual.height, stacked.height + growth, accuracy: pixel)
                let fixedEdge: KeyPath<CGRect, CGFloat> = stacked.minY == full.minY ? \.minY : \.maxY
                XCTAssertEqual(actual[keyPath: fixedEdge], full[keyPath: fixedEdge], accuracy: pixel)
                XCTAssertTrue(fixture.controller.isSizeAnimating(node.token, in: fixture.workspace))
                _ = node.advanceMoveAnimations(at: timing.startTime + timing.duration + interval)
                XCTAssertNil(node.transferResize)
            }
        }
    }

    func testDisabledMotionSkipsTransferResize() throws {
        let fixture = try makeFixture(orientation: .horizontal, transfer: .consume, next: true)
        _ = try fixture.plan(settled: true)
        fixture.controller.motionPolicy.animationsEnabled = false
        XCTAssertEqual(try performTransfer(.move, in: fixture, next: true), .executed)
        let windows = fixture.engine.columns(in: fixture.workspace).flatMap(\.windowNodes)
        XCTAssertFalse(windows.isEmpty)
        XCTAssertTrue(windows.allSatisfy { $0.transferResize == nil })
    }

    func testStandaloneVerticalExpelStillSlidesTheFollowingColumn() throws {
        let fixture = try makeFixture(orientation: .vertical)
        _ = try fixture.plan(settled: true)
        let following = try XCTUnwrap(fixture.engine.columns(in: fixture.workspace).last)
        XCTAssertFalse(following.hasMoveAnimationRunning)
        XCTAssertEqual(fixture.controller.commandHandler.performCommand(.windowMovement(.expelFromColumn)), .executed)
        XCTAssertTrue(following.hasMoveAnimationRunning)
    }

    func testConsumeAndExpelStartFromThePreCommandLayout() throws {
        for orientation: Monitor.Orientation in [.horizontal, .vertical] {
            for command in [TransferCommand.move, .consumeOrExpel] {
                for next in [false, true] {
                    for transfer in [Transfer.expelFirst, .expelLast, .consume] {
                        try checkTransferStart(
                            orientation: orientation,
                            command: command,
                            next: next,
                            transfer: transfer
                        )
                    }
                }
            }
        }
    }

    func testStandaloneExpelAndPlacementStartFromThePreCommandLayout() throws {
        for orientation: Monitor.Orientation in [.horizontal, .vertical] {
            for transfer in [Transfer.expelFirst, .expelLast] {
                try checkTransferStart(orientation: orientation, command: .expel, next: true, transfer: transfer)
                for next in [false, true] {
                    try checkTransferStart(orientation: orientation, command: .place, next: next, transfer: transfer)
                }
            }
        }
    }

    func testCrossingWindowsResizeAtTheirSignedSeparation() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for next in [true, false] {
                try checkCrossing(orientation: orientation, next: next, interruptAtStart: true)
                try checkCrossing(orientation: orientation, next: next, interruptAtStart: false)
            }
        }
    }

    func testCrossingKeepsItsTimingWithAMinimizedWindow() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for next in [true, false] {
                try checkCrossing(orientation: orientation, next: next, interruptAtStart: false, minimized: true)
            }
        }
    }

    private func checkCrossing(
        orientation: Monitor.Orientation,
        next: Bool,
        interruptAtStart: Bool,
        minimized: Bool = false
    ) throws {
        let fixture = try makeFixture(orientation: orientation, transfer: .consume, next: next, minimized: minimized)
        _ = try fixture.plan(settled: true)
        let windows = fixture.engine.projectedColumns(in: fixture.workspace).flatMap(\.windows)
        XCTAssertEqual(windows.count, 2)
        XCTAssertEqual(fixture.engine.projectionExclusions(in: fixture.workspace).isEmpty, !minimized)
        let horizontal = orientation == .horizontal
        let position: KeyPath<CGRect, CGFloat> = horizontal ? \.minX : \.minY
        let span: KeyPath<CGRect, CGFloat> = horizontal ? \.height : \.width
        let edge: KeyPath<CGRect, CGFloat> = horizontal ? \.minY : \.minX
        let interval = 1 / fixture.engine.displayRefreshRate(in: fixture.workspace)
        let pixel = 1 / fixture.engine.displayScale(in: fixture.workspace)
        let detail = "\(orientation) next=\(next) start=\(interruptAtStart)"
        func frames(at time: TimeInterval) throws -> [CGRect] {
            _ = try fixture.plan(at: time)
            return try windows.map { try XCTUnwrap($0.renderedFrame) }
        }
        let original = try windows.map { try XCTUnwrap($0.renderedFrame) }
        let distance = original[1][keyPath: position] - original[0][keyPath: position]
        let full = original[0][keyPath: span]
        let stacked = (full - Self.innerGap) / CGFloat(windows.count)
        XCTAssertEqual(try performTransfer(.move, in: fixture, next: next), .executed)
        let consume = try XCTUnwrap(windows[0].transferResize?.timing)
        let responseTime = 1 / sqrt(fixture.engine.windowMovementAnimationConfig.stiffness)
        if !interruptAtStart {
            let moving = try XCTUnwrap(
                windows.first { horizontal ? $0.moveXAnimation != nil : $0.moveYAnimation != nil },
                detail
            )
            let current = try XCTUnwrap(horizontal ? moving.moveXAnimation : moving.moveYAnimation)
            let movingSpring = SpringAnimation(
                from: 1, to: 0, startTime: consume.startTime - responseTime,
                config: fixture.engine.windowMovementAnimationConfig
            )
            let earlier = MoveAnimation(animation: movingSpring, fromOffset: current.fromOffset)
            if horizontal {
                moving.moveXAnimation = earlier
            } else {
                moving.moveYAnimation = earlier
            }
            XCTAssertLessThan(movingSpring.startTime, consume.startTime)
            XCTAssertNotEqual(earlier.currentVelocity(at: consume.startTime), 0)
        }
        let incoming = try frames(at: consume.startTime + (interruptAtStart ? 0 : responseTime))
        let stackedFrames = try windows.map { try XCTUnwrap($0.frame) }
        let start = incoming[1][keyPath: position] - incoming[0][keyPath: position]
        XCTAssertGreaterThan(start, 0, detail)
        if interruptAtStart { XCTAssertEqual(start, distance, detail) }
        XCTAssertEqual(try performTransfer(.move, in: fixture, next: next), .executed)
        let expel = try XCTUnwrap(windows[0].transferResize?.timing)
        if !interruptAtStart {
            let mover = windows[next ? 0 : 1]
            let slide = try XCTUnwrap(horizontal ? mover.moveXAnimation : mover.moveYAnimation, detail)
            XCTAssertEqual(slide.animation.startTime, expel.startTime, detail)
        }
        let first = try frames(at: expel.startTime)
        XCTAssertEqual(first.map(\.size), incoming.map(\.size), detail)
        var closest = distance
        var shrink = full
        for elapsed in stride(from: interval, through: expel.duration, by: interval) {
            let drawn = try frames(at: expel.startTime + elapsed)
            let separation = drawn[1][keyPath: position] - drawn[0][keyPath: position]
            if abs(separation) < closest {
                closest = abs(separation)
                shrink = drawn[0][keyPath: span]
            }
            let reference = separation > 0 ? start : distance
            let ratio = separation / reference
            for index in drawn.indices {
                let frame = drawn[index]
                let extent = separation > 0 ? incoming[index][keyPath: span] : full
                let expected = stacked + (extent - stacked) * ratio * ratio
                let rounding = pixel + (extent - stacked) * pixel * (2 * abs(separation) + pixel) /
                    (reference * reference)
                XCTAssertEqual(frame[keyPath: span], expected, accuracy: rounding, "\(detail) separation=\(separation)")
                let fixed = stackedFrames[index][keyPath: edge] == original[0][keyPath: edge]
                    ? frame[keyPath: edge] : frame[keyPath: edge] + frame[keyPath: span] - full
                XCTAssertEqual(fixed, original[0][keyPath: edge], accuracy: pixel, detail)
            }
        }
        XCTAssertLessThan(shrink, incoming[0][keyPath: span], detail)
        let final = try frames(at: expel.startTime + expel.duration + interval)
        XCTAssertEqual(final.map(\.size), original.map(\.size), detail)
        XCTAssertEqual(final[0][keyPath: position] - final[1][keyPath: position], distance, detail)
    }

    func testConsecutiveConsumesAndExpelsUseTheNewTransferTime() throws {
        for orientation: Monitor.Orientation in [.horizontal, .vertical] {
            for next in [false, true] {
                let fixture = try makeFixture(orientation: orientation, transfer: .consume, next: next)
                let pair = fixture.engine.columns(in: fixture.workspace).flatMap(\.windowNodes)
                _ = try fixture.plan(settled: true)
                XCTAssertEqual(try performTransfer(.move, in: fixture, next: next), .executed)
                let incoming = try XCTUnwrap(pair.first?.transferResize?.timing)
                let interval = 1 / fixture.engine.displayRefreshRate(in: fixture.workspace)
                let sample = try fixture.plan(at: incoming.startTime + interval)
                let previous = try pair.map { node in
                    try XCTUnwrap(sample.diff.frameChanges.first { $0.token == node.token }?.frame)
                }
                XCTAssertEqual(try performTransfer(.move, in: fixture, next: next), .executed)
                let outgoing = try XCTUnwrap(pair.first?.transferResize?.timing)
                XCTAssertGreaterThan(outgoing.startTime, incoming.startTime, "\(orientation) next=\(next)")
                let first = try fixture.plan(at: outgoing.startTime)
                let shown = try pair.map { node in
                    try XCTUnwrap(first.diff.frameChanges.first { $0.token == node.token }?.frame)
                }
                XCTAssertEqual(shown.map(\.size), previous.map(\.size), "\(orientation) next=\(next)")
            }
        }
    }

    func testInterruptedConsumeKeepsTheFocusedWindowAnchoredThroughTheOldColumnDeadline() throws {
        let fixture = try makeFixture(orientation: .horizontal, transfer: .consume)
        let columns = fixture.engine.columns(in: fixture.workspace)
        let focused = try XCTUnwrap(columns.first?.windowNodes.first)
        let target = try XCTUnwrap(columns.last)
        let initial = try fixture.plan(settled: true)
        let anchor = try XCTUnwrap(initial.diff.frameChanges.first { $0.token == focused.token }?.frame.minX)
        let config = fixture.engine.windowMovementAnimationConfig
        let duration = SpringAnimation.UnitDecay(startTime: 0, config: config).duration
        let response = 1 / sqrt(config.stiffness)
        let now = try XCTUnwrap(fixture.engine.animationClock).now()
        fixture.engine.animationClock = AnimationClock(heldAt: now)
        let previous = SpringAnimation.UnitDecay(startTime: now - duration + response, config: config)
        let distance = target.cachedWidth + Self.innerGap
        target.shift(by: -distance, orientation: .horizontal, timing: previous)
        _ = try fixture.plan(at: now)

        XCTAssertEqual(try performTransfer(.move, in: fixture, next: true), .executed)
        let slide = try XCTUnwrap(target.moveAnimation)
        XCTAssertEqual(slide.animation.startTime, now)
        let offset = distance * (1 - previous.remaining(at: slide.animation.startTime))
        XCTAssertEqual(slide.fromOffset, offset, accuracy: distance.ulp)
        let scale = fixture.engine.displayScale(in: fixture.workspace)
        let interval = 1 / fixture.engine.displayRefreshRate(in: fixture.workspace)
        let deadline = previous.startTime + previous.duration
        let manager = fixture.controller.workspaceManager
        let offsetAtRest = manager.niriViewportState(for: fixture.workspace).viewOffset
        for time in [deadline - interval, deadline, deadline + interval] {
            let plan = try fixture.plan(at: time)
            let position = try XCTUnwrap(plan.diff.frameChanges.first { $0.token == focused.token }?.frame.minX)
            let viewport = manager.animationDriver.liveViewOffset(
                in: fixture.workspace, semanticOffset: offsetAtRest, at: time
            ) ?? offsetAtRest
            XCTAssertEqual(position + viewport.roundedToPhysicalPixel(scale: scale), anchor, accuracy: 1 / scale)
        }
    }

    func testReversingAnExpelStartsFromTheLastDrawnFrames() throws {
        for orientation: Monitor.Orientation in [.horizontal, .vertical] {
            for command in TransferCommand.allCases {
                let fixture = try makeFixture(orientation: orientation, transfer: .expelFirst, next: true)
                let pair = fixture.engine.columns(in: fixture.workspace).flatMap(\.windowNodes)
                let before = try fixture.plan(settled: true)
                for change in before.diff.frameChanges {
                    fixture.controller.axManager.confirmFrameWrite(for: change.token.windowId, frame: change.frame)
                }
                let outward = try performTransfer(command, in: fixture, next: true)
                XCTAssertEqual(outward, .executed)
                let outgoing = try XCTUnwrap(pair[0].transferResize)
                let interval = 1 / fixture.engine.displayRefreshRate(in: fixture.workspace)
                let sample = try fixture.plan(at: outgoing.timing.startTime + interval)
                let drawn = try pair.map { node in
                    try XCTUnwrap(sample.diff.frameChanges.first { $0.token == node.token }?.frame)
                }
                XCTAssertNotEqual(drawn.first, before.diff.frameChanges.first { $0.token == pair[0].token }?.frame)
                let inward = try performTransfer(command == .move ? .move : .consumeOrExpel, in: fixture, next: false)
                XCTAssertEqual(inward, .executed)
                XCTAssertEqual(fixture.engine.columns(in: fixture.workspace).count, 1)
                let returning = try XCTUnwrap(pair[0].transferResize)
                let reversed = try fixture.plan(at: returning.timing.startTime)
                XCTAssertEqual(
                    pair.map { node in reversed.diff.frameChanges.first { $0.token == node.token }?.frame },
                    drawn,
                    "\(orientation) \(command)"
                )
            }
        }
    }

    private enum Transfer {
        case expelFirst
        case expelLast
        case consume
    }

    private enum TransferCommand: CaseIterable {
        case move
        case consumeOrExpel
        case expel
        case place
    }

    private func performTransfer(
        _ command: TransferCommand, in fixture: Fixture, next: Bool
    ) throws -> ExternalCommandResult {
        let commands = fixture.controller.commandHandler
        switch command {
        case .move:
            let direction: Direction = fixture.orientation == .horizontal
                ? (next ? .right : .left) : (next ? .up : .down)
            return commands.performCommand(.move(direction))
        case .consumeOrExpel:
            return commands.performCommand(.windowMovement(next ? .consumeOrExpelRight : .consumeOrExpelLeft))
        case .expel:
            return commands.performCommand(.windowMovement(.expelFromColumn))
        case .place:
            let state = fixture.controller.workspaceManager.niriViewportState(for: fixture.workspace)
            let selected = try XCTUnwrap(fixture.stack.windowNodes.first { $0.id == state.selectedNodeId })
            let slot = state.activeColumnIndex + 1
            return fixture.controller.performWindowAction(.placeInOwnColumn(next ? slot + 1 : slot), on: selected.token)
        }
    }

    private func checkTransferStart(
        orientation: Monitor.Orientation, command: TransferCommand, next: Bool, transfer: Transfer
    ) throws {
        let fixture = try makeFixture(orientation: orientation, transfer: transfer, next: next)
        let pair = fixture.engine.columns(in: fixture.workspace).flatMap(\.windowNodes)
        let context = "\(orientation) \(command) \(next ? "next" : "previous") \(transfer)"
        let before = try fixture.plan(settled: true)
        for change in before.diff.frameChanges {
            fixture.controller.axManager.confirmFrameWrite(for: change.token.windowId, frame: change.frame)
        }
        let expected = pair.map { node in before.diff.frameChanges.first { $0.token == node.token }?.frame }
        XCTAssertFalse(expected.contains(nil), context)
        for frame in expected.compactMap(\.self) {
            XCTAssertTrue(fixture.monitor.frame.contains(frame), context)
        }
        let columnCount = fixture.engine.columns(in: fixture.workspace).count
        let result = try performTransfer(command, in: fixture, next: next)
        XCTAssertEqual(result, .executed, context)
        let columnDelta = transfer == .consume ? -1 : 1
        XCTAssertEqual(fixture.engine.columns(in: fixture.workspace).count, columnCount + columnDelta, context)

        let firstPass = try XCTUnwrap(fixture.controller.workspaceManager.withBatchedLayoutBuild {
            fixture.handler.layoutWithNiriEngine(activeWorkspaces: [fixture.workspace])
        }.first, context)
        for node in pair {
            XCTAssertFalse(firstPass.diff.visibilityChanges.contains { change in
                if case let .hide(token, _) = change { return token == node.token }
                return false
            }, context)
            XCTAssertNotNil(firstPass.diff.frameChanges.first { $0.token == node.token }, context)
        }
        let start = try XCTUnwrap(pair.first?.transferResize?.timing.startTime, context)
        let atStart = try fixture.plan(at: start)
        XCTAssertEqual(
            pair.map { node in atStart.diff.frameChanges.first { $0.token == node.token }?.frame },
            expected,
            context
        )
    }

    private func checkSwap(orientation: Monitor.Orientation, direction: Direction) throws {
        let fixture = try makeFixture(orientation: orientation)
        let initial = try fixture.plan(settled: true)
        let frames = Dictionary(uniqueKeysWithValues: initial.diff.frameChanges.map { ($0.token, $0.frame) })
        let columns = fixture.engine.columns(in: fixture.workspace)
        let geometry = columns.map(\.frame)
        let parked = columns.map(\.isParked)
        let members = fixture.stack.windowNodes

        for neighbour in fixture.neighbours {
            let frame = try XCTUnwrap(frames[neighbour.token])
            let primarySpan = orientation == .horizontal ? frame.width : frame.height
            let intersection = frame.intersection(fixture.monitor.frame)
            let contact = orientation == .horizontal ? intersection.width : intersection.height
            XCTAssertGreaterThan(contact, 0)
            XCTAssertLessThan(contact, primarySpan)
            fixture.controller.axManager.confirmFrameWrite(for: neighbour.token.windowId, frame: frame)
        }

        XCTAssertEqual(fixture.controller.commandHandler.performCommand(.move(direction)), .executed)
        XCTAssertEqual(fixture.stack.windowNodes.map(\.token), members.reversed().map(\.token))
        let pairAnimations = try members.map { member in
            try XCTUnwrap(orientation == .horizontal ? member.moveYAnimation : member.moveXAnimation)
        }
        XCTAssertTrue(fixture.neighbours.allSatisfy { !$0.hasAnyAnimationRunning })

        let start = try XCTUnwrap(pairAnimations.map(\.animation.startTime).min())
        let end = try XCTUnwrap(pairAnimations.map { $0.animation.startTime + $0.animation.duration }.max())
        let firstRelayout = try initialRelayout(fixture, start: start)
        var requests = try fixture.recordNeighbourRequests(in: firstRelayout)
        let interval = 1 / fixture.engine.displayRefreshRate(in: fixture.workspace)

        let midway = try fixture.plan(at: start + (end - start) / 2)
        for (member, other) in zip(members, members.reversed()) {
            let sample = try XCTUnwrap(midway.diff.frameChanges.first { $0.token == member.token }?.frame)
            XCTAssertNotEqual(sample, frames[member.token])
            XCTAssertNotEqual(sample, frames[other.token])
        }
        for time in stride(from: start, to: end, by: interval) {
            let plan = try fixture.plan(at: time)
            requests += try fixture.recordNeighbourRequests(in: plan)
            for neighbour in fixture.neighbours {
                let planned = plan.diff.frameChanges.first { $0.token == neighbour.token }?.frame
                XCTAssertEqual(planned, frames[neighbour.token])
            }
        }

        XCTAssertFalse(fixture.engine.tickAllWindowAnimations(in: fixture.workspace, at: end.nextUp))
        let settled = try fixture.plan(at: end.nextUp, settled: true)
        requests += try fixture.recordNeighbourRequests(in: settled)
        XCTAssertEqual(requests, 0, "The frame ledger prepared writes for stationary neighbours")
        for (member, other) in zip(members, members.reversed()) {
            XCTAssertEqual(settled.diff.frameChanges.first { $0.token == member.token }?.frame, frames[other.token])
        }
        XCTAssertEqual(columns.map(\.frame), geometry)
        XCTAssertEqual(columns.map(\.isParked), parked)
    }

    private func initialRelayout(_ fixture: Fixture, start: TimeInterval) throws -> WorkspaceLayoutPlan {
        if fixture.orientation == .vertical {
            return try fixture.plan(at: start)
        }
        let plans = fixture.controller.workspaceManager.withBatchedLayoutBuild {
            fixture.handler.layoutWithNiriEngine(activeWorkspaces: [fixture.workspace])
        }
        return try XCTUnwrap(plans.first)
    }

    private func makeFixture(
        orientation: Monitor.Orientation, transfer: Transfer? = nil, next: Bool = true, minimized: Bool = false
    ) throws -> Fixture {
        let controller = WindowAdmissionTestSupport.controller(prefix: "NiriStationarySwapTests")
        let displayID: CGDirectDisplayID = 95_200
        let frame = orientation == .horizontal
            ? CGRect(x: 0, y: 0, width: 1_600, height: 900)
            : CGRect(x: 0, y: 0, width: 900, height: 1_600)
        let monitor = Monitor(
            id: .init(displayId: displayID), displayId: displayID, frame: frame, visibleFrame: frame,
            hasNotch: false, name: "Stationary Swap"
        )
        configureSwapGeometry(controller, monitor: monitor)
        let manager = controller.workspaceManager
        manager.applyMonitorConfigurationChange([monitor])
        let workspace = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        _ = manager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(controller.niriEngine)
        engine.animationClock = AnimationClock()
        let working = controller.niriWorkingFrame(for: monitor)
        let available = orientation == .horizontal ? working.width : working.height
        let pairSize = 2
        let span = transfer == nil ? available : (available - Self.innerGap) / CGFloat(pairSize)
        let count = transfer == nil ? pairSize + 2 : pairSize + (minimized ? 1 : 0)
        let pid: pid_t = 95_201
        let tokens = (0 ..< count).map { WindowToken(pid: pid, windowId: Int(pid) + $0) }
        let nodes = tokens.map { token in
            _ = WindowAdmissionTestSupport.track(token, in: workspace, controller: controller)
            return engine.addWindow(token: token, to: workspace, afterSelection: nil)
        }
        if minimized {
            manager.setWindowMinimized(true, token: tokens[pairSize])
        }
        let columns = engine.columns(in: workspace)
        let active = switch transfer {
        case nil: 1
        case .expelFirst,
             .expelLast: 0
        case .consume: next ? 0 : 1
        }
        let stack = columns[active]
        let selected = transfer == .expelLast ? nodes[1] : nodes[active]
        manager.withEngineMutationScope(in: workspace) {
            if transfer != .consume {
                stack.appendChild(nodes[active + 1])
                columns[active + 1].remove()
            }
            for column in engine.columns(in: workspace) {
                switch orientation {
                case .horizontal: column.width = .fixed(span)
                case .vertical: column.height = .fixed(span)
                }
                column.setCachedPrimarySpan(span, orientation: orientation)
            }
        }
        manager.withNiriViewportState(for: workspace) {
            $0.activeColumnIndex = active
            $0.selectedNodeId = selected.id
            if transfer == .consume {
                $0.jumpOffset(to: -CGFloat(active) * (span + Self.innerGap))
            }
        }
        _ = manager.commitWorkspaceSelection(nodeId: selected.id, focusedToken: selected.token, in: workspace)
        controller.layoutRefreshController.displayLinkActivationForTests = { _ in true }
        controller.layoutRefreshController.layoutState.hasCompletedInitialRefresh = true
        registerCleanup(controller)
        return Fixture(
            controller: controller, workspace: workspace, monitor: monitor, engine: engine, stack: stack,
            neighbours: transfer == nil ? [nodes[0], nodes[3]] : [], orientation: orientation
        )
    }

    private static let innerGap: CGFloat = 12

    private func configureSwapGeometry(_ controller: WMController, monitor: Monitor) {
        let innerGap = Double(Self.innerGap)
        let untuckedContact = 5.0
        let outerGap = innerGap + untuckedContact
        controller.settings.gaps.update(.init(
            monitorName: monitor.name, monitorDisplayId: monitor.displayId, innerGap: innerGap,
            outerGapLeft: outerGap, outerGapRight: outerGap, outerGapTop: outerGap, outerGapBottom: outerGap
        ), for: monitor)
        controller.settings.niri.moveWindowStacksIntoColumn = true
        controller.motionPolicy.animationsEnabled = true
        controller.settings.borders.enabled = false
        controller.settings.workspaceBar.enabled = false
        controller.settings.niri.edgeGaps = true
        controller.settings.niri.edgePeekPercent = 0
        controller.settings.niri.shrinkToFit = false
        controller.settings.focus.moveCrossesMonitorAtEdge = false
    }

    private func registerCleanup(_ controller: WMController) {
        addTeardownBlock { @MainActor [controller] in
            controller.layoutRefreshController.resetState()
            controller.mouseEventHandler.cleanup()
            controller.surfaceReconciler.cleanup()
            controller.axManager.cleanup()
        }
    }
}
