// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class NiriDragLandingTests: XCTestCase {
    private struct Strip {
        static let gap: CGFloat = 12
        static let columns = [[0], [1, 2], [3], [4, 5], [6]]
        static let tabbed = 3

        let engine = NiriLayoutEngine()
        let workspaceId = WorkspaceDescriptor.ID()
        let tokens = (0 ... 6).map { WindowToken(pid: 951, windowId: $0 + 1) }
        let context: NiriInteractionContext
        var state = ViewportState()

        init(_ orientation: Monitor.Orientation, active: Int) {
            let frame = orientation == .horizontal
                ? CGRect(x: 137, y: -241, width: 1_512, height: 912) : CGRect(x: -317, y: 89, width: 912, height: 1_512)
            context = .init(
                workspaceId: workspaceId, motion: .disabled, workingFrame: frame, gaps: Self.gap,
                orientation: orientation
            )
            let monitor = Monitor(
                id: .init(displayId: 95), displayId: 95, frame: frame, visibleFrame: frame, hasNotch: false,
                name: "Landing"
            )
            engine.syncWorkspaceAssignments([(workspaceId, monitor)], orientations: [monitor.id: orientation])
            for column in Self.columns {
                _ = engine.addWindow(token: tokens[column[0]], to: workspaceId, afterSelection: nil)
            }
            state = ViewportState(selectedNodeId: engine.findNode(for: tokens[0], in: workspaceId)?.id)
            for column in Self.columns where column.count > 1 {
                engine.attachTransferredWindow(
                    NiriWindow(token: tokens[column[1]]), stackedWith: engine.findNode(
                        for: tokens[column[0]],
                        in: workspaceId
                    )!,
                    after: true, in: workspaceId, state: &state
                )
            }
            let nodes = engine.columns(in: workspaceId)
            nodes[Self.tabbed].displayMode = .tabbed
            engine.updateTabbedColumnVisibility(column: nodes[Self.tabbed])
            for column in nodes {
                if orientation == .horizontal { column.width = .proportion(0.5) }
                else { column.height = .proportion(0.5) }
                column.setCachedPrimarySpan(0, orientation: orientation)
            }
            engine.resolvePrimaryContainerSpans(
                in: workspaceId, workingFrame: frame, gaps: Self.gap, orientation: orientation
            )
            state.activeColumnIndex = active
            state.jumpOffset(to: -Self.gap)
        }

        var strip: [LiveColumnMove.StripColumn] {
            engine.liveColumnStrip(context: context, state: state)
        }

        var order: [[WindowToken]] {
            engine.columns(in: workspaceId).map { $0.windowNodes.map(\.token) }
        }

        mutating func begin(_ index: Int, pullsTab: Bool = false) -> Bool {
            let window = engine.findNode(for: tokens[index], in: workspaceId)!
            return engine.liveColumnMoveBegin(
                windowId: window.id, windowToken: window.token, pullsTab: pullsTab, context: context, state: &state
            )
        }

        mutating func move(to cursor: CGPoint, at time: TimeInterval) -> LiveColumnMove.Step {
            let step = engine.liveColumnMoveUpdate(cursor: cursor, at: time, context: context, state: &state)
            if step.changesLayout { engine.liveColumnMoveSettled() }
            return step
        }

        func landing(after step: LiveColumnMove.Step, at cursor: CGPoint) -> DragLanding? {
            engine.liveColumnLanding(
                releasedAt: step.hoverDeadline == nil ? nil : cursor, strip: strip, context: context
            )
        }

        mutating func release(at cursor: CGPoint) {
            XCTAssertTrue(engine.liveColumnMoveEnd(releasedAt: cursor, context: context, state: &state))
            if engine.isLiveStackDropPending(in: workspaceId) {
                XCTAssertTrue(engine.liveStackDropFinish(context: context, state: &state))
            }
        }

        var frames: [WindowToken: CGRect] {
            engine.calculateLayout(
                state: state, workspaceId: workspaceId, monitorFrame: context.workingFrame,
                gaps: (Self.gap, Self.gap), orientation: context.orientation
            )
        }
    }

    private static let across = 13
    private static let along = 5

    private func points(in frame: CGRect) -> [CGPoint] {
        (0 ..< Self.across).flatMap { column in
            (0 ..< Self.along).map { row in
                CGPoint(
                    x: frame.minX + frame.width * (CGFloat(column) + 0.5) / CGFloat(Self.across),
                    y: frame.minY + frame.height * (CGFloat(row) + 0.5) / CGFloat(Self.along)
                )
            }
        }
    }

    func testTheSignNamesExactlyWhatLettingGoDoes() throws {
        var seen: [String: Int] = [:]
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for (dragged, active) in [(0, 0), (2, 1), (3, 1), (4, 3), (6, 3)] {
                for rests in [false, true] {
                    for point in points(in: Strip(orientation, active: active).context.workingFrame) {
                        var strip = Strip(orientation, active: active)
                        let before = strip.order
                        XCTAssertTrue(strip.begin(dragged))
                        var step = strip.move(to: point, at: 0)
                        var time: TimeInterval = 0
                        while rests, let deadline = step.hoverDeadline, deadline > time {
                            time = deadline
                            step = strip.move(to: point, at: time)
                        }
                        let landing = try XCTUnwrap(strip.landing(after: step, at: point))
                        strip.release(at: point)
                        let name = "\(orientation) window \(dragged) at \(point) rests \(rests) \(landing.place)"
                        assertLanded(landing, dragged: dragged, in: strip, before: before, name)
                        seen[kind(landing.place), default: 0] += 1
                    }
                }
            }
        }
        for expected in ["home", "beside left", "beside right", "beside up", "beside down", "tab"] {
            XCTAssertNotNil(seen[expected], expected)
        }
    }

    private func kind(_ place: DragLanding.Place) -> String {
        switch place {
        case .home: "home"
        case let .beside(_, side): "beside \(side.rawValue)"
        case .tab: "tab"
        default: "other"
        }
    }

    private func assertLanded(
        _ landing: DragLanding, dragged: Int, in strip: Strip, before: [[WindowToken]], _ name: String
    ) {
        let order = strip.order
        let moved = Strip.columns[Strip.tabbed].contains(dragged)
            ? Strip.columns[Strip.tabbed].map { strip.tokens[$0] } : [strip.tokens[dragged]]
        guard let column = order.firstIndex(where: { $0.contains(moved[0]) }) else { return XCTFail(name) }
        let slots = moved.compactMap { order[column].firstIndex(of: $0) }
        XCTAssertEqual(slots.count, moved.count, name)
        switch landing.place {
        case .home:
            XCTAssertEqual(order, before, name)
        case let .beside(other, side):
            guard let target = order.firstIndex(where: { $0.contains(other) }) else { return XCTFail(name) }
            if let step = side.primaryStep(for: strip.context.orientation) {
                XCTAssertEqual(column, target + step, name)
            } else {
                XCTAssertEqual(column, target, name)
                let beside = order[target].firstIndex(of: other) ?? 0
                let isAbove = side.secondaryStep(for: strip.context.orientation) == 1
                XCTAssertEqual(isAbove ? slots.min() : slots.max(), isAbove ? beside + 1 : beside - 1, name)
                let frames = strip.frames
                let frame = moved.compactMap { frames[$0] }.reduce(CGRect.null) { $0.union($1) }
                XCTAssertEqual(
                    strip.context.secondaryCoordinate(of: landing.frame.origin),
                    strip.context.secondaryCoordinate(of: frame.origin), accuracy: FrameTolerance.screenMatch, name
                )
                XCTAssertEqual(
                    strip.context.orientation == .horizontal ? landing.frame.height : landing.frame.width,
                    strip.context.orientation == .horizontal ? frame.height : frame.width,
                    accuracy: FrameTolerance.screenMatch, name
                )
            }
        case let .tab(other):
            XCTAssertTrue(order[column].contains(other), name)
            XCTAssertTrue(strip.engine.columns(in: strip.workspaceId)[column].isTabbed, name)
        default:
            XCTFail(name)
        }
    }
}
