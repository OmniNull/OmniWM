// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

@MainActor
final class DisplayArranger {
    enum Refusal: Equatable {
        case mouseWarpOff
        case mirroredDisplay
        case withheldDisplay
        case unidentifiedDisplay
        case unreachableDisplay
        case refusedByMacOS
        case movedElsewhere
    }

    enum Status: Equatable {
        case off
        case notNeeded
        case arranged
        case changedElsewhere
        case refused(Refusal)
    }

    struct Conditions: Equatable {
        var isWanted = true
        var warpsPointer = true
        var managesEveryDisplay = true
        var reachesEveryDisplay = true
        var scrollingVertically: Set<String> = []
    }

    struct Arrangement: Equatable {
        let desk: [DisplayPosition]
        let arranged: [DisplayPosition]
    }

    private struct Goal {
        let positions: [DisplayPosition]
        let status: Status
    }

    private struct Attempt {
        let desk: [DisplayPosition]
        let start: [DisplayPosition]
        let goal: Goal
        let succeeded: Bool
    }

    private struct LeftAlone {
        let displays: [DisplayPosition]
        let status: Status
    }

    var isIdle: Bool {
        pass == nil && arrangement == nil && unverified == nil && status == .off
    }

    private(set) var status = Status.off
    private(set) var arrangement: Arrangement?
    private let system: DisplayPositioning
    private let conditions: () -> Conditions?
    private let deskSettled: () -> Void
    private var isWanted = false
    private var unverified: Attempt?
    private var leftAlone: LeftAlone?
    private var pass: Task<Void, Never>?
    private var needsAnotherPass = false
    private var whenSettled: (() -> Void)?

    init(
        system: DisplayPositioning,
        conditions: @escaping () -> Conditions?,
        deskSettled: @escaping () -> Void
    ) {
        self.system = system
        self.conditions = conditions
        self.deskSettled = deskSettled
    }

    func isSettled(otherwise resume: @escaping () -> Void) -> Bool {
        if pass == nil {
            guard arrangement != nil || unverified != nil || conditions()?.isWanted == true else { return true }
            reconcile()
        }
        whenSettled = resume
        return false
    }

    func reconcile() {
        guard pass == nil else {
            needsAnotherPass = true
            return
        }
        pass = Task { [weak self] in
            await self?.settle()
            self?.finishPass()
        }
    }

    func waitUntilSettled() async {
        while let pass { await pass.value }
    }

    private func finishPass() {
        pass = nil
        if needsAnotherPass {
            needsAnotherPass = false
            reconcile()
            return
        }
        deskSettled()
        let resume = whenSettled
        whenSettled = nil
        resume?()
    }

    private func settle() async {
        guard let conditions = conditions() else { return }
        isWanted = conditions.isWanted
        if !isWanted { leftAlone = nil }
        let displays = system.connected()
        guard let positions = Self.positions(of: displays) else {
            if arrangement == nil, unverified == nil { status = isWanted ? .refused(.unidentifiedDisplay) : .off }
            return
        }
        takeNote(of: positions)
        let desk = arrangement?.desk ?? positions
        let goal = goal(from: desk, on: displays, conditions)
        guard goal.positions != positions else {
            if goal.positions == desk { release() }
            return status = goal.status
        }
        DisplayDesk.publish(Self.origins(desk, on: displays))
        let result = await system.move(Self.origins(goal.positions, on: displays))
        let attempt = Attempt(desk: desk, start: positions, goal: goal, succeeded: result == .success)
        if let reached = Self.positions(of: system.connected()) {
            conclude(attempt, at: reached, rightAway: true)
        } else {
            unverified = attempt
        }
    }

    private func takeNote(of positions: [DisplayPosition]) {
        if let unverified { conclude(unverified, at: positions, rightAway: false) }
        if let arrangement, positions != arrangement.arranged {
            if status == .arranged, Self.areSameDisplays(positions, arrangement.arranged) {
                leaveAlone(positions, as: .changedElsewhere)
            }
            release()
        }
        if let leftAlone, !Self.areSameDisplays(positions, leftAlone.displays) { self.leftAlone = nil }
    }

