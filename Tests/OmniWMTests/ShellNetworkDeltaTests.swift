// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

final class ShellNetworkDeltaTests: XCTestCase {
    func testMovingAHostBetweenComponentsChangesEachPrincipal() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let before = fixture.style(version: fixture.firstVersion, components: [
            fixture.first: [fixture.moved, fixture.retained],
            fixture.second: [fixture.retained]
        ])
        let after = fixture.style(version: fixture.secondVersion, components: [
            fixture.first: [fixture.retained],
            fixture.second: [fixture.retained, fixture.moved]
        ])
        let expected = try fixture.installStyle(before)
        let prepared = try ShellStyleInstaller.prepareNetworkUpdate(
            .style(after, catalog: nil), expected: expected, in: fixture.shell
        )
        XCTAssertEqual(prepared.delta.changes, [
            .init(principal: fixture.principal(fixture.first), added: [], removed: [fixture.moved]),
            .init(principal: fixture.principal(fixture.second), added: [fixture.moved], removed: [])
        ])
        XCTAssertFalse(prepared.editedLocally)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: fixture.styleFolder), expected)
        XCTAssertTrue(try fixture.staging(in: fixture.shell).isEmpty)
    }

    func testAnEnabledOverrideInAnotherProfileKeepsTheSharedWidgetsHost() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let expected = try fixture.installWidget(fixture.widget(hosts: [fixture.retained]))
        let update = fixture.widgetUpdate(hosts: [])
        let otherProfile = "other"
        try FileManager.default.createDirectory(
            at: fixture.shell.appendingPathComponent(otherProfile), withIntermediateDirectories: true
        )
        try fixture.writeOverride(to: otherProfile, enabled: true)
        let retained = try ShellStyleInstaller.prepareNetworkUpdate(update, expected: expected, in: fixture.shell)
        XCTAssertTrue(retained.delta.changes.isEmpty)

        try fixture.writeOverride(to: otherProfile, enabled: false)
        let removed = try ShellStyleInstaller.prepareNetworkUpdate(update, expected: expected, in: fixture.shell)
        XCTAssertEqual(removed.delta.changes, [
            .init(principal: fixture.widgetPrincipal, added: [], removed: [fixture.retained])
        ])
        XCTAssertThrowsError(
            try ShellStyleInstaller.swapNetworkPackage(.update(retained, confirmedEdits: false), in: fixture.shell)
        )
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: fixture.widgetFolder), expected)
    }

    func testAStylesOwnShellLayerCannotGrantAnInstanceOverride() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let profile = """
        return { island = { components = {
            { id = "widget", widget = "\(fixture.first)", capabilities = { network = { "\(fixture.retained)" } } }
        } } }
        """
        let old = fixture.style(
            version: fixture.firstVersion, components: [fixture.first: [fixture.retained]], profile: profile
        )
        let new = fixture.style(version: fixture.secondVersion, components: [fixture.first: []], profile: profile)
        let expected = try fixture.installStyle(old)
        let prepared = try ShellStyleInstaller.prepareNetworkUpdate(
            .style(new, catalog: nil), expected: expected, in: fixture.shell
        )
        XCTAssertEqual(prepared.delta.changes, [
            .init(principal: fixture.principal(fixture.first), added: [], removed: [fixture.retained])
        ])
    }

    func testOldLegacyHostsDoNotSuppressAdditionsUnderTheRecordedOrigin() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let old = fixture.style(
            version: fixture.firstVersion, components: [fixture.first: [fixture.retained]], legacy: true
        )
        let new = fixture.style(version: fixture.secondVersion, components: [fixture.first: [fixture.retained]])
        let expected = try fixture.installStyle(old)
        let prepared = try ShellStyleInstaller.prepareNetworkUpdate(
            .style(new, catalog: nil), expected: expected, in: fixture.shell
        )
        XCTAssertEqual(prepared.delta.changes, [
            .init(principal: fixture.principal(fixture.first), added: [fixture.retained], removed: [])
        ])
        let oldFolder = fixture.styleFolder.appendingPathComponent("widgets/\(fixture.first)", isDirectory: true)
        let stamp = try SettingsFileAccess.fileFingerprint(
            at: fixture.styleFolder.appendingPathComponent(ShellStyleInstaller.receiptName)
        )
        XCTAssertEqual(prepared.delta.retiredSessions, [
            .session(ShellWidgetPrincipal(role: .component, name: fixture.first, folder: oldFolder), stamp)
        ])
    }

    func testSwapCanBeRolledBackThenFinalizedFromTheSamePreparedUpdate() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let expected = try fixture.installWidget(fixture.widget(hosts: [fixture.retained]))
        let prepared = try ShellStyleInstaller.prepareNetworkUpdate(
            fixture.widgetUpdate(hosts: [fixture.moved]), expected: expected, in: fixture.shell
        )
        let reversed = try ShellStyleInstaller.swapNetworkPackage(
            .update(prepared, confirmedEdits: false),
            in: fixture.shell
        )
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: reversed.staging), expected)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: reversed.target)?.version, fixture.secondVersion)
        try reversed.rollback()
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: fixture.widgetFolder), expected)

        let successful = try ShellStyleInstaller.swapNetworkPackage(
            .update(prepared, confirmedEdits: false),
            in: fixture.shell
        )
        let backup = try XCTUnwrap(successful.finalize())
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: backup), expected)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: fixture.widgetFolder)?.version, fixture.secondVersion)
        XCTAssertTrue(try fixture.staging(in: fixture.widgetFolder.deletingLastPathComponent()).isEmpty)
    }

    func testABarComponentHasAStableNetworkDeclarationWithoutAnIsland() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let payload = fixture.style(
            version: fixture.firstVersion,
            components: [fixture.first: [fixture.retained.uppercased() + "."]],
            profile: "return { leading = { '\(fixture.first)' } }"
        )
        _ = try fixture.installStyle(payload)
        let config = try ShellProfiles.config(profile: fixture.styleName, in: fixture.shell)
        XCTAssertNil(config.island)
        let declarations = try ShellNetworkDeclarations.load(in: fixture.shell, configuration: config)
        XCTAssertEqual(declarations.map(\.principal), [fixture.principal(fixture.first)])
        XCTAssertEqual(declarations.first?.declaredHosts, [fixture.retained])
        XCTAssertTrue(declarations.first?.overrideHosts.isEmpty == true)
    }

    func testAnInvalidStagedManifestCannotReplaceAnInstalledPackage() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let expected = try fixture.installStyle(
            fixture.style(version: fixture.firstVersion, components: [fixture.first: [fixture.retained]])
        )
        let prefix = "widgets/\(fixture.first)/"
        let before = fixture.style(version: fixture.secondVersion, components: [:])
        let invalid = ShellStylePayload(
            name: before.name, source: before.source, files: before.files + [
                fixture.file(prefix + ShellComponentCatalog.manifestName, "return { views = true }"),
                fixture.file(prefix + ShellComponentCatalog.sourceName, "return {}")
            ], origin: before.origin
        )
        XCTAssertThrowsError(try ShellStyleInstaller.prepareNetworkUpdate(
            .style(invalid, catalog: nil), expected: expected, in: fixture.shell
        ))
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: fixture.styleFolder), expected)
        XCTAssertTrue(try fixture.staging(in: fixture.shell).isEmpty)
    }

    private struct Fixture {
        let shell: URL
        let styleName = "network-style"
        let widgetName = "network-projection-widget"
        let first = "first"
        let second = "second"
        let moved = "move.example"
        let retained = "retain.example"
        let repositoryID: Int64 = 341
        let firstVersion = "1.0.0"
        let secondVersion = "2.0.0"
        let source = "github:example/network@main"

        var styleFolder: URL {
            shell.appendingPathComponent(styleName, isDirectory: true)
        }

        var widgetFolder: URL {
            shell.appendingPathComponent("widgets/\(widgetName)", isDirectory: true)
        }

        var widgetOrigin: ShellStyleInstaller.Origin {
            .init(repository: repositoryID, kind: "widget", path: "widgets/\(widgetName)")
        }

        var widgetCatalog: ShellStyleInstaller.Catalog {
            .init(id: widgetName, kind: widgetOrigin.kind, commit: secondVersion, origin: widgetOrigin)
        }

        var widgetPrincipal: ShellWidgetPrincipal {
            principal(widgetName, origin: widgetOrigin)
        }

        init() throws {
            shell = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: shell, withIntermediateDirectories: true)
        }

        func cleanUp() {
            try? FileManager.default.removeItem(at: shell)
        }

        func style(
            version: String, components: [String: [String]], profile: String? = nil, legacy: Bool = false
        ) -> ShellStylePayload {
            let origin = ShellStyleInstaller.Origin(
                repository: repositoryID,
                kind: "style",
                path: "styles/\(styleName)"
            )
            var files = [file(ShellStyleManifest.fileName, """
            return {
                format = \(ShellStyleManifest.format), api = \(ShellStyleManifest.api), name = "\(styleName)",
                title = "Network Style", summary = "Network declarations", version = "\(version)"
            }
            """)]
            for (name, hosts) in components.sorted(by: { $0.key < $1.key }) {
                files += component(hosts: hosts, under: "widgets/\(name)/")
            }
            if let profile { files.append(file("shell.luau", profile)) }
            return ShellStylePayload(name: styleName, source: source, files: files, origin: legacy ? nil : origin)
        }

        func widget(hosts: [String]) -> ShellStylePayload {
            ShellStylePayload(name: widgetName, source: source, files: component(hosts: hosts), origin: widgetOrigin)
        }

        func widgetUpdate(hosts: [String]) -> ShellPackageNetworkUpdate {
            .widget(widget(hosts: hosts), version: secondVersion, catalog: widgetCatalog)
        }

        func installStyle(_ payload: ShellStylePayload) throws -> ShellStyleInstaller.Receipt {
            try ShellStyleInstaller.install(payload, into: shell, replacing: false)
            return try XCTUnwrap(ShellStyleInstaller.receipt(in: styleFolder))
        }

        func installWidget(_ payload: ShellStylePayload) throws -> ShellStyleInstaller.Receipt {
            try ShellStyleInstaller.installWidget(payload, version: firstVersion, into: shell, catalog: widgetCatalog)
            return try XCTUnwrap(ShellStyleInstaller.receipt(in: widgetFolder))
        }

        func principal(_ name: String, origin: ShellStyleInstaller.Origin? = nil) -> ShellWidgetPrincipal {
            let origin = origin ?? .init(repository: repositoryID, kind: "style", path: "styles/\(styleName)")
            return ShellWidgetPrincipal(
                role: .component, name: name, source: "origin:\(origin.repository)/\(origin.kind)/\(origin.path)"
            )
        }

        func writeOverride(to profile: String, enabled: Bool) throws {
            let config = """
            return { profiles = { ["\(profile)"] = { island = { components = {
                { id = "fixture", widget = "\(widgetName)", enabled = \(enabled),
                  capabilities = { network = { "\(retained)" } } }
            } } } } }
            """
            try Data(config.utf8).write(to: shell.appendingPathComponent("shell.luau"), options: .atomic)
        }

        func staging(in folder: URL) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .filter { $0.hasPrefix(ShellStyleInstaller.stagingPrefix) }
        }

        func file(_ path: String, _ text: String) -> ShellStyleFile {
            ShellStyleFile(path: path, data: Data(text.utf8), executable: false)
        }

        private func component(hosts: [String], under prefix: String = "") -> [ShellStyleFile] {
            let hosts = hosts.map { "\"\($0)\"" }.joined(separator: ", ")
            return [
                file(prefix + ShellComponentCatalog.manifestName, """
                return { views = { "bar", "compact" }, capabilities = { network = { \(hosts) } } }
                """),
                file(prefix + ShellComponentCatalog.sourceName, "return {}")
            ]
        }
    }
}
