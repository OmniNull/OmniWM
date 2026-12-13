// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class ShellNetworkCaseAliasTests: XCTestCase {
    func testAHostRemovedFromACaseAliasedWidgetAsksAgainWhenRestored() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let caseSensitive = try XCTUnwrap(
            fixture.shell.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                .volumeSupportsCaseSensitiveNames
        )
        let configured = caseSensitive ? fixture.widgetName : fixture.widgetName.capitalized
        let receipt = try fixture.installWidget()
        try fixture.placeBarWidget(named: configured)
        let coordinator = ShellConfigurationCoordinator(shellDirectory: fixture.shell)
        try await coordinator.ensureLoaded()

        let principal = fixture.principal(configured)
        let storage = SettingsFilePersistence(directory: fixture.shell, startWatching: false, deferSaves: false)
        let settings = SettingsStore(persistence: storage, runtimeState: RuntimeStateStore(directory: fixture.shell))
        var draft = settings.toExport()
        draft.shellPermissions.setNetwork(.allowed, hosts: [fixture.retained], for: principal)
        try settings.commitSettingsDraft(draft)
        let permissions = ShellNetworkPermissions(decisions: draft.shellPermissions)
        coordinator.commitNetworkDecisions = { delta in
            var draft = settings.toExport()
            draft.shellPermissions.removeNetworkAllows(delta)
            try settings.commitSettingsDraft(draft)
            permissions.update(decisions: draft.shellPermissions)
        }

        let url = try XCTUnwrap(URL(string: "https://\(fixture.retained)/"))
        let original = try fixture.barPolicy(named: configured, in: coordinator.config, permissions: permissions)
        XCTAssertEqual(original.decide(url), .allowed)
        let dropping = try await coordinator.prepareNetworkUpdate(
            fixture.widgetUpdate(version: fixture.droppedVersion, hosts: []), expected: receipt
        )
        XCTAssertTrue(dropping.delta.changes.contains(.init(
            principal: principal,
            added: [],
            removed: [fixture.retained]
        )))
        _ = try await coordinator.commitNetworkUpdate(dropping, confirmedEdits: false)
        let saved = try SettingsLuauDocument(Data(contentsOf: storage.fileURL)).export.shellPermissions
        XCTAssertFalse(saved.widgets.contains { $0.principal == principal })

        let installed = try XCTUnwrap(ShellStyleInstaller.receipt(in: fixture.widgetFolder))
        let returning = fixture.widgetUpdate(version: fixture.returningVersion, hosts: [fixture.retained])
        let restored = try await coordinator.prepareNetworkUpdate(returning, expected: installed)
        XCTAssertTrue(restored.delta.changes.contains(.init(
            principal: principal,
            added: [fixture.retained],
            removed: []
        )))
        _ = try await coordinator.commitNetworkUpdate(restored, confirmedEdits: false)
        let reloaded = try fixture.barPolicy(named: configured, in: coordinator.config, permissions: permissions)
        XCTAssertEqual(reloaded.decide(url), .notApproved)
    }

    func testFreshWidgetPlacementClearsTheConfiguredAliasAllow() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let caseSensitive = try XCTUnwrap(
            fixture.shell.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                .volumeSupportsCaseSensitiveNames
        )
        let configured = caseSensitive ? fixture.widgetName : fixture.widgetName.capitalized
        let principal = fixture.principal(configured)
        try fixture.placeBarWidget(named: configured)
        let coordinator = ShellConfigurationCoordinator(shellDirectory: fixture.shell)
        let storage = SettingsFilePersistence(directory: fixture.shell, startWatching: false, deferSaves: false)
        let settings = SettingsStore(persistence: storage, runtimeState: RuntimeStateStore(directory: fixture.shell))
        var draft = settings.toExport()
        draft.shellPermissions.setNetwork(.allowed, hosts: [fixture.retained], for: principal)
        try settings.commitSettingsDraft(draft)
        coordinator.commitNetworkDecisions = { try settings.commitPackageNetworkDecisions($0) }

        _ = try await coordinator.installWidget(
            fixture.widget(hosts: [fixture.retained]), version: fixture.originalVersion,
            catalog: fixture.catalog(for: fixture.originalVersion), expected: nil
        )

        let saved = try SettingsLuauDocument(Data(contentsOf: storage.fileURL)).export.shellPermissions
        let permissions = ShellNetworkPermissions(decisions: saved)
        let policy = try fixture.barPolicy(named: configured, in: coordinator.config, permissions: permissions)
        let url = try XCTUnwrap(URL(string: "https://\(fixture.retained)/"))
        XCTAssertEqual(policy.decide(url), .notApproved)
    }

    private struct Fixture {
        let shell = ShellStyleFixture.temporaryRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let widgetName = "network-case-alias-probe"
        let originalVersion = "1.0.0"
        let droppedVersion = "2.0.0"
        let returningVersion = "3.0.0"
        let retained = "alias.example"

        init() throws {
            try FileManager.default.createDirectory(at: shell, withIntermediateDirectories: true)
        }

        func cleanUp() {
            try? FileManager.default.removeItem(at: shell)
        }

        var widgetFolder: URL {
            shell.appendingPathComponent(origin.path, isDirectory: true)
        }

        private var origin: ShellStyleInstaller.Origin {
            .init(repository: 341, kind: "widget", path: "\(ShellStyleInstaller.widgetsFolder)/\(widgetName)")
        }

        func principal(_ name: String) -> ShellWidgetPrincipal {
            .init(role: .component, name: name, source: "origin:\(origin.repository)/\(origin.kind)/\(origin.path)")
        }

        func installWidget() throws -> ShellStyleInstaller.Receipt {
            _ = try ShellStyleInstaller.installWidget(
                widget(hosts: [retained]), version: originalVersion, into: shell, catalog: catalog(for: originalVersion)
            )
            return try XCTUnwrap(ShellStyleInstaller.receipt(in: widgetFolder))
        }

        func widgetUpdate(version: String, hosts: [String]) -> ShellPackageNetworkUpdate {
            .widget(widget(hosts: hosts), version: version, catalog: catalog(for: version))
        }

        func catalog(for version: String) -> ShellStyleInstaller.Catalog {
            .init(id: widgetName, kind: origin.kind, commit: version, origin: origin)
        }

        func widget(hosts: [String]) -> ShellStylePayload {
            let hosts = hosts.map(SettingsLuauValue.quoted).joined(separator: ", ")
            let manifest = "return { views = { 'bar' }, capabilities = { network = { \(hosts) } } }"
            return ShellStylePayload(name: widgetName, source: "github:example/network@main", files: [
                ShellStyleFile(path: ShellComponentCatalog.manifestName, data: Data(manifest.utf8), executable: false),
                ShellStyleFile(path: ShellComponentCatalog.sourceName, data: Data("return {}".utf8), executable: false)
            ], origin: origin)
        }

        func placeBarWidget(named name: String) throws {
            let config = """
            return { profiles = { ["\(ShellDefaults.profile)"] = { leading = { "\(name)" }, center = {}, trailing = {} } } }
            """
            try Data(config.utf8).write(to: shell.appendingPathComponent("shell.luau"), options: .atomic)
        }

        func barPolicy(named name: String, in config: ShellConfig, permissions: ShellNetworkPermissions) throws
            -> ShellHTTPPolicy
        {
            let sourceURL = try XCTUnwrap(config.resolvedWidget(name))
            XCTAssertTrue(ShellStyleInstaller.isSameItem(sourceURL.deletingLastPathComponent(), widgetFolder))
            let source = try ShellWidgetSourceLoader.build(.init(
                name: name, shellDirectory: shell, sourceURL: sourceURL,
                directories: config.directories, profile: config.profile
            ))
            return ShellHTTPPolicy.resolve(
                component: name, instances: source.components, descriptors: source.componentDescriptors,
                permissions: permissions
            )
        }
    }
}
