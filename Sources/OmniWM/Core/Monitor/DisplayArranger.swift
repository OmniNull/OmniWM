// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Observation

@MainActor @Observable
final class DisplayArranger {
    enum Refusal: Equatable {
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
        case displaySettingsOpen
        case changedElsewhere
        case refused(Refusal)
    }

    struct Conditions: Equatable {
        var isWanted = true
        var showsDisplaySettings = false
        var managesEveryDisplay = true
        var reachesEveryDisplay = true
        var scrollingVertically: Set<String> = []
    }

    private struct Goal {
        let positions: [DisplayPosition]
        let status: Status
    }

    private struct Attempt {
        let start: DisplayArrangement
        let goal: Goal
        let repairs: Bool
        let succeeded: Bool
    }

    private struct LeftAlone {
        let displays: [DisplayPosition]
        let status: Status
    }

    static let disturbanceMemory = Duration.seconds(60)
    static let toleratedDisturbances = 2

    var isIdle: Bool {
        pass == nil && !isHolding && status == .off
    }

    private var isHolding: Bool {
        arrangement != nil || unverified != nil
    }

    var hasMovedDisplays: Bool {
        guard let arrangement else { return unverified != nil }
        return arrangement.arranged != arrangement.desk
    }

    private(set) var status = Status.off
    @ObservationIgnored private(set) var arrangement: DisplayArrangement?
    private let system: DisplayPositioning
    private let now: () -> ContinuousClock.Instant
    private let conditions: () -> Conditions?
    private let deskSettled: () -> Void
    @ObservationIgnored private var isWanted = false
    @ObservationIgnored private var unverified: Attempt?
    @ObservationIgnored private var leftAlone: LeftAlone?
    @ObservationIgnored private var disturbances: [ContinuousClock.Instant] = []
    @ObservationIgnored private var savedWatch: AnyObject?
    @ObservationIgnored private var pass: Task<Void, Never>?
    @ObservationIgnored private var needsAnotherPass = false
    @ObservationIgnored private var whenSettled: (() -> Void)?

    init(
        system: DisplayPositioning,
        now: @escaping () -> ContinuousClock.Instant = { .now },
        conditions: @escaping () -> Conditions?,
        deskSettled: @escaping () -> Void
    ) {
        self.system = system
        self.now = now
        self.conditions = conditions
        self.deskSettled = deskSettled
    }

