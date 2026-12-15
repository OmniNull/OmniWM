// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class WindowAdmissionTempCleanupTests: XCTestCase {
    func testControllerCreatesSettingsInsideManagedTemporaryRoot() {
        let controller = WindowAdmissionTestSupport.controller(prefix: "WindowAdmissionTempCleanupProbe")
        let configDirectory = controller.settings.settingsFileURL.deletingLastPathComponent()
        let rootDirectory = configDirectory.deletingLastPathComponent()
        let topLevelTemp = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let rootParent = rootDirectory.deletingLastPathComponent().standardizedFileURL.path

        defer {
            if rootParent == topLevelTemp {
                try? FileManager.default.removeItem(at: rootDirectory)
            }
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: configDirectory.path))
        XCTAssertNotEqual(
            rootParent,
            topLevelTemp,
            "Expected \(rootDirectory.lastPathComponent) to live inside a managed test temp root"
        )
    }
}
