// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class WindowSwitcherLayoutTests: XCTestCase {
    private typealias Layout = WindowSwitcherLayout
    private let laptop = CGSize(width: 1512, height: 945)
    private let narrow = CGSize(width: 640, height: 480)

    private func layout(
        _ count: Int, on screen: CGSize, look: WindowSwitcherLook = .picture, hasPictures: Bool = true,
        showsFooter: Bool = true
    ) -> Layout {
        Layout(look: look, count: count, screen: screen, hasPictures: hasPictures, showsFooter: showsFooter)
    }

    private var usualColumns: Int {
        guard case let .grid(columns) = Layout.shape(of: .picture, hasPictures: true).arrangement else { return 0 }
        return columns
    }

    private func pitch(_ layout: Layout) -> CGSize {
        CGSize(
            width: layout.tile.width + layout.shape.spacing.width,
            height: layout.tile.height + layout.shape.spacing.height
        )
    }

    func testUpToFiveWindowsStandInOneRowAndMoreStartANewOne() {
        let usual = usualColumns
        for count in 1 ... usual {
            XCTAssertEqual(layout(count, on: laptop).columns, count)
        }
        let two = layout(usual + 1, on: laptop)
        XCTAssertEqual(two.columns, usual)
        XCTAssertEqual(two.frame(at: usual).minX, two.frame(at: 0).minX)
        XCTAssertEqual(two.frame(at: usual).minY, pitch(two).height)
    }

    func testTheStripIsOneRowAtTheBottomThatScrollsSideways() {
        let screen = CGRect(origin: CGPoint(x: 100, y: 50), size: laptop)
        for count in [1, 10, 60] {
            let layout = layout(count, on: screen.size, look: .place)
            XCTAssertEqual(layout.columns, count)
            XCTAssertEqual(layout.content.height, layout.tile.height)
            XCTAssertEqual(layout.content.width, CGFloat(count) * pitch(layout).width - layout.shape.spacing.width)
            XCTAssertEqual(layout.origin(on: screen).y, screen.minY + Layout.stripMargin)
            XCTAssertEqual(layout.viewport.midX, layout.size.width / 2)
        }
        XCTAssertGreaterThan(
            layout(60, on: laptop, look: .place).content.width, layout(60, on: laptop, look: .place).viewport.width
        )
        let centered = layout(10, on: screen.size).origin(on: screen)
        XCTAssertEqual(centered.y, (screen.midY - layout(10, on: screen.size).size.height / 2).rounded())
    }

    func testNamesFitANarrowDisplay() {
        for hasPictures in [true, false] {
            let layout = layout(4, on: narrow, look: .name, hasPictures: hasPictures)
            XCTAssertLessThanOrEqual(layout.frame(at: 0).maxX, layout.viewport.width)
            XCTAssertLessThanOrEqual(layout.viewport.maxX, layout.size.width - layout.shape.margin)
        }
    }

    func testMoreColumnsComeOnlyWhenTheRowsDoNotFit() {
        let wide = CGSize(width: 2560, height: 1440)
        let usual = usualColumns
        XCTAssertEqual(layout(20, on: wide).columns, usual)
        let many = layout(60, on: wide)
        XCTAssertGreaterThan(many.columns, usual)
        XCTAssertEqual(many.content.height, many.viewport.height)
        let less = many.columns - 1
        let rows = CGFloat((60 + less - 1) / less)
        XCTAssertGreaterThan(
            rows * pitch(many).height - many.shape.spacing.height + many.shape.header + many.shape.footer,
            wide.height - 2 * Layout.screenMargin
        )
    }

    func testNamesStandBelowEachOtherOnEveryScreen() {
        for screen in [laptop, CGSize(width: 5120, height: 1440)] {
            for count in [1, 10, 60] {
                let layout = layout(count, on: screen, look: .name)
                XCTAssertEqual(layout.columns, 1)
                XCTAssertEqual(layout.frame(at: count - 1).minY, CGFloat(count - 1) * pitch(layout).height)
            }
        }
    }

    func testThePanelAlwaysFitsTheScreenAndScrollsWhatDoesNot() {
        for screen in [laptop, narrow, CGSize(width: 1024, height: 640), CGSize(width: 900, height: 1440)] {
            for count in [0, 1, 7, 60] {
                for (look, hasPictures) in WindowSwitcherLook.allCases.flatMap({ [($0, true), ($0, false)] }) {
                    let layout = layout(count, on: screen, look: look, hasPictures: hasPictures)
                    XCTAssertLessThanOrEqual(layout.size.width, screen.width - 2 * Layout.screenMargin)
                    XCTAssertLessThanOrEqual(layout.size.height, screen.height - 2 * Layout.screenMargin)
                    XCTAssertLessThanOrEqual(layout.viewport.maxX, layout.size.width)
                    XCTAssertGreaterThanOrEqual(layout.viewport.minX, 0)
                    XCTAssertLessThanOrEqual(layout.viewport.height, layout.content.height)
                }
            }
        }
    }

    func testWindowsNeverOverlapAndStayInsideTheContent() {
        for look in WindowSwitcherLook.allCases {
            let layout = layout(23, on: laptop, look: look)
            let content = CGRect(origin: .zero, size: layout.content)
            let frames = (0 ..< layout.count).map(layout.frame)
            for (index, frame) in frames.enumerated() {
                XCTAssertTrue(content.contains(frame))
                XCTAssertTrue(frames[(index + 1)...].allSatisfy { !$0.intersects(frame) })
            }
        }
    }

    func testAPointFindsTheWindowUnderItAndNothingInTheGaps() {
        for look in WindowSwitcherLook.allCases {
            let layout = layout(7, on: laptop, look: look)
            let spacing = layout.shape.spacing
            for index in 0 ..< layout.count {
                let frame = layout.frame(at: index)
                XCTAssertEqual(layout.index(at: CGPoint(x: frame.midX, y: frame.midY)), index)
                XCTAssertNil(layout.index(at: CGPoint(x: frame.midX, y: frame.maxY + spacing.height / 2)))
                if spacing.width > 0 {
                    XCTAssertNil(layout.index(at: CGPoint(x: frame.maxX + spacing.width / 2, y: frame.midY)))
                }
            }
            let next = layout.frame(at: layout.count)
            XCTAssertNil(layout.index(at: CGPoint(x: next.midX, y: next.midY)))
            XCTAssertNil(layout.index(at: CGPoint(x: -1, y: 1)))
            XCTAssertNil(layout.index(at: CGPoint(x: layout.content.width + 1, y: 1)))
        }
    }

    func testWithoutTheFooterOnlyItsHeightGoes() {
        for look in WindowSwitcherLook.allCases {
            let with = layout(8, on: laptop, look: look)
            let without = layout(8, on: laptop, look: look, showsFooter: false)
            XCTAssertEqual(with.size.width, without.size.width)
            XCTAssertEqual(with.size.height - without.size.height, with.shape.footer - with.shape.margin)
            XCTAssertEqual(with.viewport, without.viewport)
        }
    }
}
