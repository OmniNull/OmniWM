// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import OmniWMCatalog
import XCTest

final class CatalogRuntimeLimitsTests: XCTestCase {
    func testCatalogUsesTheRuntimeLuauSourceLimit() {
        XCTAssertEqual(CatalogLimits.luauSourceBytes, ShellWidgetSourceLoader.sourceLimit)
    }
}
