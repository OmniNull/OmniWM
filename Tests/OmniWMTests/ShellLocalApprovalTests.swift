// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ShellLocalApprovalTests: XCTestCase {
    @MainActor
    private struct Fixture {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let host = "api.example"
        let style = "clock"
        let version = "1.0.0"

        var origin: ShellStyleInstaller.Origin {
            .init(
                repository: ShellGitHubStyleSource.officialRepositoryID,
                kind: "style",
                path: "\(ShellGitHubStyleSource.folder)/\(style)"
            )
        }

        var official: ShellStyleInstaller.Receipt {
            .init(
                source: "github:\(ShellGitHubStyleSource.officialRepositoryName)@v\(version)",
                version: version,
                files: [:],
                origin: origin
            )
        }

        var thirdParty: ShellStyleInstaller.Receipt {
            let id = "\(origin.repository)/\(origin.path)"
            return .init(source: "catalog:\(id)", version: version, files: [:], catalog: id, origin: origin)
        }

        var own: ShellWidgetPrincipal {
            .init(role: .component, name: style, folder: folder.appendingPathComponent(style))
        }

        var principal: ShellWidgetPrincipal {
            ShellConsentIdentity(principal: own, receipt: thirdParty).principal
        }

        var program: ShellProviderApproval {
            .init(
                key: .init(
                    subject: .saved(principal), command: ["bin/clock", "--json"],
                    version: version, payload: ShellStyleInstaller.digest(Data(style.utf8))
                ),
                sha256: ShellStyleInstaller.digest(Data(host.utf8))
            )
        }

        var copied: ShellPermissionDecisions {
            var decisions = ShellPermissionDecisions()
            decisions.setNetwork(.allowed, hosts: [host], for: principal)
            decisions.setLink(.allowed, for: principal)
            decisions.setProgram(.allowed, for: program)
            return decisions
        }

        func settings() -> ShellPermissionSettings {
            let settings = ShellPermissionSettings(stateDirectory: folder)
            settings.setStyleReceipts([thirdParty])
            settings.apply(copied)
            return settings
        }

        var configDirectory: URL {
            folder.appendingPathComponent("config", isDirectory: true)
        }

        func store() -> SettingsStore {
            SettingsStore(
                persistence: SettingsFilePersistence(
                    directory: configDirectory,
                    startWatching: false,
                    deferSaves: false
                ),
                runtimeState: RuntimeStateStore(directory: folder)
            )
        }

        func remove() {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    func testCopiedAllowsNeedLocalApprovalAndConfirmationPublishesAfterSaving() {
        let fixture = Fixture()
        defer { fixture.remove() }
        let settings = fixture.settings()
        let runtime = ShellNetworkPermissions(decisions: settings.effectiveDecisions)
        assertPending(runtime, fixture)
        XCTAssertEqual(settings.export(), fixture.copied)

        var published: [ShellNetworkPermissions.Snapshot] = []
        settings.onDecisionsChange = { [weak settings] in
            guard let settings else { return }
            let effective = settings.effectiveDecisions
            XCTAssertEqual(fixture.settings().effectiveDecisions, effective)
            runtime.update(decisions: effective)
            published.append(runtime.snapshot)
        }
        settings.setNetwork(.allowed, hosts: [fixture.host.uppercased() + "."], for: fixture.principal)
        settings.setLink(.allowed, for: fixture.principal)
        settings.setProgram(.allowed, for: fixture.program)

        XCTAssertEqual(settings.export(), fixture.copied)
        XCTAssertEqual(
            published.map { $0.decide(fixture.host, for: fixture.principal) },
            [.allowed, .allowed, .allowed]
        )
        XCTAssertEqual(published.map { $0.links[fixture.principal] }, [nil, true, true])
        XCTAssertEqual(published.map { $0.decide(fixture.program) }, [.notApproved, .notApproved, .allowed])
        let anotherMac = Fixture()
        defer { anotherMac.remove() }
        assertPending(ShellNetworkPermissions(decisions: anotherMac.settings().effectiveDecisions), anotherMac)
    }

    func testPromptAnswersConfirmCopiedAllows() {
        let fixture = Fixture()
        defer { fixture.remove() }
        let settings = fixture.settings()
        let runtime = ShellNetworkPermissions(decisions: settings.effectiveDecisions)
        assertPending(runtime, fixture)
        var answered: Set<ShellPermissionPrompts.Key> = []
        let prompts = ShellPermissionPrompts(settings: settings, runtimePermissions: runtime) { request, answer in
            answered.insert(request.key)
            answer(true)
            return {}
        }
        let network = ShellNetworkApproval(
            key: .init(principal: fixture.principal, hosts: [fixture.host]), purpose: nil
        )

        prompts.update(network: [network], programs: [fixture.program], links: [fixture.principal])

        XCTAssertEqual(answered, [.network(network.key), .program(fixture.program.key), .link(fixture.principal)])
        XCTAssertTrue(prompts.pending.isEmpty)
        let effective = ShellNetworkPermissions(decisions: fixture.settings().effectiveDecisions)
        XCTAssertEqual(effective.decide(fixture.host, for: fixture.principal), .allowed)
        XCTAssertEqual(effective.decideLink(for: fixture.principal), true)
        XCTAssertEqual(effective.decide(fixture.program), .allowed)
    }

    func testSavedDeniesUserPackagesAndManagedPolicyKeepTheirPrecedence() {
        let fixture = Fixture()
        defer { fixture.remove() }
        let settings = fixture.settings()
        var copied = fixture.copied
        let blocked = "blocked.example"
        let managedAllowed = "managed.example"
        copied.setNetwork(.denied, hosts: [fixture.host], for: fixture.principal)
        copied.setNetwork(.allowed, hosts: [fixture.host], for: fixture.own)
        copied.setLink(.allowed, for: fixture.own)
        let ownProgram = ShellProviderApproval(
            principal: fixture.own, command: fixture.program.command, sha256: fixture.program.sha256
        )
        copied.setProgram(.allowed, for: ownProgram)
        copied.setNetwork(.allowed, hosts: [blocked, managedAllowed], for: fixture.principal)
        copied.setLink(.denied, for: fixture.principal)
        copied.setProgram(.denied, for: fixture.program)
        settings.apply(copied)

        var managed = ShellManagedPolicy()
        managed.allowedHosts = [fixture.host, managedAllowed]
        managed.blockedHosts = [blocked]
        let runtime = ShellNetworkPermissions(decisions: settings.effectiveDecisions, managed: managed)
        XCTAssertEqual(runtime.decide(fixture.host, for: fixture.principal), .denied)
        XCTAssertEqual(runtime.decide(fixture.host, for: fixture.own), .allowed)
        XCTAssertEqual(runtime.decideLink(for: fixture.own), true)
        XCTAssertEqual(runtime.decide(ownProgram), .allowed)
        XCTAssertEqual(runtime.decide(blocked, for: fixture.principal), .blocked)
        XCTAssertEqual(runtime.decide(managedAllowed, for: fixture.principal), .allowed)
        XCTAssertEqual(runtime.decideLink(for: fixture.principal), false)
        XCTAssertEqual(runtime.decide(fixture.program), .denied)

        managed.providersAllowed = false
        runtime.update(managed: managed)
        XCTAssertEqual(runtime.decide(fixture.program), .blocked)
    }

    func testAnOfficialStyleNeedsItsReceiptClassificationToKeepItsPortableAllow() {
        let fixture = Fixture()
        defer { fixture.remove() }
        let settings = fixture.settings()
        let runtime = ShellNetworkPermissions(decisions: settings.effectiveDecisions)
        settings.setStyleReceipts([])
        runtime.update(decisions: settings.effectiveDecisions)
        XCTAssertEqual(runtime.decide(fixture.host, for: fixture.principal), .notApproved)

        settings.setStyleReceipts([fixture.official])
        runtime.update(decisions: settings.effectiveDecisions)
        XCTAssertEqual(runtime.decide(fixture.host, for: fixture.principal), .allowed)

        settings.setStyleReceipts([fixture.thirdParty])
        runtime.update(decisions: settings.effectiveDecisions)
        XCTAssertEqual(runtime.decide(fixture.host, for: fixture.principal), .notApproved)
    }

    func testResetDenyAndReimportDoNotRestoreARevokedProof() {
        let fixture = Fixture()
        defer { fixture.remove() }
        let settings = fixture.settings()
        settings.setNetwork(.allowed, hosts: [fixture.host], for: fixture.principal)
        settings.setLink(.allowed, for: fixture.principal)
        settings.setProgram(.allowed, for: fixture.program)
        let approved = ShellNetworkPermissions(decisions: fixture.settings().effectiveDecisions)
        XCTAssertEqual(approved.decide(fixture.host, for: fixture.principal), .allowed)
        XCTAssertEqual(approved.decideLink(for: fixture.principal), true)
        XCTAssertEqual(approved.decide(fixture.program), .allowed)

        settings.setNetwork(nil, hosts: [fixture.host], for: fixture.principal)
        settings.setLink(.denied, for: fixture.principal)
        settings.resetProgram(fixture.program.key)

        assertPending(ShellNetworkPermissions(decisions: fixture.settings().effectiveDecisions), fixture)
    }

    func testPackageUpdateClearsProofOnlyForTheRemovedHost() throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let settings = fixture.store()
        let permissions = settings.shellPermissions
        permissions.setStyleReceipts([fixture.thirdParty])
        let retainedHost = "retained.example"
        let hosts = [fixture.host, retainedHost]
        var draft = settings.toExport()
        draft.shellPermissions.setNetwork(.allowed, hosts: hosts, for: fixture.principal)
        try settings.commitSettingsDraft(draft)
        permissions.setNetwork(.allowed, hosts: hosts, for: fixture.principal)
        let approved = ShellNetworkPermissions(decisions: permissions.effectiveDecisions)
        for host in hosts {
            XCTAssertEqual(approved.decide(host, for: fixture.principal), .allowed)
        }

        try settings.commitPackageNetworkDecisions(.comparing(
            [fixture.principal: Set(hosts)], with: [fixture.principal: [retainedHost]], retiredSessions: []
        ))

        let copied = ShellPermissionSettings(stateDirectory: fixture.folder)
        copied.setStyleReceipts([fixture.thirdParty])
        copied.apply(draft.shellPermissions)
        let runtime = ShellNetworkPermissions(decisions: copied.effectiveDecisions)
        XCTAssertEqual(runtime.decide(fixture.host, for: fixture.principal), .notApproved)
        XCTAssertEqual(runtime.decide(retainedHost, for: fixture.principal), .allowed)
    }

    func testAProgramDigestChangeNeedsAnotherLocalApproval() {
        let fixture = Fixture()
        defer { fixture.remove() }
        let settings = fixture.settings()
        settings.setProgram(.allowed, for: fixture.program)

        let replacement = ShellProviderApproval(
            key: fixture.program.key, sha256: ShellStyleInstaller.digest(Data(fixture.version.utf8))
        )
        var copied = fixture.copied
        copied.setProgram(.allowed, for: replacement)
        settings.apply(copied)

        let runtime = ShellNetworkPermissions(decisions: settings.effectiveDecisions)
        XCTAssertEqual(runtime.decide(replacement), .notApproved)
        settings.setProgram(.allowed, for: replacement)
        runtime.update(decisions: settings.effectiveDecisions)
        XCTAssertEqual(runtime.decide(replacement), .allowed)
        XCTAssertEqual(runtime.decide(fixture.program), .notApproved)
    }

    func testFailureToSaveProofLeavesCopiedAllowPending() throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        try Data(fixture.host.utf8).write(to: fixture.folder)
        let settings = fixture.settings()

        settings.setNetwork(.allowed, hosts: [fixture.host], for: fixture.principal)

        XCTAssertNotNil(settings.localApprovalError)
        XCTAssertEqual(settings.export(), fixture.copied)
        assertPending(ShellNetworkPermissions(decisions: settings.effectiveDecisions), fixture)
    }

    func testFailedRevocationRetriesWhenTheProofFileCanBeReplaced() throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let settings = fixture.settings()
        settings.setNetwork(.allowed, hosts: [fixture.host], for: fixture.principal)
        let approved = ShellNetworkPermissions(decisions: fixture.settings().effectiveDecisions)
        XCTAssertEqual(approved.decide(fixture.host, for: fixture.principal), .allowed)

        let fileManager = FileManager.default
        let proof = fixture.folder.appendingPathComponent(ShellLocalApprovals.fileName)
        let parked = fixture.folder.appendingPathComponent("parked-approvals")
        try fileManager.moveItem(at: proof, to: parked)
        try fileManager.createDirectory(at: proof, withIntermediateDirectories: false)
        settings.setNetwork(nil, hosts: [fixture.host], for: fixture.principal)

        XCTAssertNotNil(settings.localApprovalError)
        assertPending(ShellNetworkPermissions(decisions: settings.effectiveDecisions), fixture)

        try fileManager.removeItem(at: proof)
        try fileManager.moveItem(at: parked, to: proof)
        settings.apply(settings.export())

        XCTAssertNil(settings.localApprovalError)
        assertPending(ShellNetworkPermissions(decisions: fixture.settings().effectiveDecisions), fixture)
    }

    func testMalformedStartupSettingsDoNotEraseLocalProofs() throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let settings = fixture.settings()
        settings.setNetwork(.allowed, hosts: [fixture.host], for: fixture.principal)
        let approved = ShellNetworkPermissions(decisions: fixture.settings().effectiveDecisions)
        XCTAssertEqual(approved.decide(fixture.host, for: fixture.principal), .allowed)

        try FileManager.default.createDirectory(at: fixture.configDirectory, withIntermediateDirectories: true)
        try Data("return {".utf8).write(
            to: fixture.configDirectory.appendingPathComponent(SettingsFilePersistence.fileName)
        )
        let restarted = fixture.store()
        XCTAssertNotNil(restarted.configNotice)
        assertPending(ShellNetworkPermissions(decisions: restarted.shellPermissions.effectiveDecisions), fixture)

        let reopened = ShellNetworkPermissions(decisions: fixture.settings().effectiveDecisions)
        XCTAssertEqual(reopened.decide(fixture.host, for: fixture.principal), .allowed)
    }

    private func assertPending(
        _ runtime: ShellNetworkPermissions, _ fixture: Fixture, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(runtime.decide(fixture.host, for: fixture.principal), .notApproved, file: file, line: line)
        XCTAssertNil(runtime.decideLink(for: fixture.principal), file: file, line: line)
        XCTAssertEqual(runtime.decide(fixture.program), .notApproved, file: file, line: line)
    }
}
