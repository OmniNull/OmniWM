// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import Synchronization
import XCTest

private enum Step: CaseIterable {
    case switchedOffOrOn
    case displayClaimedOrReturned
    case movedBySomeoneElse
    case displaySwapped
    case stoppedOrStarted
    case nextReadFails
    case nextMoveIsAdjusted
    case nextMoveIsUndone
    case nextMoveIsRejected
    case nextMoveIsRejectedForSomeoneElse
    case nextMoveMeetsASwap
    case nextMoveMeetsAStop
    case readAfterNextMoveFails
}

private final class ModelDisplays: Sendable {
    typealias Origins = [CGDirectDisplayID: CGPoint]

    struct State {
        var displays = [FakeDisplays.main, FakeDisplays.side]
        var desk = [FakeDisplays.main, FakeDisplays.side]
        var conditions = DisplayArranger.Conditions()
        var moves = 0
        var isStopping = false
        var isReadable = true
        var isArranged = false
        var othersDecided = false
        var outcome: Step?
        var meetsAStop = false
        var losesTheRead = false
        var violations: [String] = []

        var staircase: Origins {
            let steps = DisplayStaircase.positions(
                for: desk.map {
                    DisplayPosition(displayUUID: $0.uuid ?? "", origin: $0.frame.origin, size: $0.frame.size)
                },
                main: FakeDisplays.main.uuid ?? "", scrollingVertically: []
            )
            return Dictionary(uniqueKeysWithValues: desk.map { display in
                (display.id, steps?.first { $0.displayUUID == display.uuid }?.origin ?? display.frame.origin)
            })
        }

        mutating func othersMoveTheDisplay() {
            let last = desk[1]
            othersPlace(last.moved(to: CGPoint(x: last.frame.minX, y: last.frame.minY - 2)))
            if isArranged { othersDecided = true }
            isArranged = false
        }

        mutating func swapTheDisplay() {
            othersPlace(desk[1].id == ModelDisplays.spare.id ? FakeDisplays.side : ModelDisplays.spare)
            isArranged = false
            othersDecided = false
        }

        private mutating func othersPlace(_ display: ConnectedDisplay) {
            desk = [FakeDisplays.main, display]
            displays = desk
        }

        mutating func move(to origins: Origins) -> CGError {
            moves += 1
            let arranges = origins == staircase
            checkMove(to: origins, arranges: arranges)
            defer {
                if meetsAStop { isStopping = true }
                if losesTheRead { isReadable = false }
                (outcome, meetsAStop, losesTheRead) = (nil, false, false)
            }
            switch outcome {
            case .nextMoveIsRejected:
                return .failure
            case .nextMoveIsRejectedForSomeoneElse:
                othersMoveTheDisplay()
                if arranges { othersDecided = true }
                return .failure
            case .nextMoveMeetsASwap:
                swapTheDisplay()
            case .nextMoveIsUndone:
                if arranges { othersDecided = true }
            case .nextMoveIsAdjusted:
                place(origins, missing: 1)
                if losesTheRead { desk = displays }
                if arranges { othersDecided = true }
            default:
                place(origins, missing: 0)
            }
            return .success
        }

        private mutating func checkMove(to origins: Origins, arranges: Bool) {
            if isStopping { violations.append("moved while stopping") }
            if origins == ModelDisplays.origins(of: displays) { violations.append("moved without need") }
            if arranges, othersDecided { violations.append("arranged again after others decided") }
            if !arranges,
               origins != ModelDisplays.origins(of: desk) { violations.append("moved for a desk that is gone") }
        }

        private mutating func place(_ origins: Origins, missing miss: CGFloat) {
            displays = displays.map { display in
                guard let origin = origins[display.id], !display.isMain else { return display }
                return display.moved(to: CGPoint(x: origin.x, y: origin.y + miss))
            }
        }
    }

    static let spare = ConnectedDisplay(
        id: 3, uuid: "00000000-0000-0000-0000-00000000000C", frame: FakeDisplays.side.frame,
        isMain: false, isMirrored: false
    )

    let state = Mutex(State())

    static func origins(of displays: [ConnectedDisplay]) -> Origins {
        Dictionary(uniqueKeysWithValues: displays.map { ($0.id, $0.frame.origin) })
    }

