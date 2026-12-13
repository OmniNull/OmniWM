// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ShellNetworkUpdateTests: XCTestCase {
    func testReceiptChangedAfterPreviewPreventsPlacementAndReconciliation() async throws {
        let fixture = try makeFixture()
        let prepared = try await fixture.prepare()
        let editorVersion = "1.1.0"
        let editorPayload = fixture.payload(version: editorVersion, hosts: [fixture.originalHost])
        _ = try ShellStyleInstaller.install(editorPayload, into: fixture.shell, replacing: true)
        let editorReceipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: fixture.target))
        let observation = fixture.observe()

        await assertInstallerRejection(of: prepared, in: fixture, confirmedEdits: true)

        XCTAssertEqual(try ShellStyleInstaller.receipt(in: fixture.target), editorReceipt)
        XCTAssertEqual(editorReceipt.version, editorVersion)
        XCTAssertEqual(try fixture.hosts(in: fixture.target), [fixture.originalHost])
        XCTAssertFalse(observation.events.contains(.decision))
        XCTAssertFalse(observation.events.contains(.publication))
        XCTAssertFalse(fixture.coordinator.packageAdmissionHeld)
    }

    func testHostDeltaChangedAfterPreviewPreventsPlacementEvenWithConfirmedEdits() async throws {
        let fixture = try makeFixture()
        let prepared = try await fixture.prepare()
        let originalReceipt = try fixture.receipt()
        let editedHost = "local-edit.example"
        let editedSettings = fixture.rootSettings([editedHost])
        try editedSettings.write(to: fixture.settings(in: fixture.target), options: .atomic)
        let observation = fixture.observe()

        await assertInstallerRejection(of: prepared, in: fixture, confirmedEdits: true)

        XCTAssertEqual(try fixture.receipt(), originalReceipt)
        XCTAssertEqual(try Data(contentsOf: fixture.settings(in: fixture.target)), editedSettings)
        XCTAssertFalse(observation.events.contains(.decision))
        XCTAssertFalse(observation.events.contains(.publication))
        XCTAssertFalse(fixture.coordinator.packageAdmissionHeld)
    }

    func testRejectedDecisionWriteRestoresOriginalFilesAndReceipt() async throws {
        let fixture = try makeFixture()
        let prepared = try await fixture.prepare()
        let originalReceipt = try fixture.receipt()
        let originalConfig = fixture.coordinator.config
        let originalFiles = try ShellStyleRepository(folder: fixture.shell).files(of: fixture.style)
        var events: [Event] = []
        fixture.coordinator.onSave = { _ in events.append(.publication) }
        fixture.coordinator.onPackageAdmissionChange = { events.append($0 ? .hold : .resume) }
        defer { fixture.coordinator.commitNetworkDecisions = nil }
        fixture.coordinator.commitNetworkDecisions = { delta in
            events.append(.decision)
            XCTAssertTrue(fixture.coordinator.packageAdmissionHeld)
            XCTAssertEqual(delta, fixture.expectedDelta)
            XCTAssertEqual(try fixture.hosts(in: fixture.target), [fixture.updatedHost])
            XCTAssertEqual(try ShellStyleInstaller.receipt(in: fixture.target)?.version, fixture.updatedVersion)
            throw DecisionWriteError.rejected
        }

        do {
            _ = try await fixture.coordinator.commitNetworkUpdate(prepared, confirmedEdits: false)
            XCTFail("The rejected permission write must fail the update")
        } catch {
            XCTAssertEqual(error as? DecisionWriteError, .rejected)
        }

        XCTAssertEqual(try fixture.receipt(), originalReceipt)
        XCTAssertEqual(try ShellStyleRepository(folder: fixture.shell).files(of: fixture.style), originalFiles)
        XCTAssertEqual(fixture.coordinator.config, originalConfig)
        XCTAssertEqual(events, [.hold, .decision, .resume])
        XCTAssertFalse(fixture.coordinator.packageAdmissionHeld)
    }

    func testRefreshFailureKeepsPlacementAndReconcilesOnce() async throws {
        let fixture = try makeFixture()
        let prepared = try await fixture.prepare()
        var events: [Event] = []
        fixture.coordinator.onSave = { _ in events.append(.publication) }
        fixture.coordinator.onPackageAdmissionChange = { events.append($0 ? .hold : .resume) }
        defer { fixture.coordinator.commitNetworkDecisions = nil }
        fixture.coordinator.commitNetworkDecisions = { delta in
            events.append(.decision)
            XCTAssertTrue(fixture.coordinator.packageAdmissionHeld)
            XCTAssertEqual(delta, fixture.expectedDelta)
            XCTAssertEqual(try fixture.hosts(in: fixture.target), [fixture.updatedHost])
            try Data("return {".utf8).write(to: fixture.personalConfig, options: .atomic)
        }

        do {
            _ = try await fixture.coordinator.commitNetworkUpdate(prepared, confirmedEdits: false)
            XCTFail("The malformed configuration must fail the refresh")
        } catch {
            XCTAssertTrue(error is ShellBarLayout.Unreadable, "\(error)")
        }

        XCTAssertEqual(try ShellStyleInstaller.receipt(in: fixture.target)?.version, fixture.updatedVersion)
        XCTAssertEqual(try fixture.hosts(in: fixture.target), [fixture.updatedHost])
        XCTAssertEqual(events, [.hold, .decision, .resume])
        XCTAssertFalse(fixture.coordinator.packageAdmissionHeld)
    }

    func testWatcherAndCoordinatorKeepOldDeclarationsUntilDecisionCommit() async throws {
        let fixture = try makeFixture()
        let prepared = try await fixture.prepare()
        let originalReceipt = try fixture.receipt()
        var decisions = ShellPermissionDecisions()
        decisions.setNetwork(.allowed, hosts: [fixture.originalHost], for: fixture.principal)
        let permissions = ShellNetworkPermissions(decisions: decisions)
        let host = fixture.startHost(permissions: permissions)
        defer {
            fixture.coordinator.onPackageAdmissionChange = nil
            fixture.coordinator.commitNetworkDecisions = nil
            fixture.coordinator.onSave = nil
            host.stop()
        }
        addTeardownBlock { await ShellWidgetHost.flushRetiredWork() }
        XCTAssertEqual(host.widgets[fixture.widget]?.declaredHosts, [fixture.originalHost])
        XCTAssertEqual(host.config.trailing, [fixture.widget])

        var events: [Event] = []
        fixture.coordinator.onPackageAdmissionChange = { held in
            events.append(held ? .hold : .resume)
            if !held { host.resumeAfterNetworkUpdate() }
        }
        fixture.coordinator.commitNetworkDecisions = { delta in
            events.append(.decision)
            XCTAssertEqual(delta, fixture.expectedDelta)
            XCTAssertTrue(fixture.coordinator.packageAdmissionHeld)
            XCTAssertEqual(try fixture.hosts(in: fixture.target), [fixture.updatedHost])
            host.rescan()
            XCTAssertEqual(host.widgets[fixture.widget]?.declaredHosts, [fixture.originalHost])
            XCTAssertEqual(permissions.decide(fixture.originalHost, for: fixture.principal), .allowed)
            decisions.removeNetworkAllows(delta)
            permissions.update(decisions: decisions)
        }
        fixture.coordinator.onSave = { config in
            events.append(.publication)
            XCTAssertEqual(permissions.decide(fixture.originalHost, for: fixture.principal), .notApproved)
            XCTAssertEqual(config.leading, [fixture.widget])
            host.applyConfig(config)
            XCTAssertEqual(host.config.trailing, [fixture.widget])
        }

        let backup = try await fixture.coordinator.commitNetworkUpdate(prepared, confirmedEdits: false)

        XCTAssertEqual(host.widgets[fixture.widget]?.declaredHosts, [fixture.updatedHost])
        XCTAssertEqual(host.config.leading, [fixture.widget])
        XCTAssertEqual(permissions.decide(fixture.updatedHost, for: fixture.principal), .notApproved)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: XCTUnwrap(backup)), originalReceipt)
        XCTAssertEqual(events, [.hold, .decision, .publication, .resume])
        XCTAssertFalse(fixture.coordinator.packageAdmissionHeld)
    }

    func testReconciliationRemovesCanonicalAllowDuplicatesAndKeepsDenialsAndSiblingAllows() {
        let origin = "origin:284/style/styles/network-update-test"
        let retired = "retired.example"
        let retained = "retained.example"
        let added = "new.example"
        let alternateSpelling = retired.uppercased() + "."
        let first = ShellPermissionDecisions.Widget(
            role: .component, name: "updater", source: origin, allowed: [alternateSpelling, retained],
            denied: [alternateSpelling]
        )
        let duplicate = ShellPermissionDecisions.Widget(
            role: first.role, name: first.name, source: first.source, allowed: [retired]
        )
        let sibling = ShellPermissionDecisions.Widget(
            role: first.role, name: "sibling", source: first.source, allowed: [retired]
        )
        var decisions = ShellPermissionDecisions()
        decisions.widgets = [first, duplicate, sibling]
        let delta = ShellNetworkHostDelta(changes: [
            .init(principal: first.principal, added: [added], removed: [retired])
        ])

        decisions.removeNetworkAllows(delta)

        var expected = first
        expected.allowed = [retained]
        XCTAssertEqual(decisions.widgets, [expected, sibling])
        let runtime = ShellNetworkPermissions(decisions: decisions)
        XCTAssertEqual(runtime.decide(retired, for: first.principal), .denied)
        XCTAssertEqual(runtime.decide(retained, for: first.principal), .allowed)
        XCTAssertEqual(runtime.decide(added, for: first.principal), .notApproved)
        XCTAssertEqual(runtime.decide(retired, for: sibling.principal), .allowed)
    }

    func testAHostReintroducedByALaterUpdateNeedsApprovalAgain() async throws {
        let fixture = try makeFixture()
        let prepared = try await fixture.prepare()
        var decisions = ShellPermissionDecisions()
        decisions.setNetwork(.allowed, hosts: [fixture.originalHost], for: fixture.principal)
        let permissions = ShellNetworkPermissions(decisions: decisions)
        fixture.coordinator.commitNetworkDecisions = { delta in
            decisions.removeNetworkAllows(delta)
            permissions.update(decisions: decisions)
        }
        defer { fixture.coordinator.commitNetworkDecisions = nil }
        let url = try XCTUnwrap(URL(string: "https://\(fixture.originalHost)/"))
        let policy = ShellHTTPPolicy.widget(fixture.principal, hosts: [fixture.originalHost], permissions: permissions)
        XCTAssertEqual(policy.decide(url), .allowed)

        _ = try await fixture.coordinator.commitNetworkUpdate(prepared, confirmedEdits: false)
        let returning = fixture.payload(version: fixture.returningVersion, hosts: [fixture.originalHost])
        let restored = try await fixture.coordinator.prepareNetworkUpdate(
            .style(returning, catalog: nil), expected: fixture.receipt()
        )
        XCTAssertEqual(restored.delta.changes, [
            .init(principal: fixture.principal, added: [fixture.originalHost], removed: [fixture.updatedHost])
        ])
        _ = try await fixture.coordinator.commitNetworkUpdate(restored, confirmedEdits: false)

        XCTAssertEqual(try fixture.hosts(in: fixture.target), [fixture.originalHost])
        XCTAssertEqual(policy.decide(url), .notApproved)
    }

    func testUpdateRetiresPendingApprovalWithNoSavedDecision() async throws {
        let fixture = try makeFixture()
        let prepared = try await fixture.prepare()
        let settings = ShellPermissionSettings()
        let initialDecisions = settings.decisions
        let permissions = ShellNetworkPermissions(decisions: initialDecisions)
        let host = fixture.startHost(permissions: permissions)
        defer {
            fixture.coordinator.onPackageAdmissionChange = nil
            fixture.coordinator.commitNetworkDecisions = nil
            host.stop()
        }
        addTeardownBlock { await ShellWidgetHost.flushRetiredWork() }
        var answer: (@MainActor (Bool) -> Void)?
        let prompts = ShellPermissionPrompts(settings: settings, runtimePermissions: permissions) { _, respond in
            answer = respond
            return {}
        }
        prompts.observe(host)
        let approval = ShellNetworkApproval(
            key: .init(principal: fixture.principal, hosts: [fixture.originalHost]), purpose: nil
        )
        host.recordNetworkApprovals([approval])
        XCTAssertEqual(prompts.active, .network(approval))
        let obsoleteAnswer = try XCTUnwrap(answer)
        fixture.coordinator.onPackageAdmissionChange = { held in
            if !held {
                permissions.invalidateApprovalDeliveries()
                host.resumeAfterNetworkUpdate()
            }
            prompts.setNetworkAdmissionHeld(held)
        }
        fixture.coordinator.commitNetworkDecisions = { delta in
            var decisions = settings.decisions
            decisions.removeNetworkAllows(delta)
            XCTAssertEqual(decisions, initialDecisions)
            XCTAssertEqual(prompts.pending, [.network(approval)])
            host.retireNetworkApprovals(delta)
            XCTAssertTrue(prompts.pending.isEmpty)
        }

        _ = try await fixture.coordinator.commitNetworkUpdate(prepared, confirmedEdits: false)
        obsoleteAnswer(true)
        host.recordNetworkApprovals([approval])

        XCTAssertEqual(settings.decisions, initialDecisions)
        XCTAssertTrue(host.networkApprovals.isEmpty)
        XCTAssertTrue(prompts.pending.isEmpty)
    }

    fileprivate enum Event: Equatable {
        case hold, decision, publication, resume
    }

    private enum DecisionWriteError: Error, Equatable {
        case rejected
    }

    fileprivate final class Observation {
        var events: [Event] = []
    }

    private func assertInstallerRejection(
        of prepared: ShellPreparedNetworkUpdate, in fixture: Fixture, confirmedEdits: Bool
    ) async {
        do {
            _ = try await fixture.coordinator.commitNetworkUpdate(prepared, confirmedEdits: confirmedEdits)
            XCTFail("An update prepared against stale inputs must be refused")
        } catch {
            XCTAssertTrue(error is ShellStyleInstaller.Failure, "\(error)")
        }
    }

    func makeFixture(installed: Bool = true) throws -> Fixture {
        let root = ShellStyleFixture.temporaryRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try Fixture(root: root, installed: installed)
    }
}

