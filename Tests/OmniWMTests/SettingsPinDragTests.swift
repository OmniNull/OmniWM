// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class SettingsPinDragTests: XCTestCase {
    private let first = SettingsPin(.focusFollowsMouse)
    private let second = SettingsPin(.startAtLogin)
    private let card = SettingsPin(.control(.loop), on: OutputId(name: "Desk"))

    private var grid: CGRect {
        let spacing = SettingsGrid.spacing
        let columns: CGFloat = 2
        let rows: CGFloat = 3
        let width = columns * SettingsGrid.narrowestColumn + (columns - 1) * spacing
        let height = rows * SettingsPinnedView.rowHeight + (rows - 1) * spacing
        return CGRect(x: spacing, y: spacing, width: width, height: height)
    }

    private func slot(_ column: Int, row: Int = 0) -> CGRect {
        SettingsGrid.frame(
            of: .init(
                row: row, column: column * SettingsGrid.blockColumns, span: SettingsPin.Size.mini.span
            ),
            in: grid.width, rowHeight: SettingsPinnedView.rowHeight
        )
        .offsetBy(dx: grid.minX, dy: grid.minY)
    }

    private func pins(_ initial: [SettingsPin]) -> SettingsPins {
        let directory = TestTemporaryDirectory.makeProcessScoped(prefix: "SettingsPinDrag")
        let state = RuntimeStateStore(directory: directory, deferSaves: false)
        state.settingsPins = SavedSettingsPins(initial)
        return SettingsPins(state: state, layout: .niri, undo: SettingsUndo())
    }

    private func lift(_ pin: SettingsPin, from source: CGRect? = nil, in pins: SettingsPins) -> SettingsPinDrag {
        let drag = SettingsPinDrag()
        drag.layout(grid)
        drag.resize(CGSize(width: grid.maxX, height: grid.maxY))
        let frame = source ?? slot(0)
        drag.begin(pin, among: pins.pins, at: CGPoint(x: frame.midX, y: frame.midY), card: source)
        return drag
    }

    func testTheDropMatchesThePreviewAndUndoesInOneStep() {
        let before = [first, second]
        let pins = pins(before)
        let drag = lift(card, from: slot(0, row: 2), in: pins)
        let place = CGPoint(x: slot(1).midX, y: slot(1).midY)
        drag.update(place)
        XCTAssertEqual(drag.arranged(before), [first, card, second])
        XCTAssertEqual(pins.pins, before)
        XCTAssertNil(pins.undo.name)
        drag.finish(at: place, in: pins)
        XCTAssertEqual(pins.pins, [first, card, second])
        XCTAssertEqual(pins.lastAdded, card.id)
        pins.undo.undo()
        XCTAssertEqual(pins.pins, before)
        XCTAssertNil(pins.undo.name)
    }

    func testMovingAnExistingPinDoesNotAddACopy() {
        let pins = pins([first, second])
        let drag = lift(first, in: pins)
        let place = CGPoint(x: slot(1).midX, y: slot(1).midY)
        drag.finish(at: place, in: pins)
        XCTAssertEqual(pins.pins, [second, first])
        XCTAssertNil(pins.lastAdded)
        pins.undo.undo()
        XCTAssertEqual(pins.pins, [first, second])
        XCTAssertNil(pins.undo.name)
    }

    func testABlockPutBackWhereItWasChangesNothing() {
        for layout in [LayoutType.niri, .dwindle] {
            let first = SettingsBlock.first(layout: layout)
            let pins = pins(first)
            let width = 4 * SettingsGrid.narrowestColumn + 3 * SettingsGrid.spacing
            let slots = SettingsGrid.slots(spans: first.map(\.size.span), columns: SettingsGrid.columnCount(in: width))
            for (pin, slot) in zip(first, slots) {
                let frame = SettingsGrid.frame(of: slot, in: width, rowHeight: SettingsPinnedView.rowHeight)
                let drag = SettingsPinDrag()
                let board = CGSize(width: width, height: frame.maxY)
                drag.resize(board)
                drag.layout(CGRect(origin: .zero, size: board))
                let place = CGPoint(x: frame.midX, y: frame.midY)
                drag.begin(pin, among: first, at: place, card: nil)
                XCTAssertEqual(drag.arranged(first), first)
                for (other, away) in zip(first, slots) where other != pin {
                    let slot = SettingsGrid.frame(of: away, in: width, rowHeight: SettingsPinnedView.rowHeight)
                    drag.update(CGPoint(x: slot.midX, y: slot.midY))
                    drag.update(place)
                    XCTAssertEqual(drag.arranged(first), first)
                }
                drag.finish(at: place, in: pins)
                XCTAssertEqual(pins.pins, first)
                XCTAssertNil(pins.undo.name)
            }
        }
    }

    func testEscapeAndOutsideReleaseLeaveBothSourcesUnchanged() {
        let before = [first, second]
        let pins = pins(before)
        let inside = CGPoint(x: slot(1).midX, y: slot(1).midY)
        let outside = CGPoint(x: -SettingsGrid.spacing, y: inside.y)
        for adding in [true, false] {
            for escape in [true, false] {
                let drag = lift(adding ? card : first, from: adding ? slot(0, row: 2) : nil, in: pins)
                drag.update(inside)
                XCTAssertNotEqual(drag.arranged(before), before)
                if escape {
                    drag.cancel()
                    drag.update(inside)
                    XCTAssertTrue(drag.cancelled)
                    XCTAssertEqual(drag.arranged(before), before)
                }
                drag.finish(at: escape ? inside : outside, in: pins)
                XCTAssertNil(drag.lift)
                XCTAssertEqual(pins.pins, before)
                XCTAssertNil(pins.lastAdded)
                XCTAssertNil(pins.undo.name)
            }
        }
    }

    func testScrollRetargetsWhileThePointerStaysStill() {
        let pins = pins([first, second, SettingsPin(.movement), SettingsPin(.border)])
        let drag = lift(card, from: slot(0, row: 2), in: pins)
        let pointer = CGPoint(x: slot(0).midX, y: slot(0).midY)
        drag.update(pointer)
        XCTAssertEqual(drag.arranged(pins.pins).first, card)
        let rowStride = slot(0, row: 1).minY - slot(0).minY
        drag.layout(grid.offsetBy(dx: 0, dy: -rowStride))
        XCTAssertEqual(drag.center, pointer)
        XCTAssertEqual(drag.arranged(pins.pins).prefix(3), [first, second, card])
    }

    func testScrollingStopsOutsideAtBothEndsAndOnEscape() {
        let pins = pins([first, second])
        let drag = lift(first, in: pins)
        let limit = grid.height
        let top = CGPoint(x: grid.midX, y: 0)
        let bottom = CGPoint(x: grid.midX, y: grid.maxY - SettingsGrid.spacing)
        drag.scrolled(to: 0, limit: limit)
        drag.update(top)
        XCTAssertFalse(drag.scrolling)
        drag.update(bottom)
        XCTAssertTrue(drag.scrolling)
        drag.update(CGPoint(x: bottom.x, y: grid.maxY + SettingsGrid.spacing))
        XCTAssertFalse(drag.scrolling)
        drag.update(bottom)
        drag.scrolled(to: limit, limit: limit)
        XCTAssertFalse(drag.scrolling)
        drag.update(top)
        XCTAssertTrue(drag.scrolling)
        drag.update(CGPoint(x: grid.midX, y: grid.midY))
        XCTAssertFalse(drag.scrolling)
        drag.update(top)
        drag.cancel()
        XCTAssertFalse(drag.scrolling)
        XCTAssertEqual(drag.returnOffset, 0)
    }

    func testALargerWindowStopsTheScrollingThePointerIsNoLongerNear() {
        let pins = pins([first, second])
        let drag = lift(first, in: pins)
        drag.scrolled(to: 0, limit: grid.height)
        drag.update(CGPoint(x: grid.midX, y: grid.maxY - SettingsGrid.spacing))
        XCTAssertTrue(drag.scrolling)
        drag.resize(CGSize(width: grid.maxX, height: 2 * grid.maxY))
        XCTAssertFalse(drag.scrolling)
        drag.resize(CGSize(width: grid.maxX, height: grid.maxY))
        XCTAssertTrue(drag.scrolling)
    }

    func testACancelledCardFliesBackAndANarrowerBoardEndsTheDrag() {
        let pins = pins([first, second])
        let source = slot(0, row: 2)
        let drag = lift(card, from: source, in: pins)
        drag.update(CGPoint(x: slot(1).midX, y: slot(1).midY))
        drag.cancel()
        XCTAssertNil(drag.lift)
        XCTAssertEqual(drag.center, CGPoint(x: source.midX, y: source.midY))
        let other = lift(first, in: pins)
        other.layout(grid.insetBy(dx: SettingsGrid.spacing, dy: 0))
        XCTAssertNil(other.held)
        XCTAssertNil(other.landing)
        XCTAssertTrue(other.cancelled)
        XCTAssertEqual(pins.pins, [first, second])
    }

    func testLiftingByTheBadgeKeepsTheGrabPoint() {
        let pins = pins([first, second])
        let drag = SettingsPinDrag()
        drag.layout(grid)
        drag.resize(CGSize(width: grid.maxX, height: grid.maxY))
        let source = slot(0, row: 2)
        let target = slot(1)
        let start = CGPoint(x: source.maxX, y: source.minY)
        drag.begin(card, among: pins.pins, at: start, card: source)
        drag.update(CGPoint(x: target.maxX, y: target.minY))
        XCTAssertEqual(drag.center, CGPoint(x: target.midX, y: target.midY))
        XCTAssertEqual(drag.arranged(pins.pins), [first, card, second])
    }

    func testEmptyBoardAndRepeatedDisplayPin() {
        let pins = pins([])
        let drag = lift(card, from: slot(0, row: 2), in: pins)
        drag.finish(at: CGPoint(x: slot(0).midX, y: slot(0).midY), in: pins)
        XCTAssertEqual(pins.pins, [card])
        pins.insert(SettingsPin(card.block, on: card.display), before: card.id)
        XCTAssertEqual(pins.pins, [card])
        pins.undo.undo()
        XCTAssertEqual(pins.pins, [])
    }
}
