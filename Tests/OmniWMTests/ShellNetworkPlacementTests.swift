// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

extension ShellNetworkUpdateTests {
    func testReinstallAsksAgainWhenADroppedHostReturns() async throws {
        let fixture = try makeFixture()
        let settings = fixture.bindPermissionSettings()
        try settings.allow([fixture.originalHost], for: fixture.principal)
        let url = try XCTUnwrap(URL(string: "https://\(fixture.originalHost)/"))

        _ = try await fixture.coordinator.removeStyle(fixture.style, expected: fixture.receipt())
        let withoutHost = fixture.payload(version: fixture.updatedVersion, hosts: [])
        _ = try await fixture.coordinator.installStyle(withoutHost, replacing: false)
        XCTAssertEqual(try settings.savedPermissions().decide(fixture.originalHost, for: fixture.principal), .allowed)

        _ = try await fixture.coordinator.removeStyle(fixture.style, expected: fixture.receipt())
        let returning = fixture.payload(version: fixture.returningVersion, hosts: [fixture.originalHost])
        _ = try await fixture.coordinator.installStyle(returning, replacing: false)
        _ = try await fixture.coordinator.selectProfile(fixture.style)

        let permissions = try settings.savedPermissions()
        let hosts = try fixture.hosts(in: fixture.target)
        XCTAssertEqual(hosts, [fixture.originalHost])
        let policy = ShellHTTPPolicy.widget(fixture.principal, hosts: Set(hosts), permissions: permissions)
        XCTAssertEqual(policy.decide(url), .notApproved)
    }

    func testFreshInstallClearsAStaleAllowAndKeepsAStaleDeny() async throws {
        let fixture = try makeFixture(installed: false)
        let settings = fixture.bindPermissionSettings()
        try settings.allow([fixture.originalHost], for: fixture.principal)
        var draft = settings.toExport()
        draft.shellPermissions.setNetwork(.denied, hosts: [fixture.updatedHost], for: fixture.principal)
        try settings.commitSettingsDraft(draft)
        let payload = fixture.payload(
            version: fixture.originalVersion,
            hosts: [fixture.originalHost, fixture.updatedHost]
        )

        let backup = try await fixture.coordinator.installStyle(payload, replacing: false)

        XCTAssertNil(backup)
        XCTAssertEqual(try fixture.receipt().version, fixture.originalVersion)
        let saved = try settings.savedPermissions()
        XCTAssertEqual(saved.decide(fixture.originalHost, for: fixture.principal), .notApproved)
        XCTAssertEqual(saved.decide(fixture.updatedHost, for: fixture.principal), .denied)
    }

