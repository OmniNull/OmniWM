// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

final class HotkeyScopeSearchTests: XCTestCase {
    func testSearchAcceptsTheScopeShownOnTheCardAndTheOriginalLayoutNames() {
        let rows = HotkeyBindingRegistry.defaults().filter { !$0.command.isPresentationLocal }
        let index = HotkeyIndex(rows)
        let scopes: [(LayoutCompatibility, String)] = [
            (.niri, "Columns"), (.dwindle, "Splits"), (.shared, "Columns and splits")
        ]
        for (layout, title) in scopes {
            let expected = rows.filter { $0.command.layoutCompatibility == layout }.map(\.id)
            for text in [title, layout.rawValue] {
                let matches = index.matching(HotkeyFilter(text: text)).flatMap(\.indices)
                let ids = Set(matches.map { index.entries[$0].binding.id })
                XCTAssertTrue(ids.isSuperset(of: expected), text)
            }
        }
    }
}