    func isSettled(otherwise resume: @escaping () -> Void) -> Bool {
        if pass == nil {
            guard isHolding || conditions()?.isWanted == true else { return true }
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

    func resume() {
        leftAlone = nil
        disturbances = []
        reconcile()
    }

    func deskWorthArranging() -> [DisplayPosition]? {
        guard pass == nil, arrangement == nil, let conditions = conditions() else { return nil }
        let displays = system.connected()
        guard let desk = [DisplayPosition](displays), displays.count > 1,
              refusal(displays, conditions) == nil, staircase(for: desk, on: displays, conditions) != nil
        else { return nil }
        return desk
    }

    func waitUntilSettled() async {
        while let pass { await pass.value }
    }

    func leaveTheDeskSaved() async {
        await waitUntilSettled()
        guard isHolding else { return }
        let displays = system.connected()
        guard let positions = [DisplayPosition](displays) else { return }
        let saved = system.saved(displays)
        takeNote(of: positions, saved: saved)
        guard let arrangement, canRepair(arrangement, saved: saved) else { return }
        _ = await system.move(arrangement.desk.origins(on: displays), arrangement.kept)
    }

    private func finishPass() {
        pass = nil
        if needsAnotherPass {
            needsAnotherPass = false
            reconcile()
            return
        }
        savedWatch = isHolding ? savedWatch ?? system.watchSaved { [weak self] in self?.reconcile() } : nil
        deskSettled()
        let resume = whenSettled
        whenSettled = nil
        resume?()
    }

    private func settle() async {
        guard let conditions = conditions() else { return }
        isWanted = conditions.isWanted && !conditions.showsDisplaySettings
        if !isWanted { leftAlone = nil }
        let displays = system.connected()
        guard let positions = [DisplayPosition](displays) else {
            if !isHolding {
                status = conditions.isWanted ? .refused(.unidentifiedDisplay) : .off
            }
            return
        }
        let saved = system.saved(displays)
        takeNote(of: positions, saved: saved)
        let start = arrangement ?? DisplayArrangement(desk: positions, arranged: positions, saved: saved?.origins)
        let repairs = canRepair(start, saved: saved)
        var goal = goal(from: start.desk, on: displays, conditions)
        if repairs { goal = Goal(positions: start.desk, status: goal.status) }
        DisplayDesk.publish(start.desk.origins(on: displays))
        guard goal.positions != positions || repairs else {
            if goal.positions == start.desk, start.kept == .forAppOnly { release() }
            return status = goal.status
        }
        let result = await system.move(goal.positions.origins(on: displays), repairs ? start.kept : .forAppOnly)
        let attempt = Attempt(start: start, goal: goal, repairs: repairs, succeeded: result == .success)
        if let reached = [DisplayPosition](system.connected()) {
            conclude(attempt, at: reached, rightAway: true)
        } else {
            unverified = attempt
        }
    }

    private func conclude(_ attempt: Attempt, at positions: [DisplayPosition], rightAway: Bool) {
        unverified = nil
        let (start, goal) = (attempt.start, attempt.goal)
        let isSameDisplays = positions.isSameDisplays(as: start.desk)
        if attempt.repairs, attempt.succeeded, isSameDisplays,
           positions != start.arranged || start.desk == start.arranged
        {
            release()
            needsAnotherPass = true
        } else if positions == start.arranged {
            if arrangement == nil { release() }
            status = .refused(attempt.succeeded ? .movedElsewhere : .refusedByMacOS)
            if attempt.succeeded, goal.positions != start.desk { leaveAlone(positions, as: status) }
        } else if attempt.succeeded, positions == goal.positions || rightAway && isSameDisplays {
            finish(attempt, at: positions)
        } else {
            release()
            if isSameDisplays, positions != start.desk { leaveAlone(positions, as: .changedElsewhere) }
            needsAnotherPass = true
        }
    }

    private func finish(_ attempt: Attempt, at positions: [DisplayPosition]) {
        let (start, goal) = (attempt.start, attempt.goal)
        arrangement = DisplayArrangement(
            desk: start.desk, arranged: positions,
            ours: start.ours + (positions == start.desk ? [] : [positions.origins]), saved: start.saved,
            kept: start.kept
        )
        if positions == start.desk, start.kept == .forAppOnly { release() }
        guard positions != goal.positions else { return status = goal.status }
        status = .refused(.movedElsewhere)
        guard goal.positions != start.desk else { return }
        leaveAlone(positions, as: status)
        needsAnotherPass = true
    }

    private func leaveAlone(_ displays: [DisplayPosition], as status: Status) {
        if isWanted { leftAlone = LeftAlone(displays: displays, status: status) }
    }

    private func release() {
        arrangement = nil
        DisplayDesk.publish([:])
    }
}

extension DisplayArranger {
    private func takeNote(of positions: [DisplayPosition], saved: SavedArrangement?) {
        if let unverified { conclude(unverified, at: positions, rightAway: false) }
        if let arrangement, positions != arrangement.arranged { follow(positions, saved: saved, from: arrangement) }
        if let arrangement, let saved {
            self.arrangement?.saved = saved.origins
            if !arrangement.ours.contains(saved.origins) {
                if arrangement.kept == .permanently { self.arrangement?.kept = .forAppOnly }
            } else if let before = arrangement.saved, before != saved.origins {
                self.arrangement?.kept = .permanently
                if isDisturbedTooOften() { leaveAlone(positions, as: .changedElsewhere) }
            }
        }
        if let leftAlone, !positions.isSameDisplays(as: leftAlone.displays) { self.leftAlone = nil }
    }

    private func follow(_ positions: [DisplayPosition], saved: SavedArrangement?, from last: DisplayArrangement) {
        let isSameSet = positions.isSameSet(as: last.arranged)
        let isSameDisplays = positions.isSameDisplays(as: last.arranged)
        if !isSameDisplays { disturbances = [] }
        let known = isSameSet ? last.saved : saved?.origins
        let isSavedOne = last.kept != .permanently && saved?.hasModesOnScreen == true
            && saved?.origins == positions.origins && known == positions.origins
        let carried = isSavedOne ? nil : last.carriedDesk(to: positions)
        if status == .arranged, isSameDisplays, carried?.isUntouched != true,
           !(isSavedOne || positions == last.desk) || isDisturbedTooOften()
        {
            leaveAlone(positions, as: .changedElsewhere)
        }
        guard let carried else { return release() }
        arrangement = DisplayArrangement(
            desk: carried.desk, arranged: positions,
            ours: (isSameSet ? last.ours : []) + (carried.isUntouched ? [positions.origins] : []), saved: known,
            kept: isSameSet ? last.kept : .forSession
        )
    }

    private func canRepair(_ arrangement: DisplayArrangement, saved: SavedArrangement?) -> Bool {
        arrangement.kept == .forSession || arrangement.kept == .permanently && saved?.hasModesOnScreen == true
    }

    private func isDisturbedTooOften() -> Bool {
        let now = now()
        disturbances.removeAll { $0.duration(to: now) >= Self.disturbanceMemory }
        disturbances.append(now)
        return disturbances.count > Self.toleratedDisturbances
    }

    private func goal(
        from desk: [DisplayPosition], on displays: [ConnectedDisplay], _ conditions: Conditions
    ) -> Goal {
        guard conditions.isWanted else { return Goal(positions: desk, status: .off) }
        guard !conditions.showsDisplaySettings else { return Goal(positions: desk, status: .displaySettingsOpen) }
        if let leftAlone { return Goal(positions: desk, status: leftAlone.status) }
        guard displays.count > 1 else { return Goal(positions: desk, status: .notNeeded) }
        if let refusal = refusal(displays, conditions) { return Goal(positions: desk, status: .refused(refusal)) }
        guard let staircase = staircase(for: desk, on: displays, conditions) else {
            return Goal(positions: desk, status: .notNeeded)
        }
        return Goal(positions: staircase, status: .arranged)
    }

    private func staircase(
        for desk: [DisplayPosition], on displays: [ConnectedDisplay], _ conditions: Conditions
    ) -> [DisplayPosition]? {
        displays.first(where: \.isMain)?.uuid.flatMap { main in
            DisplayStaircase.positions(
                for: desk, main: main, scrollingVertically: conditions.scrollingVertically
            )?.inOrder
        }
    }

    private func refusal(_ displays: [ConnectedDisplay], _ conditions: Conditions) -> Refusal? {
        if displays.contains(where: \.isMirrored) { return .mirroredDisplay }
        if !conditions.managesEveryDisplay { return .withheldDisplay }
        if !conditions.reachesEveryDisplay { return .unreachableDisplay }
        return nil
    }
}
