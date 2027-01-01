// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class WelcomePracticeModel {
    struct Spot: Equatable {
        let token: WindowToken
        let frame: CGRect
    }

    struct Neighbor: Equatable {
        let spot: Spot
        let name: String
        let direction: Direction
        let shortcut: String?
    }

    struct Gap: Equatable {
        let frame: CGRect
        let isBetweenRows: Bool
    }

    struct Move: Equatable {
        let window: Spot
        let place: Spot
        let name: String
        let goal: Direction

        var target: CGRect {
            WelcomePracticeModel.target(in: place.frame, toward: goal)
        }
    }

    private struct GapDrag {
        let gap: Double
        let pointer: CGFloat
        let settings: SettingsExport
    }

    static let gapRange = 0.0 ... 64.0
    static let widthRange = 40 ... 100

    let display: WelcomeDisplay
    @ObservationIgnored private let setup: WelcomeSetup
    @ObservationIgnored private let isDragging: @MainActor () -> Bool
    @ObservationIgnored private var gapDrag: GapDrag?
    @ObservationIgnored private var focused: WindowToken?
    private(set) var neighbor: Neighbor?
    private(set) var reached: String?
    private(set) var move: Move?
    private(set) var isHeld = false
    private(set) var hasMoved = false
    private(set) var isOverviewOpen = false
    private(set) var hasSeenOverview = false
    private(set) var gapPlace: Gap?
    private(set) var gap: Double
    private(set) var look: WelcomeLook?
    var widthPercent = widthRange.upperBound

    init(
        display: WelcomeDisplay, setup: WelcomeSetup,
        isDragging: @escaping @MainActor () -> Bool = { NSEvent.pressedMouseButtons != 0 }
    ) {
        self.display = display
        self.setup = setup
        self.isDragging = isDragging
        gap = display.gap
        if display.fit.mode == .widthPercent { widthPercent = display.fit.widthPercent.clamped(to: Self.widthRange) }
    }

    var monitor: Monitor {
        display.monitor
    }

    var problem: String? {
        setup.errorMessage
    }

    private var controller: WMController {
        display.controller
    }

    func refresh(for step: WelcomeStep) {
        switch step {
        case .focus: refreshNeighbor()
        case .move: refreshMove()
        case .overview: noteOverview(controller.windowActionHandler.overviewState)
        case .gap:
            let place = Self.largestGap(between: spots().inView.map(\.frame), around: monitor.frame.center)
            if place != gapPlace { gapPlace = place }
        default: break
        }
    }

    private func spots() -> (all: [Spot], inView: [Spot]) {
        let bounds = monitor.frame.insetBy(dx: -1, dy: -1)
        var all: [Spot] = [], inView: [Spot] = []
        for entry in display.workspaceId.map(controller.workspaceManager.entries) ?? [] where entry.mode == .tiling {
            guard let frame = controller.settledFrame(of: entry.token) else { continue }
            let spot = Spot(token: entry.token, frame: frame)
            all.append(spot)
            if entry.hiddenState == nil, bounds.contains(frame) { inView.append(spot) }
        }
        return (all, inView)
    }

    private func refreshNeighbor() {
        let last = focused, spots = spots().inView
        focused = controller.workspaceManager.renderableFocusToken ?? last
        if let focused, focused != last {
            if reached == nil, focused == neighbor?.spot.token, let last,
               controller.workspaceManager.entry(for: last) != nil
            {
                neighbor = nil
                reached = name(of: focused, among: spots)
            } else if reached != nil {
                reached = name(of: focused, among: spots)
            }
        }
        let marked = neighbor?.spot.token
        guard reached == nil, marked == nil || marked != controller.workspaceManager.pendingFocusedToken else { return }
        let choices = [Direction.left, .right, .up, .down].compactMap { direction -> (Direction, Spot)? in
            guard let token = display.destination(of: direction), token != focused,
                  let spot = spots.first(where: { $0.token == token })
            else { return nil }
            return (direction, spot)
        }
        let next = (choices.first { $0.1.token == marked } ?? choices.first).map { direction, spot in
            Neighbor(
                spot: spot, name: name(of: spot.token, among: spots), direction: direction,
                shortcut: display.shortcut(for: .focus(direction))
            )
        }
        if next != neighbor { neighbor = next }
    }

    private func refreshMove() {
        guard !hasMoved else { return }
        let held = isDragging()
        if held != isHeld { isHeld = held }
        guard !held else { return }
        let (all, spots) = spots()
        if let move, let window = all.first(where: { $0.token == move.window.token }),
           let place = all.first(where: { $0.token == move.place.token }),
           Self.side(of: window.frame, from: place.frame) == move.goal
        {
            hasMoved = true
            self.move = nil
            return
        }
        let token = controller.workspaceManager.renderableFocusToken
        let next = (spots.first { $0.token == token } ?? spots.first).flatMap { window in
            spots.filter { $0.token != window.token }
                .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
                .map { place in
                    Move(
                        window: window, place: place, name: name(of: window.token, among: spots),
                        goal: goal(at: place.frame, from: window.frame)
                    )
                }
        }
        if next != move { move = next }
    }

    private func goal(at place: CGRect, from window: CGRect) -> Direction {
        let side = Self.side(of: place, from: window)
        let runsAcross = controller.settings.monitors.effectiveOrientation(for: monitor) == .horizontal
        return (side == .left || side == .right) == runsAcross ? side : runsAcross ? .right : .down
    }

    nonisolated static func target(in place: CGRect, toward goal: Direction) -> CGRect {
        switch goal {
        case .left,
             .right:
            place.divided(atDistance: place.width / 4, from: goal == .left ? .minXEdge : .maxXEdge).slice
                .insetBy(dx: 0, dy: place.height / 4)
        case .up,
             .down:
            place.divided(atDistance: place.height / 4, from: goal == .up ? .maxYEdge : .minYEdge).slice
                .insetBy(dx: place.width / 3, dy: 0)
        }
    }

    func noteOverview(_ state: OverviewState) {
        guard !state.isAnimating, state.isOpen != isOverviewOpen else { return }
        isOverviewOpen = state.isOpen
        if !state.isOpen { hasSeenOverview = true }
    }

    static func side(of other: CGRect, from window: CGRect) -> Direction {
        let across = other.midX - window.midX, along = other.midY - window.midY
        if abs(across) >= abs(along) { return across < 0 ? .left : .right }
        return along < 0 ? .down : .up
    }

    private func name(of token: WindowToken, among spots: [Spot]) -> String {
        let hasTwin = spots.contains { $0.token != token && $0.token.pid == token.pid }
        let app = hasTwin ? nil : controller.appInfoCache.name(for: token.pid)
        return app ?? controller.windowName(of: token)
    }

    static func largestGap(between frames: [CGRect], around center: CGPoint) -> Gap? {
        if let gap = tallestGap(between: frames, around: center.x) { return Gap(frame: gap, isBetweenRows: false) }
        return tallestGap(between: frames.map(\.transposed), around: center.y).map {
            Gap(frame: $0.transposed, isBetweenRows: true)
        }
    }

    private static func tallestGap(between frames: [CGRect], around center: CGFloat) -> CGRect? {
        frames.flatMap { left in
            frames.compactMap { right -> CGRect? in
                let bottom = max(left.minY, right.minY), top = min(left.maxY, right.maxY)
                let gap = CGRect(x: left.maxX, y: bottom, width: right.minX - left.maxX, height: top - bottom)
                guard right.minX >= left.maxX, top > bottom,
                      !frames.contains(where: { $0 != left && $0 != right && $0.insetBy(dx: 1, dy: 1).intersects(gap) })
                else { return nil }
                return gap
            }
        }.max { first, second in
            (first.height.rounded(), -abs(first.midX - center)) < (second.height.rounded(), -abs(second.midX - center))
        }
    }

    func dragGap(to location: CGPoint) {
        dragGap(to: gapPlace?.isBetweenRows == true ? location.y : location.x)
    }

    func dragGap(to pointer: CGFloat) {
        if gapDrag == nil {
            gapDrag = GapDrag(gap: gap, pointer: pointer, settings: setup.settings.toExport())
            setup.settings.pauseSaving()
        }
        guard let start = gapDrag else { return }
        let value = (start.gap + pointer - start.pointer).rounded().clamped(to: Self.gapRange)
        guard value != gap else { return }
        gap = value
        display.gap = value
    }

    func endGapDrag() {
        guard let gapDrag else { return }
        self.gapDrag = nil
        setup.settings.resumeSaving()
        setup.note(since: gapDrag.settings)
    }

    func use(_ look: WelcomeLook) {
        endGapDrag()
        guard setup.adjust(look.apply) else { return }
        self.look = look
        gap = look.values.gap
        setup.write { display.gap = gap }
    }

    func setWidth(from center: CGFloat, to edge: CGFloat) {
        let share = abs(edge - center) * 2 / max(1, display.area.width)
        widthPercent = Int((share * 100).rounded()).clamped(to: Self.widthRange)
    }

    func keepWidth() {
        setup.write {
            display.setFit(
                widthPercent == Self.widthRange.upperBound ? SingleWindowFit(mode: .fill)
                    : SingleWindowFit(mode: .widthPercent, widthPercent: widthPercent)
            )
        }
    }
}

extension CGRect {
    fileprivate var transposed: CGRect {
        CGRect(x: minY, y: minX, width: height, height: width)
    }
}
