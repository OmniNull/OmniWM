// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

final class WindowSwitcherTitleTests: XCTestCase {
    private func name(_ app: String, _ title: String) -> String {
        WindowSwitcherTitle.name(appName: app, title: title)
    }

    private func differences(_ windows: [(String, String)]) -> [String?] {
        WindowSwitcherTitle.names(of: windows.map { (appName: $0.0, title: $0.1) })
            .map { name in name.difference.map { String(name.text[$0]) } }
    }

    func testEmptyAndDuplicateTitlesUseAppName() {
        XCTAssertEqual(name("Zed", "  "), "Zed")
        XCTAssertEqual(name("Zed", "zed"), "Zed")
    }

    func testPathsUseLastComponentWithoutChangingOtherTitles() {
        XCTAssertEqual(name("Finder", "/Users/luke/personal"), "personal")
        XCTAssertEqual(name("Helium", "org/repo"), "org/repo")
    }

    func testTheAppIsLeftOutAndMultilineTitlesAreFlattened() {
        XCTAssertEqual(name("Zed", "project — Zed"), "project")
        XCTAssertEqual(name("Zed", "Zed - project"), "project")
        XCTAssertEqual(name("Zed", "project\nfile"), "project file")
    }

    func testSimilarNamesOfOneAppMarkWhatTellsThemApart() {
        XCTAssertEqual(
            differences([
                ("Zed", "WindowSwitcherTile.swift"), ("Messages", "Family"), ("Zed", "WindowSwitcherPanel.swift")
            ]),
            ["Tile", nil, "Panel"]
        )
        XCTAssertEqual(
            differences([("Safari", "Pull requests · omni/wm"), ("Safari", "Issues · omni/wm"), ("Safari", "Weather")]),
            ["Pull requests", "Issues", nil]
        )
        XCTAssertEqual(
            differences([("Ghostty", "swift build"), ("Ghostty", "swift test")]), ["build", "test"]
        )
    }

    func testTheMostSimilarNameDecidesAndACopyDoesNotHideIt() {
        XCTAssertEqual(
            differences([
                ("Zed", "WindowSwitcherTile.swift"), ("Zed", "WindowSwitcherTile.swift 2"),
                ("Zed", "WindowSwitcherPanel.swift")
            ]),
            ["Tile", "2", "Panel"]
        )
    }

    func testDifferentAppsShortOverlapsAndEqualNamesAreNotMarked() {
        XCTAssertEqual(differences([("Zed", "WindowTile"), ("Xcode", "WindowPanel")]), [nil, nil])
        XCTAssertEqual(differences([("Preview", "Invoice.pdf"), ("Preview", "Ticket.pdf")]), [nil, nil])
        XCTAssertEqual(differences([("Zed", "Untitled"), ("Zed", "Untitled")]), [nil, nil])
    }

    func testWordsEndAtCapitalsNumbersAndSigns() {
        XCTAssertEqual(
            WindowSwitcherTitle.split("URLSession+Cache2.swift — über"),
            ["URLSession", "+", "Cache", "2", ".", "swift", " ", "—", " ", "über"]
        )
        XCTAssertEqual(WindowSwitcherTitle.split(""), [])
    }

    func testAShortenedNameKeepsTheEndOfAPathAndTheDifference() {
        for (title, keepsTheEnd) in [
            ("~/OmniWM/OmniWM", true), ("Macintosh HD/Users/barut/Dependencies", true),
            ("Pull requests · OmniNull/OmniWM", false), ("Human Interface Guidelines: Windows", false)
        ] {
            XCTAssertEqual(WindowSwitcherName(text: title).endsWithWhatMatters, keepsTheEnd, title)
        }
        let names = WindowSwitcherTitle.names(of: [
            ("Zed", "WindowSwitcherTile.swift"), ("Zed", "WindowSwitcherPanel.swift"), (
                "Zed",
                "March — invoices of 2026"
            ),
            ("Zed", "April — invoices of 2026")
        ])
        XCTAssertEqual(names.map(\.endsWithWhatMatters), [true, true, false, false])
    }
}