    private func conclude(_ attempt: Attempt, at positions: [DisplayPosition], rightAway: Bool) {
        unverified = nil
        let isSameSet = Self.areSameDisplays(positions, attempt.desk)
        if positions == attempt.start {
            if arrangement == nil { release() }
            status = .refused(attempt.succeeded ? .movedElsewhere : .refusedByMacOS)
            if attempt.succeeded, attempt.goal.positions != attempt.desk { leaveAlone(positions, as: status) }
        } else if attempt.succeeded, positions == attempt.goal.positions || rightAway && isSameSet {
            arrangement = Arrangement(desk: attempt.desk, arranged: positions)
            if positions == attempt.desk { release() }
            guard positions != attempt.goal.positions else { return status = attempt.goal.status }
            status = .refused(.movedElsewhere)
            guard attempt.goal.positions != attempt.desk else { return }
            leaveAlone(positions, as: status)
            needsAnotherPass = true
        } else {
            release()
            if isSameSet, positions != attempt.desk { leaveAlone(positions, as: .changedElsewhere) }
            needsAnotherPass = true
        }
    }

    private func leaveAlone(_ displays: [DisplayPosition], as status: Status) {
        if isWanted { leftAlone = LeftAlone(displays: displays, status: status) }
    }

    private func release() {
        arrangement = nil
        DisplayDesk.publish([:])
    }

    private func goal(
        from desk: [DisplayPosition], on displays: [ConnectedDisplay], _ conditions: Conditions
    ) -> Goal {
        guard conditions.isWanted else { return Goal(positions: desk, status: .off) }
        if let leftAlone { return Goal(positions: desk, status: leftAlone.status) }
        guard displays.count > 1 else { return Goal(positions: desk, status: .notNeeded) }
        if let refusal = refusal(displays, conditions) { return Goal(positions: desk, status: .refused(refusal)) }
        guard let main = displays.first(where: \.isMain)?.uuid,
              let staircase = DisplayStaircase.positions(
                  for: desk, main: main, scrollingVertically: conditions.scrollingVertically
              )
        else { return Goal(positions: desk, status: .notNeeded) }
        return Goal(positions: Self.ordered(staircase), status: .arranged)
    }

    private func refusal(_ displays: [ConnectedDisplay], _ conditions: Conditions) -> Refusal? {
        if displays.contains(where: \.isMirrored) { return .mirroredDisplay }
        if !conditions.managesEveryDisplay { return .withheldDisplay }
        if !conditions.warpsPointer { return .mouseWarpOff }
        if !conditions.reachesEveryDisplay { return .unreachableDisplay }
        return nil
    }

    private static func positions(of displays: [ConnectedDisplay]) -> [DisplayPosition]? {
        guard !displays.isEmpty else { return nil }
        var positions: [DisplayPosition] = []
        for display in displays {
            guard let uuid = display.uuid, !positions.contains(where: { $0.displayUUID == uuid }) else { return nil }
            positions.append(DisplayPosition(displayUUID: uuid, origin: display.frame.origin, size: display.frame.size))
        }
        return ordered(positions)
    }

    private static func ordered(_ positions: [DisplayPosition]) -> [DisplayPosition] {
        positions.sorted { $0.displayUUID < $1.displayUUID }
    }

    private static func areSameDisplays(_ lhs: [DisplayPosition], _ rhs: [DisplayPosition]) -> Bool {
        lhs.elementsEqual(rhs) { $0.displayUUID == $1.displayUUID && $0.size == $1.size }
    }

    private static func origins(
        _ positions: [DisplayPosition], on displays: [ConnectedDisplay]
    ) -> [CGDirectDisplayID: CGPoint] {
        var origins: [CGDirectDisplayID: CGPoint] = [:]
        for display in displays {
            origins[display.id] = positions.first { $0.displayUUID == display.uuid }?.origin
        }
        return origins
    }
}
