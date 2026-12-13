// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class CommunityAppInstallTests: XCTestCase {
    func testAStoreAppInstallsIntoAppsKeysConsentOnItsOriginAndRemovesToBackups() async throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let coordinator = try fixture.coordinator()

        _ = try await coordinator.installApp(
            fixture.payload(), version: fixture.version, catalog: fixture.catalog, expected: nil
        )

        let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: fixture.app.folder))
        XCTAssertEqual(receipt.version, fixture.version)
        XCTAssertEqual(receipt.origin, fixture.origin)
        let definition = try ShellAppDefinition.load(id: fixture.app.id, folder: fixture.app.folder)
        let component = try XCTUnwrap(definition.component)
        XCTAssertEqual(
            component.effectiveNetworkSubject,
            .saved(fixture.principal(role: .component, name: fixture.app.id))
        )
        let source = try definition.source()
        XCTAssertEqual(source.effectiveNetworkSubject, .saved(fixture.principal(role: .root, name: source.profile)))
        XCTAssertEqual(
            source.componentDescriptors.last?.effectiveNetworkSubject,
            .saved(fixture.principal(role: .component, name: fixture.app.id))
        )

        let backup = try await coordinator.removeApp(fixture.app.id, expected: receipt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.app.folder.path))
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: backup), receipt)
    }

    func testAnAppTheUserWroteKeepsItsFolderKey() throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        try fixture.app.write()

        let definition = try ShellAppDefinition.load(id: fixture.app.id, folder: fixture.app.folder)
        let component = try XCTUnwrap(definition.component)

        XCTAssertEqual(
            component.effectiveNetworkSubject,
            .saved(ShellWidgetPrincipal(role: .component, name: fixture.app.id, folder: fixture.app.folder))
        )
    }

    func testAnAppIdAlreadyPresentOrTheBundledExampleIsRefused() async throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let coordinator = try fixture.coordinator()
        try fixture.app.write()

        await refuses { try await coordinator.installApp(
            fixture.payload(), version: fixture.version, catalog: fixture.catalog, expected: nil
        ) }
        XCTAssertNil(try ShellStyleInstaller.receipt(in: fixture.app.folder))
        await refuses { try await coordinator.installApp(
            fixture.payload(id: ShellAppWindowManager.exampleID), version: fixture.version, catalog: fixture.catalog,
            expected: nil
        ) }
    }

    func testAnAppMissingItsDeclaredViewIsRefusedBeforePlacement() async throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let coordinator = try fixture.coordinator()
        let broken = fixture.app.source.replacingOccurrences(of: "[\"\(fixture.app.view)\"] = ", with: "unused = ")

        await refuses { try await coordinator.installApp(
            fixture.payload(source: broken), version: fixture.version, catalog: fixture.catalog, expected: nil
        ) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.app.folder.path))
    }

    func testAnUpdateDropsTheAllowOfAHostTheAppStopsDeclaringAndMarksTheAppChanging() async throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let coordinator = try fixture.coordinator()
        let storage = SettingsFilePersistence(directory: fixture.app.config, startWatching: false, deferSaves: false)
        let settings = SettingsStore(
            persistence: storage,
            runtimeState: RuntimeStateStore(directory: fixture.app.config)
        )
        coordinator.commitNetworkDecisions = { try settings.commitPackageNetworkDecisions($0) }
        var changes: [AppChange] = []
        coordinator.onAppPackageChange = { [weak coordinator] id, held in
            changes.append(AppChange(id: id, held: held, changing: coordinator?.changingApps.contains(id) == true))
        }
        let principal = fixture.principal(role: .component, name: fixture.app.id)
        _ = try await coordinator.installApp(
            fixture.payload(hosts: [fixture.host]), version: fixture.version, catalog: fixture.catalog, expected: nil
        )
        var draft = settings.toExport()
        draft.shellPermissions.setNetwork(.allowed, hosts: [fixture.host], for: principal)
        try settings.commitSettingsDraft(draft)
        let installed = try XCTUnwrap(ShellStyleInstaller.receipt(in: fixture.app.folder))

        _ = try await coordinator.installApp(
            fixture.payload(), version: fixture.nextVersion, catalog: fixture.catalog,
            expected: .init(receipt: installed, confirmedEdits: false)
        )

        let saved = try SettingsLuauDocument(Data(contentsOf: storage.fileURL)).export.shellPermissions
        XCTAssertFalse(saved.widgets.contains { $0.principal == principal })
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: fixture.app.folder)?.version, fixture.nextVersion)
        XCTAssertEqual(changes, [true, false, true, false].map {
            AppChange(id: fixture.app.id, held: $0, changing: $0)
        })
        XCTAssertTrue(coordinator.changingApps.isEmpty)
    }

    func testAnOpenWindowReadsItsOwnSnapshotThroughAnUpdateAndANewWindowReadsTheUpdate() async throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let coordinator = try fixture.coordinator()
        _ = try await coordinator.installApp(
            fixture.payload(marker: fixture.version), version: fixture.version, catalog: fixture.catalog, expected: nil
        )
        let (runtime, window) = try fixture.open()
        defer { window.close() }
        let folder = try XCTUnwrap(runtime.surface.directories.first)
        XCTAssertNotEqual(folder.resolvingSymlinksInPath(), fixture.app.folder.resolvingSymlinksInPath())
        XCTAssertEqual(
            runtime.definition.component?.effectiveNetworkSubject,
            .saved(fixture.principal(role: .component, name: fixture.app.id))
        )
        var duringUpdate: [String] = []
        coordinator.onAppPackageChange = { _, _ in duringUpdate.append((try? fixture.marker(in: folder)) ?? "") }
        let installed = try XCTUnwrap(ShellStyleInstaller.receipt(in: fixture.app.folder))

        _ = try await coordinator.installApp(
            fixture.payload(marker: fixture.nextVersion), version: fixture.nextVersion, catalog: fixture.catalog,
            expected: .init(receipt: installed, confirmedEdits: false)
        )

        XCTAssertEqual(duringUpdate, [fixture.version, fixture.version])
        XCTAssertEqual(try fixture.marker(in: folder), fixture.version)
        let (next, nextWindow) = try fixture.open()
        defer { nextWindow.close() }
        XCTAssertEqual(try fixture.marker(in: XCTUnwrap(next.surface.directories.first)), fixture.nextVersion)
        next.close()
        runtime.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testSettingsKeysAStoreAppRowByItsPackageIdentity() async throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let coordinator = try fixture.coordinator()
        coordinator.commitNetworkDecisions = { _ in }
        _ = try await coordinator.installApp(
            fixture.payload(hosts: [fixture.host]), version: fixture.version, catalog: fixture.catalog, expected: nil
        )
        let definition = try ShellAppDefinition.load(id: fixture.app.id, folder: fixture.app.folder)
        let component = try XCTUnwrap(definition.component)

        let page = NetworkPermissionsPage(
            declarations: [], catalog: nil, apps: [component],
            permissions: ShellNetworkPermissions().snapshot, pending: []
        )

        XCTAssertEqual(page.widgets.map(\.principal), [fixture.principal(role: .component, name: fixture.app.id)])
        XCTAssertEqual(page.widgets.first?.hosts.map(\.name), [fixture.host])
    }

    func testAnUpdateRetiresPendingApprovalsOnlyForTheHostsItChanged() {
        let fixture = Fixture()
        let principal = fixture.principal(role: .component, name: fixture.app.id)
        let other = fixture.principal(role: .component, name: "other-app")
        let delta = ShellNetworkHostDelta(changes: [
            .init(principal: principal, added: [fixture.host], removed: [fixture.droppedHost])
        ])

        XCTAssertTrue(delta.retires(.init(principal: principal, hosts: [fixture.droppedHost])))
        XCTAssertTrue(delta.retires(.init(principal: principal, hosts: [fixture.host, fixture.keptHost])))
        XCTAssertFalse(delta.retires(.init(principal: principal, hosts: [fixture.keptHost])))
        XCTAssertFalse(delta.retires(.init(principal: other, hosts: [fixture.droppedHost])))
    }

    func testAStoreAppContainingALinkDoesNotOpenAndLeavesNoSnapshot() async throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let coordinator = try fixture.coordinator()
        _ = try await coordinator.installApp(
            fixture.payload(marker: fixture.version), version: fixture.version, catalog: fixture.catalog, expected: nil
        )
        try FileManager.default.createSymbolicLink(
            at: fixture.app.folder.appendingPathComponent("linked.txt"),
            withDestinationURL: fixture.app.folder.appendingPathComponent(fixture.markerFile)
        )

        do {
            let snapshot = try ShellAppSnapshot(of: fixture.app.folder, apps: fixture.app.directory)
            XCTFail("Expected \(snapshot.folder.lastPathComponent) to be refused")
        } catch {}

        let root = ShellAppSnapshot.root(apps: fixture.app.directory)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testRemoveRefusesAnAppThatIsStillChanging() async throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let coordinator = try fixture.coordinator()
        _ = try await coordinator.installApp(
            fixture.payload(), version: fixture.version, catalog: fixture.catalog, expected: nil
        )
        let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: fixture.app.folder))
        coordinator.changingApps.insert(fixture.app.id)

        await refuses { try await coordinator.removeApp(fixture.app.id, expected: receipt) }

        XCTAssertTrue(coordinator.changingApps.contains(fixture.app.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.app.folder.path))
    }

    private struct AppChange: Equatable {
        let id: String
        let held: Bool
        let changing: Bool
    }

    private func refuses(
        _ operation: () async throws -> URL?, file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await operation()
            XCTFail("Expected the install to be refused", file: file, line: line)
        } catch {}
    }

    @MainActor
    private struct Fixture {
        let app = ShellAppAuthoringFixture()
        let version = "1.0.0"
        let nextVersion = "2.0.0"
        let host = "notes.example"
        let droppedHost = "old.example"
        let keptHost = "kept.example"
        let markerFile = "marker.txt"
        let origin = ShellStyleInstaller.Origin(repository: 341, kind: "app", path: "apps/local-app")

        var shell: URL {
            ShellWidgetHost.shellDirectory(in: app.config)
        }

        var catalog: ShellStyleInstaller.Catalog {
            .init(id: app.id, kind: origin.kind, commit: version, origin: origin)
        }

        func coordinator() throws -> ShellConfigurationCoordinator {
            try FileManager.default.createDirectory(at: shell, withIntermediateDirectories: true)
            return ShellConfigurationCoordinator(shellDirectory: shell)
        }

        func principal(role: ShellWidgetPrincipal.Role, name: String) -> ShellWidgetPrincipal {
            .init(role: role, name: name, source: "origin:\(origin.repository)/\(origin.kind)/\(origin.path)")
        }

        func payload(
            id: String? = nil, source: String? = nil, hosts: [String] = [], marker: String? = nil
        ) -> ShellStylePayload {
            func file(_ path: String, _ text: String) -> ShellStyleFile {
                .init(path: path, data: Data(text.utf8), executable: false)
            }
            let network = hosts.map(SettingsLuauValue.quoted).joined(separator: ", ")
            let manifest = hosts.isEmpty ? app.manifest : app.manifest.replacingOccurrences(
                of: "return {\n", with: "return {\n    capabilities = { network = { \(network) } },\n"
            )
            var files = [
                file(ShellComponentCatalog.manifestName, manifest),
                file(ShellAppDefinition.sourceFile, source ?? app.source),
                file("lib/label.luau", "return 'Local module fixture'")
            ]
            if let marker { files.append(file(markerFile, marker)) }
            return ShellStylePayload(
                name: id ?? app.id,
                source: "github:example/apps@main",
                files: files,
                origin: origin
            )
        }

        func open() throws -> (ShellAppRuntime, NSWindow) {
            let snapshot = try ShellAppSnapshot(of: app.folder, apps: app.directory)
            let definition = try ShellAppDefinition.load(id: app.id, folder: snapshot.folder, home: app.folder)
            let window = NSWindow(
                contentRect: CGRect(origin: .zero, size: definition.contentSize), styleMask: [.titled],
                backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            let runtime = ShellAppRuntime(
                definition: definition, window: window,
                resources: ShellResources(motion: MotionPolicy(animationsEnabled: false)), snapshot: snapshot
            )
            return (runtime, window)
        }

        func marker(in folder: URL) throws -> String {
            try String(contentsOf: folder.appendingPathComponent(markerFile), encoding: .utf8)
        }

        func remove() {
            try? app.remove()
        }
    }
}