    func testReplacingAcrossSourcesClearsGrantsForBothChangedPrincipals() async throws {
        let fixture = try makeFixture()
        let settings = fixture.bindPermissionSettings()
        let replacementRepository: Int64 = 391
        let replacementSource = "github:fixture/network-replacement"
        let replacement = fixture.principal(repository: replacementRepository)
        let previous = try fixture.receipt()
        try settings.allow([fixture.originalHost], for: fixture.principal)
        try settings.allow([fixture.originalHost], for: replacement)
        var draft = settings.toExport()
        draft.shellPermissions.setNetwork(.denied, hosts: [fixture.updatedHost], for: replacement)
        try settings.commitSettingsDraft(draft)
        let payload = fixture.payload(
            version: fixture.updatedVersion, hosts: [fixture.originalHost, fixture.updatedHost],
            source: replacementSource, repository: replacementRepository
        )

        let backup = try await fixture.coordinator.replaceStyle(payload, expectedReceipt: previous)

        XCTAssertEqual(try fixture.receipt().source, replacementSource)
        XCTAssertEqual(try fixture.receipt().origin?.repository, replacementRepository)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: XCTUnwrap(backup)), previous)
        let saved = try settings.savedPermissions()
        XCTAssertEqual(saved.decide(fixture.originalHost, for: fixture.principal), .notApproved)
        XCTAssertEqual(saved.decide(fixture.originalHost, for: replacement), .notApproved)
        XCTAssertEqual(saved.decide(fixture.updatedHost, for: replacement), .denied)
    }

    func testUnreloadedExternalAllowRejectsAnEqualDraftAndRollsBackTheUpdate() async throws {
        let fixture = try makeFixture()
        let prepared = try await fixture.prepare()
        let settings = fixture.bindPermissionSettings(appMode: true)
        let originalReceipt = try fixture.receipt()
        let originalFiles = try ShellStyleRepository(folder: fixture.shell).files(of: fixture.style)
        let originalSettings = settings.toExport()
        var external = originalSettings
        external.shellPermissions.setNetwork(.allowed, hosts: [fixture.originalHost], for: fixture.principal)
        let externalBytes = try SettingsLuauDocument.initialSource(external)
        fixture.coordinator.commitNetworkDecisions = { delta in
            try externalBytes.write(to: settings.settingsFileURL, options: .atomic)
            XCTAssertEqual(settings.toExport(), originalSettings)
            try settings.commitPackageNetworkDecisions(delta)
        }

        do {
            _ = try await fixture.coordinator.commitNetworkUpdate(prepared, confirmedEdits: false)
            XCTFail("The unreloaded settings edit must stop the update")
        } catch {
            XCTAssertEqual(
                error.localizedDescription,
                "The settings files changed. Checking the new contents before saving."
            )
        }

        XCTAssertEqual(try Data(contentsOf: settings.settingsFileURL), externalBytes)
        XCTAssertEqual(try fixture.receipt(), originalReceipt)
        XCTAssertEqual(try ShellStyleRepository(folder: fixture.shell).files(of: fixture.style), originalFiles)
        XCTAssertFalse(fixture.coordinator.packageAdmissionHeld)
    }

    func testUnchangedSettingsVerificationLeavesFileAndEditCallbackAlone() async throws {
        let fixture = try makeFixture(installed: false)
        let settings = fixture.bindPermissionSettings()
        let originalFile = try SettingsFileAccess.fileFingerprint(at: settings.settingsFileURL)
        var didConfirm = false
        settings.onConfirmedSettingsEdit = { didConfirm = true }
        let payload = fixture.payload(version: fixture.originalVersion, hosts: [fixture.originalHost])

        _ = try await fixture.coordinator.installStyle(payload, replacing: false)

        XCTAssertEqual(try SettingsFileAccess.fileFingerprint(at: settings.settingsFileURL), originalFile)
        XCTAssertFalse(didConfirm)
    }

    func testARejectedPermissionCommitRemovesTheFreshPlacement() async throws {
        let fixture = try makeFixture(installed: false)
        let payload = fixture.payload(version: fixture.originalVersion, hosts: [fixture.originalHost])
        let originalConfig = fixture.coordinator.config
        defer { fixture.coordinator.commitNetworkDecisions = nil }
        fixture.coordinator.commitNetworkDecisions = { delta in
            XCTAssertTrue(fixture.coordinator.packageAdmissionHeld)
            XCTAssertEqual(try fixture.hosts(in: fixture.target), [fixture.originalHost])
            XCTAssertEqual(
                delta.changes,
                [.init(principal: fixture.principal, added: [fixture.originalHost], removed: [])]
            )
            throw CocoaError(.fileWriteNoPermission)
        }

        do {
            _ = try await fixture.coordinator.installStyle(payload, replacing: false)
            XCTFail("The rejected permission commit must fail the placement")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteNoPermission)
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.target.path))
        XCTAssertEqual(fixture.coordinator.config, originalConfig)
        XCTAssertFalse(fixture.coordinator.packageAdmissionHeld)
        XCTAssertFalse(
            try FileManager.default.contentsOfDirectory(atPath: fixture.shell.path)
                .contains { $0.hasPrefix(ShellStyleInstaller.stagingPrefix) }
        )
    }

    func testAnUpdateKeepsTheAllowForAContinuouslyDeclaredHost() async throws {
        let fixture = try makeFixture()
        let settings = fixture.bindPermissionSettings()
        try settings.allow([fixture.originalHost, fixture.updatedHost], for: fixture.principal)
        let payload = fixture.payload(
            version: fixture.updatedVersion,
            hosts: [fixture.originalHost, fixture.updatedHost]
        )
        let prepared = try await fixture.coordinator.prepareNetworkUpdate(
            .style(payload, catalog: nil), expected: fixture.receipt()
        )

        _ = try await fixture.coordinator.commitNetworkUpdate(prepared, confirmedEdits: false)

        let saved = try settings.savedPermissions()
        XCTAssertEqual(saved.decide(fixture.originalHost, for: fixture.principal), .allowed)
        XCTAssertEqual(saved.decide(fixture.updatedHost, for: fixture.principal), .notApproved)
    }
}

extension ShellNetworkUpdateTests.Fixture {
    func bindPermissionSettings(appMode: Bool = false) -> SettingsStore {
        let storage = SettingsFilePersistence(directory: root, startWatching: appMode, deferSaves: appMode)
        let settings = SettingsStore(persistence: storage, runtimeState: RuntimeStateStore(directory: root))
        coordinator.commitNetworkDecisions = { delta in
            try settings.commitPackageNetworkDecisions(delta)
        }
        return settings
    }
}

extension SettingsStore {
    fileprivate func allow(_ hosts: [String], for principal: ShellWidgetPrincipal) throws {
        var draft = toExport()
        draft.shellPermissions.setNetwork(.allowed, hosts: hosts, for: principal)
        try commitSettingsDraft(draft)
    }

    fileprivate func savedPermissions() throws -> ShellNetworkPermissions {
        let saved = try SettingsLuauDocument(Data(contentsOf: settingsFileURL)).export.shellPermissions
        return ShellNetworkPermissions(decisions: saved)
    }
}