extension ShellNetworkUpdateTests {
    @MainActor
    struct Fixture {
        let style = "network-update-test"
        let widget = "network-update-probe"
        let originalVersion = "1.0.0"
        let updatedVersion = "2.0.0"
        let returningVersion = "3.0.0"
        let originalHost = "original.example"
        let updatedHost = "updated.example"
        let repository: Int64 = 284
        let source = "github:fixture/network-update"
        let root: URL
        let coordinator: ShellConfigurationCoordinator
        init(root: URL, installed: Bool) throws {
            self.root = root
            coordinator = ShellConfigurationCoordinator(shellDirectory: ShellWidgetHost.shellDirectory(in: root))
            try FileManager.default.createDirectory(at: shell, withIntermediateDirectories: true)
            if installed {
                _ = try ShellStyleInstaller.install(
                    payload(version: originalVersion, hosts: [originalHost]), into: shell, replacing: false
                )
            }
            let selected = installed ? style : ShellDefaults.profile
            try Data("return { profile = \"\(selected)\" }".utf8).write(to: personalConfig)
        }

        var shell: URL {
            coordinator.shellDirectory
        }

        var target: URL {
            shell.appendingPathComponent(style, isDirectory: true)
        }

        var personalConfig: URL {
            shell.appendingPathComponent("shell.luau")
        }

