// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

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

    private struct GapDrag {
        let gap: Double
        let pointer: CGFloat
        let settings: SettingsExport
    }

    static let gapRange = 0.0 ... 64.0
    static let widthRange = 40 ... 100

    let display: WelcomeDisplay
    @ObservationIgnored private let setup: WelcomeSetup
    @ObservationIgnored private var gapDrag: GapDrag?
    @ObservationIgnored private var focused: WindowToken?
    private(set) var neighbor: Neighbor?
    private(set) var reached: String?
    private(set) var gapPlace: Gap?
    private(set) var gap: Double
    private(set) var look: WelcomeLook?
    var widthPercent = widthRange.upperBound

    init(display: WelcomeDisplay, setup: WelcomeSetup) {
        self.display = display
        self.setup = setup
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
        case .gap:
            let place = Self.largestGap(between: spots().map(\.frame), around: monitor.frame.center)
            if place != gapPlace { gapPlace = place }
        default: break
        }
    }

    private func spots() -> [Spot] {
        let bounds = monitor.frame.insetBy(dx: -1, dy: -1)
        return (display.workspaceId.map(controller.workspaceManager.entries) ?? []).compactMap { entry in
            guard entry.mode == .tiling, entry.hiddenState == nil,
                  let frame = controller.settledFrame(of: entry.token), bounds.contains(frame)
            else { return nil }
            return Spot(token: entry.token, frame: frame)
        }
    }

    private func refreshNeighbor() {
        let last = focused, spots = spots()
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
        guard reached == nil else { return }
        let choices = [Direction.left, .right, .up, .down].compactMap { direction -> (Direction, Spot)? in
            guard let token = display.destination(of: direction), token != focused,
                  let spot = spots.first(where: { $0.token == token })
            else { return nil }
            return (direction, spot)
        }
        let marked = neighbor?.spot.token
        let next = (choices.first { $0.1.token == marked } ?? choices.first).map { direction, spot in
            Neighbor(
                spot: spot, name: name(of: spot.token, among: spots), direction: direction,
                shortcut: shortcut(for: direction)
            )
        }
        if next != neighbor { neighbor = next }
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

    private func shortcut(for direction: Direction) -> String? {
        guard controller.settings.hotkeysEnabled else { return nil }
        return controller.hotkeys.configuration.bindings.first {
            $0.command == .focus(direction) && !$0.binding.isUnassigned
        }?.binding.humanReadableString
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
