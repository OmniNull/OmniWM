// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class DisplayStaircaseTests: XCTestCase {
    private let wide = CGSize(width: 2560, height: 1440)
    private let narrow = CGSize(width: 1920, height: 1080)

    private func display(_ uuid: String, _ size: CGSize, at origin: CGPoint) -> DisplayPosition {
        DisplayPosition(displayUUID: uuid, origin: origin, size: size)
    }

    private func steps(
        _ desk: [DisplayPosition], main: String, scrollingVertically: Set<String> = []
    ) throws -> [String: CGRect] {
        let positions = try XCTUnwrap(
            DisplayStaircase.positions(for: desk, main: main, scrollingVertically: scrollingVertically)
        )
        return Dictionary(uniqueKeysWithValues: positions.map { ($0.displayUUID, $0.frame) })
    }

    func testANarrowerDisplayBesideTheMainOneMovesUpToItsCorner() throws {
        let desk = [
            display("main", wide, at: .zero),
            display("side", narrow, at: CGPoint(x: wide.width, y: wide.height - narrow.height))
        ]

        let steps = try steps(desk, main: "main")

        XCTAssertEqual(steps["main"], desk[0].frame)
        XCTAssertEqual(steps["side"], CGRect(origin: CGPoint(x: wide.width, y: -narrow.height), size: narrow))
    }

    func testTheWidestDisplayStandsAtTheBottomLeftWhereverItIsOnTheDesk() throws {
        let desk = [
            display("main", narrow, at: .zero),
            display("wide", wide, at: CGPoint(x: narrow.width, y: 0))
        ]

        let steps = try steps(desk, main: "main")

        XCTAssertEqual(steps["main"], CGRect(origin: .zero, size: narrow))
        XCTAssertEqual(steps["wide"], CGRect(origin: CGPoint(x: -wide.width, y: narrow.height), size: wide))
    }

    func testMacOSPullsTheOthersAlongWhenADisplayShrinksAndKeepsEveryPlaceWhenItGrows() throws {
        let small = CGSize(width: 1280, height: 720)
        let last = CGSize(width: 1440, height: 900)
        let desk = [
            display("main", wide, at: .zero),
            display("side", narrow, at: CGPoint(x: wide.width, y: 0)),
            display("last", last, at: CGPoint(x: -last.width, y: 0))
        ]
        let shrunk = [desk[0], display("side", small, at: desk[1].origin), desk[2]]
        let staircase = try XCTUnwrap(DisplayStaircase.positions(for: desk, main: "main", scrollingVertically: []))

        let pulled = DisplayStaircase.settled(staircase, among: shrunk)
        XCTAssertEqual(pulled.origins, [
            "main": .zero, "side": CGPoint(x: wide.width, y: -small.height),
            "last": CGPoint(x: wide.width + small.width, y: -small.height - last.height)
        ])
        XCTAssertEqual(DisplayStaircase.settled(pulled, among: desk).origins, pulled.origins)
        XCTAssertEqual(
            DisplayStaircase.settled(staircase, among: Array(desk.dropFirst())).map(\.displayUUID),
            ["side", "last"]
        )
    }

    func testDisplaysOfOneWidthKeepTheDesksOrder() throws {
        let desk = [
            display("right", narrow, at: CGPoint(x: narrow.width, y: 0)),
            display("main", narrow, at: .zero),
            display("left", narrow, at: CGPoint(x: -narrow.width, y: 0))
        ]

        let steps = try steps(desk, main: "main")

        XCTAssertEqual(steps.sorted { $0.value.minX < $1.value.minX }.map(\.key), ["left", "main", "right"])
    }

    func testDisplaysThatMeetOnlyAtACornerStayWhereTheyAre() {
        let desk = [
            display("main", wide, at: .zero),
            display("side", narrow, at: CGPoint(x: wide.width, y: -narrow.height))
        ]

        XCTAssertNil(DisplayStaircase.positions(for: desk, main: "main", scrollingVertically: []))
    }

    func testStackedDisplaysMoveOnlyWhenOneScrollsUpAndDown() throws {
        let desk = [
            display("main", wide, at: .zero),
            display("above", narrow, at: CGPoint(x: 0, y: -narrow.height))
        ]

        XCTAssertNil(DisplayStaircase.positions(for: desk, main: "main", scrollingVertically: []))
        XCTAssertEqual(
            try steps(desk, main: "main", scrollingVertically: ["above"])["above"]?.origin,
            CGPoint(x: wide.width, y: -narrow.height)
        )
    }

    func testNoTwoDisplaysShareARowOrAColumnInAnyStaircase() throws {
        let sizes = [
            CGSize(width: 1512, height: 982), narrow, wide, CGSize(width: 3440, height: 1440),
            CGSize(width: 1080, height: 1920), CGSize(width: 1440, height: 2560)
        ]
        var desks: [[CGSize]] = sizes.map { [$0] }
        for _ in 0 ..< 3 {
            desks = desks.flatMap { desk in sizes.map { desk + [$0] } }
            for desk in desks {
                var left: CGFloat = 0
                let displays = desk.enumerated().map { index, size in
                    defer { left += size.width }
                    return display("\(index)", size, at: CGPoint(x: left, y: 0))
                }
                let steps = try steps(displays, main: "0").sorted { $0.value.minX < $1.value.minX }.map(\.value)
                XCTAssertEqual(steps.count, desk.count)
                for (lower, upper) in zip(steps, steps.dropFirst()) {
                    XCTAssertEqual(upper.origin.x, lower.maxX)
                    XCTAssertEqual(upper.maxY, lower.minY)
                    XCTAssertGreaterThanOrEqual(lower.width, upper.width)
                }
            }
        }
    }
}