        var repositoryPath: String {
            "styles/\(style)"
        }

        var principal: ShellWidgetPrincipal {
            principal(repository: repository)
        }

        func principal(repository: Int64) -> ShellWidgetPrincipal {
            ShellWidgetPrincipal(role: .bar, name: widget, source: "origin:\(repository)/style/\(repositoryPath)")
        }

        var expectedDelta: ShellNetworkHostDelta {
            ShellNetworkHostDelta(changes: [
                .init(principal: principal, added: [updatedHost], removed: [originalHost])
            ])
        }

        func payload(
            version: String, hosts: [String], source: String? = nil, repository: Int64? = nil
        ) -> ShellStylePayload {
            let folder = "\(ShellStyleInstaller.widgetsFolder)/\(widget)"
            let names = "{ \"\(widget)\" }"
            let leading = version == updatedVersion ? names : "{}"
            let trailing = version == updatedVersion ? "{}" : names
            return ShellStylePayload(
                name: style, source: source ?? self.source,
                files: [
                    ShellStyleFile(path: ShellStyleManifest.fileName, data: Data("""
                    return {
                        format = \(ShellStyleManifest.format), api = \(ShellStyleManifest.api), name = "\(style)",
                        version = "\(version)", title = "Network Update", summary = "Network update fixture."
                    }
                    """.utf8), executable: false),
                    ShellStyleFile(
                        path: "shell.luau",
                        data: Data("return { leading = \(leading), trailing = \(trailing), center = {} }".utf8),
                        executable: false
                    ),
                    ShellStyleFile(
                        path: "\(folder)/init.luau",
                        data: Data("function render() return ui.box{} end".utf8), executable: false
                    ),
                    ShellStyleFile(
                        path: "\(folder)/\(ShellRootSettings.fileName)",
                        data: rootSettings(hosts),
                        executable: false
                    )
                ],
                origin: .init(repository: repository ?? self.repository, kind: "style", path: repositoryPath)
            )
        }

