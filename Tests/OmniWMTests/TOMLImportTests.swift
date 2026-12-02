// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class TOMLImportTests: XCTestCase {
    func testProjectsTablesAndListsAndReportsOriginalDatePaths() throws {
        let root = "settings"
        let name = "Desktop"
        let count: Int64 = 4
        let scale = 1.5
        let enabled = true
        let rows = ["clock", "volume"]
        let date = "1985-04-12"
        let quotedKey = #""odd.key""#
        let mixed = ["\"\(name)\"", date, String(count)]
        let rowDeclarations = rows.map { "[[\(root).rows]]\nwidget = \"\($0)\"" }
        let input = """
        \(root).profile.name = "\(name)"
        \(root).\(quotedKey) = \(date)
        \(root).empty = []
        \(root).mixed = [\(mixed.joined(separator: ", "))]
        \(root).scale = \(scale)
        \(root).enabled = \(enabled)
        \(rowDeclarations.joined(separator: "\n"))
        """
        var report = TOMLImportReport()
        let actual = try project(input, report: &report)

        XCTAssertEqual(actual, .record([root: .record([
            "profile": .record(["name": .string(name)]),
            "empty": .list([]),
            "mixed": .list([.string(name), .integer(count)]),
            "scale": .number(scale),
            "enabled": .boolean(enabled),
            "rows": .list(rows.map { .record(["widget": .string($0)]) })
        ])]))
        let dateIndex = try XCTUnwrap(mixed.firstIndex(of: date))
        let expectedPaths = ["\(root).\(quotedKey)", "\(root).mixed[\(dateIndex)]"]
        XCTAssertEqual(report.unknown.count, expectedPaths.count)
        for path in expectedPaths {
            XCTAssertTrue(report.unknown.contains { $0.hasPrefix(path + " ") })
        }
    }

    func testProjectsNonfiniteFloats() throws {
        let inputValues: [(token: String, value: Double)] = [
            ("nan", .nan), ("inf", .infinity), ("-inf", -.infinity)
        ]
        let input = "values = [\(inputValues.map(\.token).joined(separator: ", "))]"
        var report = TOMLImportReport()

        let actual = try project(input, report: &report)
        guard case let .list(values)? = actual?["values"] else {
            return XCTFail("Expected the TOML array to project to a Luau list")
        }
        XCTAssertEqual(values.count, inputValues.count)
        for (projected, inputValue) in zip(values, inputValues) {
            guard case let .number(value) = projected else {
                return XCTFail("Expected \(inputValue.token) to project to a Luau number")
            }
            if inputValue.value.isNaN {
                XCTAssertTrue(value.isNaN)
            } else {
                XCTAssertEqual(value, inputValue.value)
            }
        }
        XCTAssertEqual(report, TOMLImportReport())
    }

    private func project(_ input: String, report: inout TOMLImportReport) throws -> SettingsLuauValue? {
        let table = try TOMLImport.table(Data(input.utf8))
        return TOMLImport.luauValue(.table(table), at: "", report: &report)
    }
}
