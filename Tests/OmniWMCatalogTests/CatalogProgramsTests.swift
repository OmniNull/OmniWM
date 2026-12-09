// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
@testable import OmniWMCatalogTool
import XCTest

final class CatalogProgramsTests: XCTestCase {
    private let tool = "tool"

    func testDeclaredProgramsFollowTheRuntimeLaunchRules() throws {
        let file = CatalogPrograms.File(path: tool, data: Data(tool.utf8), executable: true)
        let refused = [
            ["~/\(tool)"], ["/\(tool)"], ["../\(tool)"], [""], [tool, "a\u{0}b"],
            Array(repeating: tool, count: CatalogPrograms.argumentLimit + 1)
        ]
        for argv in refused {
            XCTAssertThrowsError(
                try CatalogPrograms.validate([.init(folder: "", argv: argv)], files: [file]),
                "\(argv)"
            )
        }
        XCTAssertEqual(
            try CatalogPrograms.validate([.init(folder: "", argv: [tool])], files: [file]).map(\.path),
            [tool]
        )
    }

    func testAVersionFloorMustFitTheVersionsOmniWMCompares() {
        let fitting = "\(Int.max).0.0"
        XCTAssertTrue(CatalogManifest.isVersion(fitting))
        XCTAssertFalse(CatalogManifest.isVersion("\(fitting.dropLast(4))0.0.0"))
    }
}
