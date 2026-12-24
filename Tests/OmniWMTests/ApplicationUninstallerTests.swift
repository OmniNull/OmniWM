// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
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
        var completions: [(URL, Int)] = []
        var running = false
        var registered: [URL]?
        var verified = true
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

        func writePlist(_ identifier: String, in bundle: URL? = nil) throws {
            let bundle = bundle ?? app
            try FileManager.default.createDirectory(
                at: bundle.appendingPathComponent("Contents"), withIntermediateDirectories: true
            )
            let data = try PropertyListSerialization.data(
                fromPropertyList: ["CFBundleIdentifier": identifier, "CFBundlePackageType": "APPL"], format: .xml,
                options: 0
            )
            try data.write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        }

        var item: LauncherApplicationResult {
            LauncherApplicationResult(bundleURL: app, bundleIdentifier: identifier, displayName: "Fixture")
        }

        var environment: ApplicationUninstaller.Environment {
            ApplicationUninstaller.Environment(
                applicationDirectories: [apps], library: library,
                isRunning: { [self] _, _ in running },
                registeredApplications: { [self] _ in registered ?? [app] },
                hasVerifiedSignature: { [self] _, _ in verified },
                trash: { [self] url in
                    if url == failAt { throw CocoaError(.fileWriteNoPermission) }
                    trashed.append(url)
                },
                didComplete: { [self] url, count in completions.append((url, count)) }
            )
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func assertUninstallFails(
        _ operation: @autoclosure () async throws -> Void,
        file: StaticString = #filePath, line: UInt = #line,
        check: (Error) -> Void = { _ in }
    ) async {
        do {
            try await operation()
            XCTFail("Expected uninstall to fail", file: file, line: line)
        } catch {
            check(error)
        }
    }

    func testSelectedFilesMoveAfterApplication() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try await ApplicationUninstaller
            .uninstall(fixture.item, environment: fixture.environment) { app, related, policy in
                XCTAssertEqual(app, fixture.app)
                XCTAssertEqual(policy, .verified)
                XCTAssertEqual(Set(related), Set([fixture.preference, fixture.cache]))
                return Set(related)
            }
        XCTAssertEqual(fixture.trashed, [fixture.app, fixture.preference, fixture.cache])
        XCTAssertEqual(fixture.completions.count, 1)
        XCTAssertEqual(fixture.completions.first?.0, fixture.app)
        XCTAssertEqual(fixture.completions.first?.1, 2)
    }

    func testRegisteredAliasOfSameBundleIsNotAnotherInstallation() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let alias = fixture.root.appendingPathComponent("Alias.app")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: fixture.app)
        fixture.registered = [alias]
        try await ApplicationUninstaller
            .uninstall(fixture.item, environment: fixture.environment) { _, related, policy in
                XCTAssertEqual(policy, .verified)
                XCTAssertTrue(related.contains(fixture.preference))
                return nil
            }
        XCTAssertTrue(fixture.trashed.isEmpty)
    }

    func testPublisherAuthorizationRequiresIndependentDistributionAttestation() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let team = "TEAM123456"
        let applicationIdentifier = "\(team).\(fixture.identifier)"

        // A trusted signature and matching entitlement alone are self-asserted.
        fixture.verified = ApplicationUninstaller.publisherIsAuthorized(
            distributionAttested: false, team: team, applicationIdentifier: applicationIdentifier,
            identifier: fixture.identifier
        )
        try await ApplicationUninstaller
            .uninstall(fixture.item, environment: fixture.environment) { _, related, policy in
                XCTAssertEqual(policy, .unverified)
                XCTAssertEqual(Set(related), [fixture.preference, fixture.cache])
                return [fixture.preference]
            }
        XCTAssertEqual(fixture.trashed, [fixture.app, fixture.preference])

        fixture.trashed.removeAll()
        fixture.verified = ApplicationUninstaller.publisherIsAuthorized(
            distributionAttested: true, team: team, applicationIdentifier: applicationIdentifier,
            identifier: fixture.identifier
        )
        try await ApplicationUninstaller
            .uninstall(fixture.item, environment: fixture.environment) { _, related, policy in
                XCTAssertEqual(policy, .verified)
                XCTAssertEqual(Set(related), [fixture.preference, fixture.cache])
                return Set(related)
            }
        XCTAssertEqual(fixture.trashed, [fixture.app, fixture.preference, fixture.cache])

        for (invalidTeam, invalidIdentifier) in [
            ("", applicationIdentifier),
            ("OTHERTEAM", applicationIdentifier),
            (team, "\(team).org.example.other")
        ] {
            XCTAssertFalse(ApplicationUninstaller.publisherIsAuthorized(
                distributionAttested: true, team: invalidTeam, applicationIdentifier: invalidIdentifier,
                identifier: fixture.identifier
            ))
        }
    }

    func testAuthorizationLossDuringConfirmationStopsBeforeTrash() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        await assertUninstallFails(
            try await ApplicationUninstaller.uninstall(fixture.item, environment: fixture.environment) { _, _, policy in
                XCTAssertEqual(policy, .verified)
                fixture.verified = false
                return [fixture.preference]
            }
        )
        XCTAssertTrue(fixture.trashed.isEmpty)
    }

    func testUnregisteredOrUnverifiedApplicationsOfferOptInCleanup() async throws {
        for missingRegistration in [true, false] {
            let fixture = try Fixture()
            defer { fixture.cleanup() }
            if missingRegistration {
                fixture.registered = []
            } else {
                fixture.verified = false
            }
            try await ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, related, policy in
                    XCTAssertEqual(policy, .unverified)
                    XCTAssertEqual(Set(related), [fixture.preference, fixture.cache])
                    return [fixture.preference]
                }
            XCTAssertEqual(fixture.trashed, [fixture.app, fixture.preference])
            XCTAssertEqual(fixture.completions.first?.1, 1)
        }
    }

    func testSharedRegisteredApplicationOutsideRootsOnlyAllowsAppRemoval() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let other = fixture.root.appendingPathComponent("External/Other.app")
        try fixture.writePlist(fixture.identifier, in: other)
        fixture.registered = [fixture.app, other]

        await assertUninstallFails(
            try await ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, related, policy in
                    XCTAssertEqual(policy, .shared)
                    XCTAssertTrue(related.isEmpty)
                    return [fixture.preference]
                }
        )
        XCTAssertTrue(fixture.trashed.isEmpty)
        XCTAssertTrue(fixture.completions.isEmpty)

        try await ApplicationUninstaller
            .uninstall(fixture.item, environment: fixture.environment) { _, related, policy in
                XCTAssertEqual(policy, .shared)
                XCTAssertTrue(related.isEmpty)
                return []
            }
        XCTAssertEqual(fixture.trashed, [fixture.app])
        XCTAssertEqual(fixture.completions.first?.1, 0)
    }

    func testUnregisteredDiskDuplicateMatchesIdentifierCaseInsensitively() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let duplicate = fixture.apps.appendingPathComponent("Duplicate.app")
        try fixture.writePlist(fixture.identifier.uppercased(), in: duplicate)
        try await ApplicationUninstaller
            .uninstall(fixture.item, environment: fixture.environment) { _, related, policy in
                XCTAssertEqual(policy, .shared)
                XCTAssertTrue(related.isEmpty)
                return nil
            }
        XCTAssertTrue(fixture.trashed.isEmpty)
    }

    func testUnreadableMetadataAllowsOnlyAppRemoval() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let manager = FileManager.default
        let other = fixture.apps.appendingPathComponent("Other.app")
        let contents = other.appendingPathComponent("Contents")
        let plist = contents.appendingPathComponent("Info.plist")
        let external = fixture.root.appendingPathComponent("External.app")
        try fixture.writePlist("org.example.unrelated", in: external)
        let externalContents = external.appendingPathComponent("Contents")
        try manager.createDirectory(at: contents, withIntermediateDirectories: true)
        for kind in ["missing", "invalid", "directory", "symlink", "fifo", "linkedContents"] {
            switch kind {
            case "missing": break
            case "invalid": try Data("invalid".utf8).write(to: plist)
            case "directory": try manager.createDirectory(at: plist, withIntermediateDirectories: false)
            case "symlink":
                let target = externalContents.appendingPathComponent("Info.plist")
                try manager.createSymbolicLink(at: plist, withDestinationURL: target)
            case "fifo":
                guard mkfifo(plist.path, 0o600) == 0 else { throw POSIXError(.EIO) }
            default:
                try manager.removeItem(at: contents)
                try manager.createSymbolicLink(at: contents, withDestinationURL: externalContents)
            }
            try await ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, related, policy in
                    XCTAssertEqual(policy, .incomplete, kind)
                    XCTAssertTrue(related.isEmpty, kind)
                    return []
                }
            XCTAssertEqual(fixture.trashed, [fixture.app], kind)
            fixture.trashed.removeAll()
            if kind != "missing", kind != "linkedContents" { try manager.removeItem(at: plist) }
        }
    }

    func testIncompleteRescanStopsEvenOptInCleanupBeforeTrash() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        fixture.verified = false
        let other = fixture.apps.appendingPathComponent("Other.app")
        try fixture.writePlist("org.example.other", in: other)
        await assertUninstallFails(
            try await ApplicationUninstaller.uninstall(fixture.item, environment: fixture.environment) { _, _, policy in
                XCTAssertEqual(policy, .unverified)
                do {
                    try FileManager.default.removeItem(at: other.appendingPathComponent("Contents/Info.plist"))
                } catch {
                    XCTFail("Could not remove the other plist: \(error)")
                }
                return [fixture.preference]
            }
        )
        XCTAssertTrue(fixture.trashed.isEmpty)
        XCTAssertTrue(fixture.completions.isEmpty)
    }

    func testNewDuplicateDuringConfirmationStopsBeforeAnyTrash() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let duplicate = fixture.apps.appendingPathComponent("Duplicate.app")
        await assertUninstallFails(
            try await ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, related, policy in
                    XCTAssertEqual(policy, .verified)
                    XCTAssertTrue(related.contains(fixture.preference))
                    do {
                        try fixture.writePlist(fixture.identifier, in: duplicate)
                    } catch {
                        XCTFail("Could not create second installation: \(error)")
                    }
                    return [fixture.preference]
                }
        )
        XCTAssertTrue(fixture.trashed.isEmpty)
        XCTAssertTrue(fixture.completions.isEmpty)
    }

    func testOnlySelectedSupportFolderMovesAndSimilarNamesAreExcluded() async throws {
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
        try await ApplicationUninstaller.uninstall(fixture.item, environment: fixture.environment) { _, related, _ in
            XCTAssertEqual(Set(related), [fixture.preference, fixture.cache, exact])
            return [exact]
        }
        XCTAssertEqual(fixture.trashed, [fixture.app, exact])
    }

    func testCancellationAndAppOnly() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try await ApplicationUninstaller.uninstall(fixture.item, environment: fixture.environment) { _, _, _ in nil }
        XCTAssertTrue(fixture.trashed.isEmpty)
        XCTAssertTrue(fixture.completions.isEmpty)
        try await ApplicationUninstaller.uninstall(fixture.item, environment: fixture.environment) { _, _, _ in [] }
        XCTAssertEqual(fixture.trashed, [fixture.app])
        XCTAssertEqual(fixture.completions.first?.0, fixture.app)
        XCTAssertEqual(fixture.completions.first?.1, 0)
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
            registeredApplications: { _ in [fixture.app] }, hasVerifiedSignature: { _, _ in true },
            trash: { _ in },
            didComplete: { _, _ in }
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

    func testRejectsUntrustedSelectionAndChangedApplication() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        await assertUninstallFails(
            try await ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _, _ in
                    [fixture.root]
                }
        )
        await assertUninstallFails(
            try await ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _, _ in
                    try? fixture.writePlist("org.example.changed")
                    return []
                }
        )
        XCTAssertTrue(fixture.trashed.isEmpty)
    }

    func testRejectsReplacedSelectedFileAndSymlinkParents() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        await assertUninstallFails(
            try await ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _, _ in
                    try? FileManager.default.removeItem(at: fixture.preference)
                    try? Data("replacement".utf8).write(to: fixture.preference)
                    return [fixture.preference]
                }
        )
        XCTAssertTrue(fixture.trashed.isEmpty)
        try FileManager.default.removeItem(at: fixture.cache)
        try FileManager.default.createSymbolicLink(at: fixture.cache, withDestinationURL: fixture.root)
        try await ApplicationUninstaller.uninstall(fixture.item, environment: fixture.environment) { _, related, _ in
            XCTAssertFalse(related.contains(fixture.cache))
            return nil
        }
        let preferences = fixture.preference.deletingLastPathComponent()
        try FileManager.default.removeItem(at: preferences)
        try FileManager.default.createSymbolicLink(at: preferences, withDestinationURL: fixture.root)
        try await ApplicationUninstaller.uninstall(fixture.item, environment: fixture.environment) { _, related, _ in
            XCTAssertFalse(related.contains(fixture.preference))
            return nil
        }
    }

    func testRunningOrReplacedApplicationAfterConfirmationIsRefused() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        await assertUninstallFails(
            try await ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _, _ in
                    fixture.running = true
                    return []
                }
        )
        fixture.running = false
        await assertUninstallFails(
            try await ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _, _ in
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

    func testChangedRelatedFileAfterApplicationTrashReportsPartialFailure() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let environment = ApplicationUninstaller.Environment(
            applicationDirectories: [fixture.apps], library: fixture.library, isRunning: { _, _ in false },
            registeredApplications: { _ in [fixture.app] }, hasVerifiedSignature: { _, _ in true },
            trash: { url in
                fixture.trashed.append(url)
                if url == fixture.app {
                    try FileManager.default.removeItem(at: fixture.preference)
                    try Data("replacement".utf8).write(to: fixture.preference)
                }
            },
            didComplete: { url, count in fixture.completions.append((url, count)) }
        )
        await assertUninstallFails(
            try await ApplicationUninstaller.uninstall(fixture.item, environment: environment) { _, _, _ in
                [fixture.preference]
            }
        ) {
            XCTAssertTrue($0.localizedDescription.contains("application was moved to Trash"))
        }
        XCTAssertEqual(fixture.trashed, [fixture.app])
        XCTAssertTrue(fixture.completions.isEmpty)
    }

    func testTrashErrorsReportWhetherApplicationWasMoved() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        fixture.failAt = fixture.app
        await assertUninstallFails(
            try await ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _, _ in [] }
        ) {
            XCTAssertTrue($0.localizedDescription.contains("Could not move the application"))
        }
        XCTAssertTrue(fixture.trashed.isEmpty)
        fixture.failAt = fixture.preference
        await assertUninstallFails(
            try await ApplicationUninstaller
                .uninstall(fixture.item, environment: fixture.environment) { _, _, _ in
                    [fixture.preference]
                }
        ) {
            XCTAssertTrue($0.localizedDescription.contains("application was moved to Trash"))
            XCTAssertTrue($0.localizedDescription.contains(fixture.preference.path))
        }
        XCTAssertEqual(fixture.trashed, [fixture.app])
        XCTAssertTrue(fixture.completions.isEmpty)
    }
}
