// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class DisplayArrangerTests: XCTestCase {
    @MainActor
    private final class Fixture {
        let system: FakeDisplays
        var conditions = DisplayArranger.Conditions()
        var isStopping = false
        var stopsAfterMove = false
        var desksWhenSettled: [CGRect] = []
        lazy var arranger = makeArranger()

        init(_ displays: [ConnectedDisplay] = [FakeDisplays.main, FakeDisplays.side]) {
            system = FakeDisplays(displays)
        }

        func makeArranger() -> DisplayArranger {
            let positioning = system.positioning
            return DisplayArranger(
                system: DisplayPositioning(connected: positioning.connected, move: { [weak self] origins in
                    let result = await positioning.move(origins)
                    await self?.finishMove()
                    return result
                }),
                conditions: { [unowned self] in isStopping ? nil : conditions },
                deskSettled: { [unowned self] in
                    desksWhenSettled.append(DisplayDesk.frame(of: FakeDisplays.side.id, actual: .zero, mainHeight: 0))
                }
            )
        }

        private func finishMove() {
            if stopsAfterMove { isStopping = true }
        }

        func settle(_ arranger: DisplayArranger? = nil) async {
            let arranger = arranger ?? self.arranger
            arranger.reconcile()
            await arranger.waitUntilSettled()
        }
    }

    private let main = FakeDisplays.main
    private let side = FakeDisplays.side
    private let corner = FakeDisplays.corner

    override func setUp() async throws {
        addTeardownBlock { DisplayDesk.publish([:]) }
    }

    private func deskFrame(of display: ConnectedDisplay) -> CGRect {
        DisplayDesk.frame(of: display.id, actual: display.frame, mainHeight: main.frame.height)
    }

    func testDisplaysThatShareAnEdgeGetArrangedAndTheDeskIsKept() async {
        let fixture = Fixture()

        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .arranged)
        XCTAssertEqual(fixture.system.displays.map(\.frame.origin), [main.frame.origin, corner])
        XCTAssertEqual(fixture.arranger.arrangement?.desk.map(\.frame), [main.frame, side.frame])
        XCTAssertEqual(
            deskFrame(of: side),
            CGRect(
                origin: CGPoint(x: side.frame.minX, y: main.frame.height - side.frame.maxY), size: side.frame.size
            )
        )
    }

    func testASettledArrangementIsLeftAlone() async {
        let fixture = Fixture()
        await fixture.settle()

        await fixture.settle()

        XCTAssertEqual(fixture.system.moves.count, 1)
        XCTAssertEqual(fixture.arranger.status, .arranged)
    }

    func testNothingMovesWithoutTheSwitchOrWithoutASharedEdge() async {
        let off = Fixture()
        off.conditions.isWanted = false
        await off.settle()
        XCTAssertEqual(off.arranger.status, .off)

        let corners = Fixture([main, side.moved(to: corner)])
        await corners.settle()
        XCTAssertEqual(corners.arranger.status, .notNeeded)

        let alone = Fixture([main])
        alone.conditions.warpsPointer = false
        await alone.settle()
        XCTAssertEqual(alone.arranger.status, .notNeeded)

        XCTAssertEqual([off, corners, alone].map(\.system.moves.count), [0, 0, 0])
    }

    func testEveryRefusalLeavesTheDisplaysAlone() async {
        typealias Change = @MainActor (Fixture) -> Void
        let mirrored = ConnectedDisplay(
            id: side.id, uuid: side.uuid, frame: side.frame, isMain: false, isMirrored: true
        )
        let nameless = ConnectedDisplay(id: side.id, uuid: nil, frame: side.frame, isMain: false, isMirrored: false)
        let twin = ConnectedDisplay(
            id: side.id, uuid: main.uuid, frame: side.frame, isMain: false, isMirrored: false
        )
        let changes: [(DisplayArranger.Refusal, Change)] = [
            (.mouseWarpOff, { $0.conditions.warpsPointer = false }),
            (.withheldDisplay, { $0.conditions.managesEveryDisplay = false }),
            (.unreachableDisplay, { $0.conditions.reachesEveryDisplay = false }),
            (.mirroredDisplay, { [main] in $0.system.displays = [main, mirrored] }),
            (.unidentifiedDisplay, { [main] in $0.system.displays = [main, nameless] }),
            (.unidentifiedDisplay, { [main] in $0.system.displays = [main, twin] })
        ]
        for (refusal, change) in changes {
            let fixture = Fixture()
            change(fixture)

            await fixture.settle()

            XCTAssertEqual(fixture.arranger.status, .refused(refusal))
            XCTAssertEqual(fixture.system.moves, [])
            XCTAssertEqual(deskFrame(of: side), side.frame)
        }
    }
}

