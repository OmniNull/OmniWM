// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ApplicationUninstallerTests: XCTestCase {
    @MainActor
    private final class Fixture {
        let root: URL
        let apps: URL
        let library: URL
        let app: URL
        let preference: URL
        let cache: URL
        let identifier = "org.example.fixture"
        var trashed: [URL] = []
        var running = false
        var failAt: URL?

        init() throws {
            // Foundation shortens /private/var to /var, which is itself a symlink.
            root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
                .appendingPathComponent("uninstall-\(UUID().uuidString)", isDirectory: true)
            apps = root.appendingPathComponent("Applications")
            library = root.appendingPathComponent("Library")
            app = apps.appendingPathComponent("Fixture.app")
            preference = library.appendingPathComponent("Preferences/org.example.fixture.plist")
            cache = library.appendingPathComponent("Caches/org.example.fixture", isDirectory: true)
            try FileManager.default.createDirectory(
                at: app.appendingPathComponent("Contents"),
                withIntermediateDirectories: true
            )
            try FileManager.default.createDirectory(
                at: preference.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            try writePlist(identifier)
            try Data("preferences".utf8).write(to: preference)
        }

        func writePlist(_ identifier: String) throws {
            let data = try PropertyListSerialization.data(
                fromPropertyList: ["CFBundleIdentifier": identifier, "CFBundlePackageType": "APPL"], format: .xml,
                options: 0
            )
            try data.write(to: app.appendingPathComponent("Contents/Info.plist"))
        }

        var item: LauncherApplicationResult {
            LauncherApplicationResult(bundleURL: app, bundleIdentifier: identifier, displayName: "Fixture")
        }

        var environment: ApplicationUninstaller.Environment {
            ApplicationUninstaller.Environment(
                applicationDirectories: [apps], library: library,
                isRunning: { [self] _, _ in running },
                trash: { [self] url in
                    if url == failAt { throw CocoaError(.fileWriteNoPermission) }
                    trashed.append(url)
                }
            )
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }

    func testSelectedFilesMoveAfterApplication() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try ApplicationUninstaller.uninstall(fixture.item, environment: fixture.environment) { app, related in
            XCTAssertEqual(app, fixture.app)
            XCTAssertEqual(Set(related), Set([fixture.preference, fixture.cache]))
            return Set(related)
        }
        XCTAssertEqual(fixture.trashed, [fixture.app, fixture.preference, fixture.cache])
    }

    func testOnlySelectedSupportFolderMovesAndSimilarNamesAreExcluded() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let support = fixture.library.appendingPathComponent("Application Support", isDirectory: true)
        let exact = support.appendingPathComponent(fixture.identifier, isDirectory: true)
        for folder in [
            exact,
            support.appendingPathComponent("Fixture"),
            support.appendingPathComponent("org.example.fixture2")
        ] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try ApplicationUninstaller.uninstall(fixture.item, environment: fixture.environment) { _, related in
            XCTAssertEqual(Set(related), [fixture.preference, fixture.cache, exact])
            return [exact]
        }
        XCTAssertEqual(fixture.trashed, [fixture.app, exact])
    }

    func testCancellationAndAppOnly() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try ApplicationUninstaller.uninstall(fixture.item, environment: fixture.environment) { _, _ in nil }
        XCTAssertTrue(fixture.trashed.isEmpty)
        try ApplicationUninstaller.uninstall(fixture.item, environment: fixture.environment) { _, _ in [] }
        XCTAssertEqual(fixture.trashed, [fixture.app])
    }

    func testRefusesProtectedInvalidRunningNestedAndSymlinkTargets() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        XCTAssertTrue(ApplicationUninstaller.isEligible(fixture.item, environment: fixture.environment))
        fixture.running = true
        XCTAssertFalse(ApplicationUninstaller.isEligible(fixture.item, environment: fixture.environment))
        fixture.running = false
        for identifier in ["com.apple.finder", "com.barut.OmniWM", "com.barut.OmniWM.dev", "../escape"] {
            try fixture.writePlist(identifier)
            let item = LauncherApplicationResult(
                bundleURL: fixture.app,
                bundleIdentifier: identifier,
                displayName: "App"
            )
            XCTAssertFalse(ApplicationUninstaller.isEligible(item, environment: fixture.environment))
        }
        try fixture.writePlist(fixture.identifier)
        let nested = fixture.apps.appendingPathComponent("Other/Fixture.app")
        let nestedItem = LauncherApplicationResult(
            bundleURL: nested,
            bundleIdentifier: fixture.identifier,
            displayName: "App"
        )
        XCTAssertFalse(ApplicationUninstaller.isEligible(nestedItem, environment: fixture.environment))
        let outside = LauncherApplicationResult(
            bundleURL: fixture.app,
            bundleIdentifier: fixture.identifier,
            displayName: "App"
        )
        let otherEnvironment = ApplicationUninstaller.Environment(
            applicationDirectories: [fixture.root], library: fixture.library, isRunning: { _, _ in false },
            trash: { _ in }
        )
        XCTAssertFalse(ApplicationUninstaller.isEligible(outside, environment: otherEnvironment))
        let link = fixture.apps.appendingPathComponent("Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.app)
        let linkItem = LauncherApplicationResult(
            bundleURL: link,
            bundleIdentifier: fixture.identifier,
            displayName: "App"
        )
        XCTAssertFalse(ApplicationUninstaller.isEligible(linkItem, environment: fixture.environment))
        try fixture.writePlist("org.example.changed")
        XCTAssertFalse(ApplicationUninstaller.isEligible(fixture.item, environment: fixture.environment))
    }

    func testRejectsUntrustedSelectionAndChangedApplication() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        XCTAssertThrowsError(
            try ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _ in
                    [fixture.root]
                }
        )
        XCTAssertThrowsError(
            try ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _ in
                    try? fixture.writePlist("org.example.changed")
                    return []
                }
        )
        XCTAssertTrue(fixture.trashed.isEmpty)
    }

    func testRejectsReplacedSelectedFileAndSymlinkParents() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        XCTAssertThrowsError(
            try ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _ in
                    try? FileManager.default.removeItem(at: fixture.preference)
                    try? Data("replacement".utf8).write(to: fixture.preference)
                    return [fixture.preference]
                }
        )
        XCTAssertTrue(fixture.trashed.isEmpty)
        try FileManager.default.removeItem(at: fixture.cache)
        try FileManager.default.createSymbolicLink(at: fixture.cache, withDestinationURL: fixture.root)
        try ApplicationUninstaller.uninstall(fixture.item, environment: fixture.environment) { _, related in
            XCTAssertFalse(related.contains(fixture.cache))
            return nil
        }
        let preferences = fixture.preference.deletingLastPathComponent()
        try FileManager.default.removeItem(at: preferences)
        try FileManager.default.createSymbolicLink(at: preferences, withDestinationURL: fixture.root)
        try ApplicationUninstaller.uninstall(fixture.item, environment: fixture.environment) { _, related in
            XCTAssertFalse(related.contains(fixture.preference))
            return nil
        }
    }

    func testRunningOrReplacedApplicationAfterConfirmationIsRefused() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        XCTAssertThrowsError(
            try ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _ in
                    fixture.running = true
                    return []
                }
        )
        fixture.running = false
        XCTAssertThrowsError(
            try ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _ in
                    try? FileManager.default.moveItem(
                        at: fixture.app,
                        to: fixture.apps.appendingPathComponent("Old.app")
                    )
                    try? FileManager.default.createDirectory(
                        at: fixture.app.appendingPathComponent("Contents"), withIntermediateDirectories: true
                    )
                    try? fixture.writePlist(fixture.identifier)
                    return []
                }
        )
        XCTAssertTrue(fixture.trashed.isEmpty)
    }

    func testChangedRelatedFileAfterApplicationTrashReportsPartialFailure() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let environment = ApplicationUninstaller.Environment(
            applicationDirectories: [fixture.apps], library: fixture.library, isRunning: { _, _ in false },
            trash: { url in
                fixture.trashed.append(url)
                if url == fixture.app {
                    try FileManager.default.removeItem(at: fixture.preference)
                    try Data("replacement".utf8).write(to: fixture.preference)
                }
            }
        )
        XCTAssertThrowsError(try ApplicationUninstaller.uninstall(fixture.item, environment: environment) { _, _ in
            [fixture.preference]
        }) {
            XCTAssertTrue($0.localizedDescription.contains("application was moved to Trash"))
        }
        XCTAssertEqual(fixture.trashed, [fixture.app])
    }

    func testTrashErrorsReportWhetherApplicationWasMoved() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        fixture.failAt = fixture.app
        XCTAssertThrowsError(
            try ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _ in [] }
        ) {
            XCTAssertTrue($0.localizedDescription.contains("Could not move the application"))
        }
        XCTAssertTrue(fixture.trashed.isEmpty)
        fixture.failAt = fixture.preference
        XCTAssertThrowsError(
            try ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _ in
                    [fixture.preference]
                }
        ) {
            XCTAssertTrue($0.localizedDescription.contains("application was moved to Trash"))
            XCTAssertTrue($0.localizedDescription.contains(fixture.preference.path))
        }
        XCTAssertEqual(fixture.trashed, [fixture.app])
    }
}
