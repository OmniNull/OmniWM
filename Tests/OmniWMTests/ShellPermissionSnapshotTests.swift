// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ShellPermissionSnapshotTests: XCTestCase {
    private let principal = ShellWidgetPrincipal(role: .component, name: "converter", source: "/shell/converter")

    private func approval(_ digest: String = "first", command: [String] = ["provider.pl"]) -> ShellProviderApproval {
        ShellProviderApproval(principal: principal, command: command, sha256: digest)
    }

    func testProgramConsentBindsTheSourceCommandAndExecutableDigest() {
        let permissions = ShellNetworkPermissions()
        XCTAssertEqual(permissions.decide(approval()), .notApproved)
        var decisions = ShellPermissionDecisions()
        decisions.setProgram(.allowed, for: approval())
        XCTAssertTrue(permissions.update(decisions: decisions))
        XCTAssertEqual(permissions.decide(approval()), .allowed)
        XCTAssertEqual(permissions.decide(approval("changed")), .notApproved)
        XCTAssertEqual(permissions.decide(approval(command: ["provider.pl", "new-argument"])), .notApproved)
        let other = ShellProviderApproval(
            principal: .init(role: .component, name: principal.name, source: "/other/converter"),
            command: ["provider.pl"], sha256: "first"
        )
        XCTAssertEqual(permissions.decide(other), .notApproved)
        XCTAssertEqual(permissions.approvedDigest(for: approval().key), "first")
    }

    func testProgramDenialAndManagedDisableOverrideAnApprovedDigest() {
        var decisions = ShellPermissionDecisions()
        decisions.setProgram(.allowed, for: approval())
        let permissions = ShellNetworkPermissions(decisions: decisions)
        var managed = ShellManagedPolicy()
        managed.providersAllowed = false
        XCTAssertTrue(permissions.update(managed: managed))
        XCTAssertEqual(permissions.decide(approval()), .blocked)
        XCTAssertNil(permissions.approvedDigest(for: approval().key))
        XCTAssertTrue(permissions.update(managed: ShellManagedPolicy()))
        decisions.setProgram(.denied, for: approval())
        XCTAssertTrue(permissions.update(decisions: decisions))
        XCTAssertEqual(permissions.decide(approval()), .denied)
        XCTAssertEqual(permissions.decide(approval("changed")), .denied)
        decisions.setProgram(nil, for: approval())
        XCTAssertTrue(permissions.update(decisions: decisions))
        XCTAssertEqual(permissions.decide(approval()), .notApproved)
    }

    func testManagedProgramConsentBindsBothVersionAndPayload() {
        let original = approval()
        let version = "1.0.0"
        let payload = "original installed payload"
        let key = ShellProviderApproval.Key(
            subject: original.key.subject, command: original.command, version: version, payload: payload
        )
        var decisions = ShellPermissionDecisions()
        decisions.setProgram(.allowed, for: ShellProviderApproval(key: key, sha256: original.sha256))
        let permissions = ShellNetworkPermissions(decisions: decisions)

        let identicalInstall = ShellProviderApproval.Key(
            subject: original.key.subject, command: original.command, version: version, payload: payload
        )
        XCTAssertEqual(permissions.decide(identicalInstall, sha256: original.sha256), .allowed)
        XCTAssertEqual(permissions.approvedDigest(for: identicalInstall), original.sha256)

        let newer = ShellProviderApproval.Key(
            subject: original.key.subject, command: original.command, version: "2.0.0", payload: payload
        )
        let edited = ShellProviderApproval.Key(
            subject: original.key.subject, command: original.command, version: version, payload: "changed payload"
        )
        for changed in [newer, edited, original.key] {
            XCTAssertEqual(permissions.decide(changed, sha256: original.sha256), .notApproved)
            XCTAssertNil(permissions.approvedDigest(for: changed))
        }
    }

    func testResettingOnePayloadLeavesAnotherVersionAndPayloadInSettings() throws {
        let original = approval()
        let firstVersion = "1.0.0"
        let firstPayload = "original installed payload"
        let first = ShellProviderApproval.Key(
            subject: original.key.subject, command: original.command, version: firstVersion, payload: firstPayload
        )
        let edited = ShellProviderApproval.Key(
            subject: original.key.subject, command: original.command, version: firstVersion, payload: "changed payload"
        )
        let newer = ShellProviderApproval.Key(
            subject: original.key.subject, command: original.command, version: "2.0.0", payload: firstPayload
        )
        var configured = SettingsExport.defaults()
        for key in [first, edited, newer] {
            configured.shellPermissions.setProgram(
                .allowed,
                for: ShellProviderApproval(key: key, sha256: original.sha256)
            )
        }
        let document = try SettingsLuauDocument(SettingsLuauDocument.initialSource(configured))
        XCTAssertEqual(document.export.shellPermissions.programs.map(\.key), [first, edited, newer])
        var desired = document.export
        desired.shellPermissions.removeProgram(edited)
        let patch = try document.edit(from: document.export, to: desired)

        let saved = try SettingsLuauDocument(patch.source).export.shellPermissions
        XCTAssertEqual(saved.programs.map(\.key), [first, newer])
        XCTAssertEqual(ShellNetworkPermissions(decisions: saved).decide(edited, sha256: original.sha256), .notApproved)
    }

    func testProgramServiceAndManagedOnlyChangesAdvanceTheSnapshotRevision() {
        let permissions = ShellNetworkPermissions()
        var decisions = ShellPermissionDecisions()
        var revision = permissions.snapshot.revision
        decisions.setProgram(.allowed, for: approval())
        XCTAssertTrue(permissions.update(decisions: decisions))
        XCTAssertGreaterThan(permissions.snapshot.revision, revision)
        revision = permissions.snapshot.revision
        decisions.services.lyrics = false
        XCTAssertTrue(permissions.update(decisions: decisions))
        XCTAssertGreaterThan(permissions.snapshot.revision, revision)
        revision = permissions.snapshot.revision
        var managed = ShellManagedPolicy()
        managed.providersAllowed = false
        XCTAssertTrue(permissions.update(managed: managed))
        XCTAssertGreaterThan(permissions.snapshot.revision, revision)
        revision = permissions.snapshot.revision
        managed.blockedServices = [.weather]
        XCTAssertTrue(permissions.update(managed: managed))
        XCTAssertGreaterThan(permissions.snapshot.revision, revision)
        revision = permissions.snapshot.revision
        XCTAssertFalse(permissions.update(decisions: decisions, managed: managed))
        XCTAssertEqual(permissions.snapshot.revision, revision)
    }

    func testBuiltInsDefaultOnAndRestrictEveryURLToTheirFixedHTTPSHosts() throws {
        let permissions = ShellNetworkPermissions()
        for service in ShellBuiltInService.allCases {
            XCTAssertEqual(permissions.access(service), .ok)
            for host in service.hosts {
                XCTAssertTrue(permissions.permits(try XCTUnwrap(URL(string: "https://\(host)/api")), service: service))
                XCTAssertFalse(permissions.permits(try XCTUnwrap(URL(string: "http://\(host)/api")), service: service))
                XCTAssertFalse(permissions.permits(
                    try XCTUnwrap(URL(string: "https://user:password@\(host)/api")), service: service
                ))
            }
            XCTAssertFalse(permissions.permits(try XCTUnwrap(URL(string: "https://unknown.example")), service: service))
        }
    }

    func testBuiltInTogglesAndManagedHostRestrictionsApplyWithoutWidgetGrants() {
        var decisions = ShellPermissionDecisions()
        decisions.services.lyrics = false
        let permissions = ShellNetworkPermissions(decisions: decisions)
        XCTAssertEqual(permissions.access(.lyrics), .off)
        XCTAssertEqual(permissions.access(.weather), .ok)
        var managed = ShellManagedPolicy()
        managed.blockedHosts = ["lrclib.net"]
        XCTAssertTrue(permissions.update(managed: managed))
        XCTAssertEqual(permissions.access(.lyrics), .blocked)
        managed.blockedHosts = []
        managed.onlyAllowedHosts = true
        managed.allowedHosts = ["lrclib.net", "api.open-meteo.com"]
        XCTAssertTrue(permissions.update(managed: managed))
        XCTAssertEqual(permissions.access(.weather), .blocked)
        managed.allowedHosts.insert("geocoding-api.open-meteo.com")
        XCTAssertTrue(permissions.update(managed: managed))
        XCTAssertEqual(permissions.access(.weather), .ok)
        managed.blockedServices = [.weather]
        XCTAssertTrue(permissions.update(managed: managed))
        XCTAssertEqual(permissions.access(.weather), .blocked)
    }

    func testSettingsMutationsPublishProgramAndServiceDecisions() {
        let settings = ShellPermissionSettings()
        var changes = 0
        settings.onDecisionsChange = { changes += 1 }
        settings.setProgram(.allowed, for: approval())
        settings.setServiceEnabled(false, service: .weather)
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(settings.decisions.programs.first?.sha256, "first")
        XCTAssertFalse(settings.decisions.services.weather)
        settings.setServiceEnabled(false, service: .weather)
        XCTAssertEqual(changes, 2)
    }

    func testDuplicateProgramRecordsCannotOverrideADenial() throws {
        var decisions = ShellPermissionDecisions()
        decisions.setProgram(.denied, for: approval())
        var allowed = try XCTUnwrap(decisions.programs.first)
        allowed.denied = false
        decisions.programs.append(allowed)
        XCTAssertEqual(ShellNetworkPermissions(decisions: decisions).decide(approval()), .denied)
        decisions.programs.reverse()
        XCTAssertEqual(ShellNetworkPermissions(decisions: decisions).decide(approval()), .denied)
    }

    func testProviderApprovalEventsCoalesceAndPreserveAChangedDigest() async {
        let delivered = expectation(description: "provider approvals reach the main-actor registry")
        var approvals: [ShellProviderApproval] = []
        let outbox = ShellWidgetOutbox { batch in
            approvals += batch["test"]?.serviceEffects?.providers ?? []
            delivered.fulfill()
        }
        outbox.providerApproval(name: "test", generation: 1, approval: approval())
        outbox.providerApproval(name: "test", generation: 1, approval: approval())
        outbox.providerApproval(name: "test", generation: 1, approval: approval("changed"))
        await fulfillment(of: [delivered], timeout: failureBound)
        XCTAssertEqual(approvals, [approval(), approval("changed")])
    }
}