        func rootSettings(_ hosts: [String]) -> Data {
            let values = hosts.map { "\"\($0)\"" }.joined(separator: ", ")
            return Data("return { capabilities = { network = { \(values) } } }".utf8)
        }

        func settings(in layer: URL) -> URL {
            layer.appendingPathComponent("\(ShellStyleInstaller.widgetsFolder)/\(widget)/\(ShellRootSettings.fileName)")
        }

        func hosts(in layer: URL) throws -> [String] {
            try ShellRootSettings.load(widget, folder: settings(in: layer).deletingLastPathComponent()).network
        }

        func receipt() throws -> ShellStyleInstaller.Receipt {
            try XCTUnwrap(ShellStyleInstaller.receipt(in: target))
        }

        func prepare() async throws -> ShellPreparedNetworkUpdate {
            try await coordinator.ensureLoaded()
            let prepared = try await coordinator.prepareNetworkUpdate(
                .style(payload(version: updatedVersion, hosts: [updatedHost]), catalog: nil), expected: receipt()
            )
            XCTAssertEqual(prepared.delta, expectedDelta)
            XCTAssertFalse(prepared.editedLocally)
            return prepared
        }

        func startHost(permissions: ShellNetworkPermissions) -> ShellWidgetHost {
            let host = ShellWidgetHost(
                configDirectory: root, configurationCoordinator: coordinator,
                resources: ShellResources(motion: MotionPolicy(animationsEnabled: false)),
                resourceStore: ShellResourceStore(directory: root.appendingPathComponent("resources")),
                permissions: permissions, world: { ShellWorldData() }, vars: { [:] }, bars: { [:] },
                onLayoutChange: {}, onCommand: { _, _ in }, onMenu: { _ in },
                onPreview: { _ in }, onDrag: { _ in }, onPopoutChange: {}, onTitleDemandChange: { _ in }
            )
            host.start()
            return host
        }

        fileprivate func observe() -> Observation {
            let observation = Observation()
            coordinator.onSave = { _ in observation.events.append(.publication) }
            coordinator.onPackageAdmissionChange = { observation.events.append($0 ? .hold : .resume) }
            coordinator.commitNetworkDecisions = { _ in observation.events.append(.decision) }
            return observation
        }
    }
}