extension DisplayArrangerTests {
    func testARefusalByMacOSKeepsTheDesk() async {
        let fixture = Fixture()
        fixture.system.result = .failure

        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .refused(.refusedByMacOS))
        XCTAssertEqual(fixture.system.displays, [main, side])
        XCTAssertNil(fixture.arranger.arrangement)
        XCTAssertEqual(deskFrame(of: side), side.frame)
    }

    func testAPositionMacOSAdjustedGoesBackToTheDesk() async {
        let fixture = Fixture()
        fixture.system.nextMoveMisses = CGPoint(x: 0, y: 1)

        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .refused(.movedElsewhere))
        XCTAssertEqual(fixture.system.displays, [main, side])
        XCTAssertNil(fixture.arranger.arrangement)

        let moves = fixture.system.moves
        await fixture.settle()

        XCTAssertEqual(fixture.system.moves, moves)
        XCTAssertEqual(fixture.arranger.status, .refused(.movedElsewhere))
    }

    func testAChangeMadeDuringARejectedMoveStays() async {
        let fixture = Fixture()
        let elsewhere = CGPoint(x: side.frame.minX, y: main.frame.minY)
        fixture.system.result = .failure
        fixture.system.changesDuringMove = [side.id: elsewhere]

        await fixture.settle()

        XCTAssertEqual(fixture.system.displays.last?.frame.origin, elsewhere)
        XCTAssertEqual(fixture.arranger.status, .changedElsewhere)

        fixture.system.result = .success
        fixture.system.changesDuringMove = [:]
        await fixture.settle()

        XCTAssertEqual(fixture.system.moves.count, 1)
        XCTAssertEqual(fixture.system.displays.last?.frame.origin, elsewhere)
    }

    func testAStaircaseMacOSUndoesAtOnceIsNotTriedAgain() async {
        let fixture = Fixture()
        fixture.system.nextMoveMisses = CGPoint(
            x: side.frame.minX - corner.x, y: side.frame.minY - corner.y
        )

        await fixture.settle()
        await fixture.settle()

        XCTAssertEqual(fixture.system.moves.count, 1)
        XCTAssertEqual(fixture.arranger.status, .refused(.movedElsewhere))
        XCTAssertEqual(fixture.system.displays, [main, side])
    }

    func testStoppingAfterAnAdjustedMoveLeavesTheDeskForLater() async {
        let fixture = Fixture()
        fixture.system.nextMoveMisses = CGPoint(x: 0, y: 1)
        fixture.stopsAfterMove = true

        await fixture.settle()

        XCTAssertEqual(fixture.system.moves.count, 1)
        XCTAssertEqual(fixture.arranger.arrangement?.desk.map(\.frame), [main.frame, side.frame])

        fixture.isStopping = false
        fixture.stopsAfterMove = false
        fixture.conditions.isWanted = false
        await fixture.settle()

        XCTAssertEqual(fixture.system.displays, [main, side])
        XCTAssertTrue(fixture.arranger.isIdle)
    }

    func testADeskMacOSRestoresElsewhereIsNotForgotten() async {
        let fixture = Fixture()
        await fixture.settle()
        fixture.system.nextMoveMisses = CGPoint(x: 0, y: 1)
        fixture.conditions.isWanted = false

        await fixture.settle()

        XCTAssertEqual(fixture.system.moves.count, 2)
        XCTAssertEqual(fixture.arranger.status, .refused(.movedElsewhere))
        XCTAssertEqual(fixture.arranger.arrangement?.desk.map(\.frame), [main.frame, side.frame])

        await fixture.settle()

        XCTAssertEqual(fixture.system.displays, [main, side])
        XCTAssertTrue(fixture.arranger.isIdle)
    }

    func testDisplaysThatCannotBeReadKeepTheDesk() async {
        let fixture = Fixture()
        await fixture.settle()
        let displays = fixture.system.displays
        fixture.conditions.isWanted = false
        fixture.system.result = .failure
        fixture.system.missesReadsAfterMove = true

        await fixture.settle()

        XCTAssertFalse(fixture.arranger.isIdle)
        XCTAssertEqual(fixture.arranger.arrangement?.desk.map(\.frame), [main.frame, side.frame])

        await fixture.settle()

        XCTAssertFalse(fixture.arranger.isIdle)
        XCTAssertEqual(fixture.arranger.arrangement?.arranged.map(\.frame), displays.map(\.frame))

        fixture.system.displays = []
        await fixture.settle()

        XCTAssertFalse(fixture.arranger.isIdle)

        fixture.system.displays = displays
        fixture.system.result = .success
        fixture.system.missesReadsAfterMove = false
        await fixture.settle()

        XCTAssertTrue(fixture.arranger.isIdle)
        XCTAssertEqual(fixture.system.displays, [main, side])
    }

    func testNothingIsDecidedWhileOmniWMStops() async {
        let fixture = Fixture()
        await fixture.settle()
        fixture.isStopping = true
        fixture.conditions.isWanted = false

        await fixture.settle()

        XCTAssertEqual(fixture.system.moves.count, 1)
        XCTAssertEqual(fixture.arranger.status, .arranged)

        fixture.isStopping = false
        await fixture.settle()

        XCTAssertEqual(fixture.system.displays, [main, side])
    }

    func testLosingAConditionPutsTheDeskBack() async {
        let changes: [@MainActor (Fixture) -> Void] = [
            { $0.conditions.isWanted = false },
            { $0.conditions.warpsPointer = false },
            { $0.conditions.reachesEveryDisplay = false }
        ]
        for change in changes {
            let fixture = Fixture()
            await fixture.settle()

            change(fixture)
            await fixture.settle()

            XCTAssertEqual(fixture.system.displays, [main, side])
            XCTAssertNil(fixture.arranger.arrangement)
            XCTAssertEqual(deskFrame(of: side), side.frame)
        }
    }

    func testStackedDisplaysGoBackWhenNoneScrollsUpAndDownAnymore() async throws {
        let above = side.moved(to: CGPoint(x: 0, y: -side.frame.height))
        let fixture = Fixture([main, above])
        fixture.conditions.scrollingVertically = try [XCTUnwrap(above.uuid)]
        await fixture.settle()
        XCTAssertEqual(fixture.system.displays.last?.frame.origin, corner)

        fixture.conditions.scrollingVertically = []
        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .notNeeded)
        XCTAssertEqual(fixture.system.displays, [main, above])
    }

    func testADeskMacOSWouldNotRestoreIsTriedAgain() async {
        let fixture = Fixture()
        await fixture.settle()
        fixture.system.result = .failure
        fixture.conditions.isWanted = false

        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .refused(.refusedByMacOS))
        XCTAssertFalse(fixture.arranger.isIdle)
        XCTAssertNotEqual(deskFrame(of: side), side.moved(to: corner).frame)

        fixture.system.result = .success
        await fixture.settle()

        XCTAssertEqual(fixture.system.displays, [main, side])
        XCTAssertTrue(fixture.arranger.isIdle)
    }

    func testTurningItOnAgainAfterAFailedRestoreKeepsTheRealDesk() async {
        let fixture = Fixture()
        await fixture.settle()
        fixture.system.result = .failure
        fixture.conditions.isWanted = false
        await fixture.settle()
        fixture.system.result = .success

        fixture.conditions.isWanted = true
        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .arranged)
        XCTAssertEqual(fixture.arranger.arrangement?.desk.map(\.frame), [main.frame, side.frame])
    }

    func testAChangeMadeElsewhereWinsUntilTurnedOffAndOnAgain() async {
        let fixture = Fixture()
        await fixture.settle()

        for offset in [CGFloat(1), 2] {
            fixture.system.place(side.id, at: CGPoint(x: side.frame.minX, y: side.frame.minY + offset))
            await fixture.settle()
            XCTAssertEqual(fixture.arranger.status, .changedElsewhere)
            XCTAssertEqual(fixture.desksWhenSettled.last, .zero)
            XCTAssertEqual(fixture.system.moves.count, 1)
            XCTAssertEqual(deskFrame(of: side), side.frame)
        }

        for isWanted in [false, true] {
            fixture.conditions.isWanted = isWanted
            await fixture.settle()
        }

        XCTAssertEqual(fixture.arranger.status, .arranged)
        XCTAssertEqual(fixture.system.displays.last?.frame.origin, corner)
        XCTAssertEqual(fixture.arranger.arrangement?.desk.last?.origin.y, side.frame.minY + 2)
    }

    func testAnotherSetOfDisplaysIsArrangedFromItsOwnDesk() async {
        let fixture = Fixture()
        await fixture.settle()
        let other = ConnectedDisplay(
            id: 3, uuid: "00000000-0000-0000-0000-00000000000C",
            frame: side.frame.offsetBy(dx: 0, dy: -side.frame.minY), isMain: false, isMirrored: false
        )

        fixture.system.displays = [main, other]
        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .arranged)
        XCTAssertEqual(fixture.arranger.arrangement?.desk.map(\.frame), [main.frame, other.frame])
        XCTAssertEqual(fixture.system.displays.last?.frame.origin, corner)
    }

    func testAStaircaseSomeoneBuiltByHandIsTheirDesk() async {
        let fixture = Fixture()
        await fixture.settle()
        fixture.conditions.isWanted = false
        await fixture.settle()
        fixture.system.place(side.id, at: corner)
        fixture.conditions.isWanted = true

        let relaunched = fixture.makeArranger()
        await fixture.settle(relaunched)
        XCTAssertEqual(relaunched.status, .notNeeded)

        fixture.conditions.isWanted = false
        await fixture.settle(relaunched)
        XCTAssertEqual(fixture.system.displays.last?.frame.origin, corner)
    }

    func testALaunchWhileMacOSStillPutsTheDisplaysBackArrangesThemAfterwards() async {
        let fixture = Fixture([main, side.moved(to: corner)])
        await fixture.settle()
        XCTAssertEqual(fixture.arranger.status, .notNeeded)

        fixture.system.displays = [main, side]
        await fixture.settle()

        XCTAssertEqual(fixture.arranger.status, .arranged)
        XCTAssertEqual(fixture.arranger.arrangement?.desk.map(\.frame), [main.frame, side.frame])
    }

    func testStartWaitsForOnePassAndNoLonger() async {
        let fixture = Fixture()
        var starts = 0

        XCTAssertFalse(fixture.arranger.isSettled { starts += 1 })
        XCTAssertFalse(fixture.arranger.isSettled { starts += 1 })
        XCTAssertEqual(starts, 0)
        await fixture.arranger.waitUntilSettled()

        XCTAssertEqual(starts, 1)
        XCTAssertEqual(fixture.desksWhenSettled.count, 1)
        XCTAssertEqual(fixture.arranger.status, .arranged)
    }

    func testStartDoesNotWaitWithTheSwitchOff() {
        let fixture = Fixture()
        fixture.conditions.isWanted = false

        XCTAssertTrue(fixture.arranger.isSettled { XCTFail("nothing to wait for") })
    }

    func testAChangeDuringAPassGetsItsOwnPass() async {
        let fixture = Fixture()

        fixture.arranger.reconcile()
        fixture.conditions.isWanted = false
        fixture.arranger.reconcile()
        await fixture.arranger.waitUntilSettled()

        XCTAssertEqual(fixture.arranger.status, .off)
        XCTAssertEqual(fixture.system.displays, [main, side])
    }
}
