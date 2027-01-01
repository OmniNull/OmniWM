// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import UniformTypeIdentifiers
import XCTest

@MainActor
final class SettingsFileWorkflowTests: XCTestCase {
    func testASourceFileWithoutAnAppOpensInTheTextEditor() throws {
        let unclaimed = UUID().uuidString.lowercased()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("source.\(unclaimed)")
        let workspace = NSWorkspace.shared
        XCTAssertFalse(workspace.editSource(file))
        try Data("return {}\n".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNil(workspace.urlForApplication(toOpen: file))
        XCTAssertEqual(
            workspace.sourceEditor(for: file),
            try XCTUnwrap(workspace.urlForApplication(toOpen: .plainText))
        )
    }
}
