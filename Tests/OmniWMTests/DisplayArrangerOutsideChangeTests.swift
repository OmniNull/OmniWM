// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class DisplayArrangerOutsideChangeTests: XCTestCase {
    private let main = FakeDisplays.main
    private let side = FakeDisplays.side
    private let third = FakeDisplays.third
    private let corner = FakeDisplays.corner

    override func setUp() async throws {
        addTeardownBlock { DisplayDesk.publish([:]) }
    }

    func testAnAppThatInsistsOnTheDeskWins() async {
        let fixture = DisplayArrangerFixture()
        await fixture.settle()

        for _ in 0 ..< DisplayArranger.toleratedDisturbances * 2 {
            fixture.instant += DisplayArranger.disturbanceMemory / DisplayArranger.toleratedDisturbances
            fixture.system.displays = [main, side]
            await fixture.settle()
            XCTAssertEqual(fixture.arranger.status, .arranged)
        }
        let moves = fixture.system.moves.count
        fixture.system.displays = [main, side]
        await fixture.settle()
        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .changedElsewhere)
        XCTAssertEqual(fixture.system.displays, [main, side])
        XCTAssertEqual(fixture.system.moves.count, moves)
    }

    func testResumeArrangesAgainAfterStandingBack() async {
        let fixture = DisplayArrangerFixture()
        await fixture.settle()
        let elsewhere = CGPoint(x: side.frame.minX, y: main.frame.minY)
        fixture.system.place(side.id, at: elsewhere)
        await fixture.settle()
        XCTAssertEqual(fixture.arranger.status, .changedElsewhere)

        fixture.arranger.resume()
        await fixture.arranger.waitUntilSettled()

        XCTAssertEqual(fixture.arranger.status, .arranged)
        XCTAssertEqual(fixture.arranger.arrangement?.desk.map(\.frame), [main.frame, side.moved(to: elsewhere).frame])
    }

    func testAStaircaseSavedByAnotherAppIsReplacedByTheDeskUntilThatHappensTooOften() async {
        let fixture = DisplayArrangerFixture()
        fixture.system.saveWhatIsOnScreen()
        await fixture.settle()

        for repairs in 1 ... DisplayArranger.toleratedDisturbances {
            fixture.system.saveWhatIsOnScreen()
            await fixture.settle()

            XCTAssertEqual(fixture.system.options.suffix(2), [.permanently, .forAppOnly])
            XCTAssertEqual(fixture.system.options.count, 1 + repairs * 2)
            XCTAssertEqual(
                fixture.system.moves.suffix(2).first,
                [main.id: main.frame.origin, side.id: side.frame.origin]
            )
            XCTAssertEqual(fixture.arranger.status, .arranged)
        }
        let options = fixture.system.options
        fixture.system.saveWhatIsOnScreen()
        await fixture.settle()
        await fixture.settle()

        XCTAssertEqual(fixture.system.options, options + [.permanently])
        XCTAssertEqual(fixture.arranger.status, .changedElsewhere)
        XCTAssertEqual(fixture.system.displays, [main, side])
    }

    func testAStaircaseTheUserHadSavedIsNeverReplaced() async {
        let fixture = DisplayArrangerFixture([main, side.moved(to: corner)])
        fixture.system.saveWhatIsOnScreen()
        fixture.system.displays = [main, side]

        await fixture.settle()
        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .arranged)
        XCTAssertEqual(fixture.system.options, [.forAppOnly])
    }

    func testAStaircaseIsNeverReplacedWithoutKnowingWhatWasSavedBefore() async {
        let fixture = DisplayArrangerFixture()
        fixture.system.makeSavedUnreadable()
        await fixture.settle()

        fixture.system.saveWhatIsOnScreen()
        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .arranged)
        XCTAssertEqual(fixture.system.options, [.forAppOnly])
    }

    func testARepairWaitsUntilNoTemporaryModeIsOnScreen() async {
        let fixture = DisplayArrangerFixture()
        await fixture.settle()

        fixture.system.saveWhatIsOnScreen()
        fixture.system.hasSavedModes = false
        await fixture.settle()
        XCTAssertEqual(fixture.system.options, [.forAppOnly])

        fixture.system.hasSavedModes = true
        await fixture.settle()
        XCTAssertEqual(fixture.system.options, [.forAppOnly, .permanently, .forAppOnly])
        XCTAssertEqual(fixture.arranger.arrangement?.desk.map(\.frame), [main.frame, side.frame])
    }

    func testASetTheUserArrangedCornerToCornerIsTheirDesk() async {
        let fixture = DisplayArrangerFixture()
        await fixture.settle()
        fixture.system.displays.append(third)
        fixture.system.saveWhatIsOnScreen()

        await fixture.settle()

        XCTAssertEqual(
            fixture.arranger.arrangement?.desk.map(\.frame), [main.frame, side.moved(to: corner).frame, third.frame]
        )
        XCTAssertEqual(fixture.system.options, [.forAppOnly, .forAppOnly])
    }

    func testADisplaySomeoneElseMovedIsNeverWrittenToMacOSsSettings() async {
        let fixture = DisplayArrangerFixture([main, side, third])
        await fixture.settle()
        XCTAssertEqual(fixture.arranger.status, .arranged)

        fixture.system.place(side.id, at: CGPoint(x: side.frame.minX, y: main.frame.minY))
        fixture.system.saveWhatIsOnScreen()
        await fixture.settle()
        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .changedElsewhere)
        XCTAssertEqual(fixture.system.options, [.forAppOnly, .forAppOnly])
        XCTAssertEqual(
            fixture.system.displays.map(\.frame.origin),
            [main.frame.origin, CGPoint(x: side.frame.minX, y: main.frame.minY), third.frame.origin]
        )
    }

    func testQuittingLeavesTheDeskSavedAndMovesNothingWithoutNeed() async {
        let fixture = DisplayArrangerFixture()
        await fixture.settle()
        await fixture.arranger.leaveTheDeskSaved()
        XCTAssertEqual(fixture.system.options, [.forAppOnly])

        fixture.system.saveWhatIsOnScreen()
        await fixture.arranger.leaveTheDeskSaved()

        XCTAssertEqual(fixture.system.options, [.forAppOnly, .permanently])
        XCTAssertEqual(fixture.system.displays, [main, side])
    }

    func testARepairMacOSRefusesIsTriedAgain() async {
        let fixture = DisplayArrangerFixture()
        fixture.system.saveWhatIsOnScreen()
        await fixture.settle()
        fixture.system.saveWhatIsOnScreen()
        fixture.system.result = .failure

        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .refused(.refusedByMacOS))
        XCTAssertEqual(fixture.system.options, [.forAppOnly, .permanently])

        fixture.system.result = .success
        await fixture.settle()

        XCTAssertEqual(fixture.system.options, [.forAppOnly, .permanently, .permanently, .forAppOnly])
        XCTAssertEqual(fixture.arranger.status, .arranged)
        XCTAssertEqual(fixture.arranger.arrangement?.desk.map(\.frame), [main.frame, side.frame])
    }

    func testAWaitingRepairIsDroppedWhenSomeoneElseSavesTheirOwnArrangement() async {
        let fixture = DisplayArrangerFixture([main, side, third])
        await fixture.settle()
        fixture.system.saveWhatIsOnScreen()
        fixture.system.result = .failure
        await fixture.settle()
        XCTAssertEqual(fixture.system.options, [.forAppOnly, .permanently])

        fixture.system.result = .success
        fixture.system.place(side.id, at: CGPoint(x: side.frame.minX, y: main.frame.minY))
        fixture.system.saveWhatIsOnScreen()
        await fixture.settle()

        XCTAssertEqual(fixture.system.options, [.forAppOnly, .permanently, .forAppOnly])
    }

    func testAMoveThatCouldNotBeCheckedStillLeavesTheDeskSaved() async {
        let fixture = DisplayArrangerFixture()
        fixture.system.missesReadsAfterMove = true
        await fixture.settle()
        XCTAssertNil(fixture.arranger.arrangement)
        XCTAssertTrue(fixture.system.isSavedWatched)

        fixture.system.missesReadsAfterMove = false
        fixture.system.saveWhatIsOnScreen()
        await fixture.arranger.leaveTheDeskSaved()

        XCTAssertEqual(fixture.system.options, [.forAppOnly, .permanently])
        XCTAssertEqual(fixture.system.displays, [main, side])
    }

    func testMacOSsSettingsAreWatchedOnlyWhileDisplaysAreArranged() async {
        let fixture = DisplayArrangerFixture()
        XCTAssertFalse(fixture.system.isSavedWatched)

        await fixture.settle()
        XCTAssertTrue(fixture.system.isSavedWatched)

        fixture.conditions.isWanted = false
        await fixture.settle()
        XCTAssertFalse(fixture.system.isSavedWatched)
    }

    func testADisplayNewToMacOSNeverChangesItsSettings() async {
        let fixture = DisplayArrangerFixture()
        await fixture.settle()

        fixture.system.displays.append(third)
        await fixture.settle()

        XCTAssertEqual(fixture.system.options, [.forAppOnly, .forSession, .forAppOnly])
        XCTAssertEqual(
            fixture.system.moves[1],
            [main.id: main.frame.origin, side.id: side.frame.origin, third.id: third.frame.origin]
        )
        XCTAssertEqual(fixture.arranger.arrangement?.desk.map(\.frame), [main.frame, side.frame, third.frame])
    }

    func testADeskMacOSHasToAdjustForANewDisplayIsTheDesk() async {
        let fixture = DisplayArrangerFixture()
        await fixture.settle()
        fixture.system.displays.append(third)
        fixture.system.nextMoveMisses = CGPoint(x: 0, y: 1)

        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .arranged)
        XCTAssertEqual(
            fixture.arranger.arrangement?.desk.map(\.frame),
            [main.frame, side.frame.offsetBy(dx: 0, dy: 1), third.frame.offsetBy(dx: 0, dy: 1)]
        )
    }
}
