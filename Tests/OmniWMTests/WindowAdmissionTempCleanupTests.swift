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
        let topLevelTemp = FileManager.default.temporaryDirectory.standardizedFileURL
        let rootParent = rootDirectory.deletingLastPathComponent().standardizedFileURL

        XCTAssertTrue(FileManager.default.fileExists(atPath: configDirectory.path))
        XCTAssertNotEqual(
            rootParent,
            topLevelTemp,
            "Expected \(rootDirectory.lastPathComponent) to live inside a managed test temp root"
        )
    }

    func testControllerDirectoryIsRemovedByActiveTestCleanup() {
        let controller = WindowAdmissionTestSupport.controller(prefix: "WindowAdmissionTempCleanupRemoval")
        let rootDirectory = controller.settings.settingsFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        XCTAssertTrue(FileManager.default.fileExists(atPath: rootDirectory.path))
        TestTemporaryDirectory.removeActiveTestDirectories()
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootDirectory.path))
    }

    func testHostedSettingsDirectorySurvivesActiveTestCleanup() throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        let directory = fixture.controller.settings.settingsFileURL.deletingLastPathComponent()

        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
        TestTemporaryDirectory.removeActiveTestDirectories()
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
    }

    func testProcessScopedDirectorySurvivesActiveTestCleanup() throws {
        let perTestDirectory = TestTemporaryDirectory.make(prefix: "WindowAdmissionPerTestProbe")
        let processScopedDirectory = TestTemporaryDirectory
            .makeProcessScoped(prefix: "WindowAdmissionProcessScopedProbe")
        try FileManager.default.createDirectory(at: perTestDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: processScopedDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: processScopedDirectory) }

        let managedRoot = perTestDirectory.deletingLastPathComponent().standardizedFileURL
        let topLevelTemp = FileManager.default.temporaryDirectory.standardizedFileURL

        XCTAssertEqual(processScopedDirectory.deletingLastPathComponent().standardizedFileURL, managedRoot)
        XCTAssertNotEqual(managedRoot, topLevelTemp)

        TestTemporaryDirectory.removeActiveTestDirectories()

        XCTAssertFalse(FileManager.default.fileExists(atPath: perTestDirectory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: processScopedDirectory.path))
    }

    func testShellFontFixtureLayerLivesInsideManagedTemporaryRoot() throws {
        let layer = try XCTUnwrap(ShellFontFixture.layer)
        let topLevelTemp = FileManager.default.temporaryDirectory.standardizedFileURL
        let layerParent = layer.deletingLastPathComponent().standardizedFileURL

        XCTAssertTrue(FileManager.default.fileExists(atPath: layer.path))
        XCTAssertNotEqual(layerParent, topLevelTemp)
    }
}