    var positioning: DisplayPositioning {
        DisplayPositioning(
            connected: {
                self.state.withLock { state in
                    defer { state.isReadable = true }
                    return state.isReadable ? state.displays : []
                }
            },
            saved: { _ in nil },
            move: { origins, _ in self.state.withLock { $0.move(to: origins) } }
        )
    }

    func take(_ step: Step) {
        state.withLock { state in
            switch step {
            case .switchedOffOrOn: state.conditions.isWanted.toggle()
            case .displayClaimedOrReturned: state.conditions.managesEveryDisplay.toggle()
            case .movedBySomeoneElse: state.othersMoveTheDisplay()
            case .displaySwapped: state.swapTheDisplay()
            case .stoppedOrStarted: state.isStopping.toggle()
            case .nextReadFails: state.isReadable = false
            case .nextMoveMeetsAStop: state.meetsAStop = true
            case .readAfterNextMoveFails: state.losesTheRead = true
            default: state.outcome = step
            }
        }
    }
}

@MainActor
private final class ModelRun {
    private static let movesPerEvent = 2

    private let model = ModelDisplays()
    private let arranger: DisplayArranger
    private var problems: [String] = []

    init(startsOn: Bool) {
        let model = model
        model.state.withLock { $0.conditions.isWanted = startsOn }
        arranger = DisplayArranger(
            system: model.positioning,
            conditions: { model.state.withLock { $0.isStopping ? nil : $0.conditions } },
            deskSettled: {}
        )
    }

    func play(_ sequence: [Step]) async -> [String] {
        await event()
        for step in sequence {
            model.take(step)
            await event()
        }
        model.state.withLock { state in
            (state.isStopping, state.isReadable) = (false, true)
            (state.outcome, state.meetsAStop, state.losesTheRead) = (nil, false, false)
        }
        await event()
        await checkSwitchingOff()
        await checkSwitchingOn()
        return problems + model.state.withLock(\.violations)
    }

    private func event() async {
        let (before, canSee, conditions) = model.state.withLock { state in
            if !state.isStopping {
                if !state.conditions.isWanted { state.othersDecided = false }
                if !state.conditions.isWanted || !state.conditions.managesEveryDisplay { state.isArranged = false }
            }
            return (state.moves, !state.isStopping && state.isReadable, state.conditions)
        }
        arranger.reconcile()
        await arranger.waitUntilSettled()
        model.state.withLock { state in
            if state.moves - before > Self.movesPerEvent { problems.append("kept moving") }
            guard canSee else { return }
            state.isArranged = conditions.isWanted && conditions.managesEveryDisplay
                && ModelDisplays.origins(of: state.displays) == state.staircase
        }
    }

    private func checkSwitchingOff() async {
        model.state.withLock { $0.conditions = .init(isWanted: false) }
        await event()
        if model.state
            .withLock({ $0.displays != $0.desk }) { problems.append("switched off, but the desk is not back") }
        if !arranger.isIdle { problems.append("switched off, but not finished") }
    }

    private func checkSwitchingOn() async {
        model.state.withLock { $0.conditions = .init() }
        await event()
        let (displays, desk, staircase) = model.state.withLock {
            (ModelDisplays.origins(of: $0.displays), $0.desk, $0.staircase)
        }
        if displays != staircase { problems.append("switched on, but not arranged") }
        let expectedDesk = staircase == ModelDisplays.origins(of: desk) ? nil : desk.map(\.frame.origin)
        if arranger.arrangement?.desk.map(\.frame.origin) != expectedDesk {
            problems.append("arranged from the wrong desk")
        }
    }
}

@MainActor
final class DisplayArrangerModelTests: XCTestCase {
    private static let stepsPerSequence = 3

    override func setUp() async throws {
        addTeardownBlock { DisplayDesk.publish([:]) }
    }

    func testWhateverHappensTheDeskIsWhatOthersLeftAndNothingElseIsMoved() async {
        var sequences: [[Step]] = [[]]
        for _ in 0 ..< Self.stepsPerSequence {
            sequences = sequences.flatMap { sequence in Step.allCases.map { sequence + [$0] } }
        }
        for startsOn in [true, false] {
            for sequence in sequences {
                let problems = await ModelRun(startsOn: startsOn).play(sequence)
                XCTAssertEqual(problems, [], "\(startsOn ? "on" : "off"), then \(sequence)")
                if !problems.isEmpty { return }
            }
        }
    }
}
