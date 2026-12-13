// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import XCTest

@MainActor
final class ShellPaletteInstallerTests: XCTestCase {
    private enum InjectedFailure: Error, Equatable {
        case secondMove
        case selectionEdit
    }

    private let firstVersion = "1.0.0"
    private let nextVersion = "1.1.0"
    private let firstColor = "#3C5082"
    private let nextColor = "#C84355"

    func testPaletteInstallsAsAThemeWithAHiddenCatalogReceipt() throws {
        let fixture = try makeFixture()
        let source = palette(firstColor)

        XCTAssertNil(try fixture.install(firstVersion, source: source))

        let receipt = try fixture.installedReceipt()
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        XCTAssertEqual(receipt.source, fixture.payload(firstVersion, source: source).source)
        XCTAssertEqual(receipt.catalog, fixture.catalog.id)
        XCTAssertEqual(receipt.origin, fixture.catalog.origin)
        XCTAssertEqual(receipt.kind, CatalogKind.palette.rawValue)
        XCTAssertEqual(receipt.commit, fixture.catalog.commit)
        XCTAssertEqual(receipt.version, firstVersion)
        XCTAssertEqual(Array(receipt.files.values), [CatalogVerification.sha256(source)])
        XCTAssertTrue(fixture.sidecar.lastPathComponent.hasPrefix("."))
        let themes = try ShellProfiles.themes(of: ShellProfiles.config(profile: nil, in: fixture.shell))
        XCTAssertTrue(themes.contains(fixture.name))
        XCTAssertFalse(themes.contains(fixture.sidecar.deletingPathExtension().lastPathComponent))
    }

    func testPaletteClashesWithPersonalActiveInactiveAndDefaultLayers() throws {
        let active = "palette-active"
        let inactive = "palette-inactive"
        let source = palette(firstColor)
        for layer in [nil, active, inactive, ShellDefaults.profile] {
            let fixture = try makeFixture()
            try fixture.writeStyle(active)
            try fixture.writeStyle(inactive)
            XCTAssertTrue(try ShellProfiles.select(active, in: fixture.shell))
            let owner = layer.map { fixture.shell.appendingPathComponent($0, isDirectory: true) } ?? fixture.shell
            let existing = ShellStyleInstaller.paletteFile(fixture.name, in: owner)
            try fixture.write(source, to: existing)

            XCTAssertThrowsError(try fixture.install(firstVersion, source: palette(nextColor)), "\(existing.path)")
            XCTAssertEqual(try Data(contentsOf: existing), source)
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.sidecar.path))
            XCTAssertEqual(FileManager.default.fileExists(atPath: fixture.file.path), layer == nil)
        }
    }

    func testPaletteClashesWithTheBuiltInsAndBundledDefault() throws {
        let bundled = try XCTUnwrap(ShellDefaults.bundled)
        let themes = try FileManager.default.contentsOfDirectory(
            at: bundled.appendingPathComponent("themes", isDirectory: true), includingPropertiesForKeys: nil
        )
        let bundledName = try XCTUnwrap(themes.first { $0.pathExtension == "luau" })
            .deletingPathExtension().lastPathComponent
        let builtIns = [ShellConfig().themeName, ShellWallpaperPalette.themeName]

        for name in builtIns + [bundledName] {
            let fixture = try makeFixture(name: name)
            XCTAssertThrowsError(try fixture.install(firstVersion, source: palette(firstColor)), name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.file.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.sidecar.path))
        }
    }

    func testInvalidPaletteBytesAreRefusedBeforeStaging() throws {
        let valid = String(decoding: palette(firstColor), as: UTF8.self)
        let invalid = [
            "local computed = true\n\(valid)",
            valid.replacingOccurrences(of: firstColor, with: "not-a-color"),
            valid.replacingOccurrences(of: String(describing: ShellRole.accent), with: "unknownPaletteRole"),
            String(valid.dropLast()) + ", workspaceBar = {} }"
        ]
        let fixture = try makeFixture()

        for source in invalid {
            XCTAssertThrowsError(try fixture.install(firstVersion, source: Data(source.utf8)), source)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: fixture.shell.path).isEmpty)
        }
    }

    func testAStaleReceiptRefusesUpdateAndRemoval() throws {
        let fixture = try makeFixture()
        let original = palette(firstColor)
        try fixture.install(firstVersion, source: original)
        let expected = try fixture.installedReceipt()
        var current = expected
        current.commit = nextVersion
        try JSONEncoder().encode(current).write(to: fixture.sidecar)

        XCTAssertThrowsError(try fixture.install(
            nextVersion, source: palette(nextColor), expected: .init(receipt: expected, confirmedEdits: true)
        ))
        XCTAssertThrowsError(try ShellStyleInstaller.removePalette(
            fixture.name,
            from: fixture.shell,
            expected: expected
        ))
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertEqual(try fixture.installedReceipt(), current)
    }

    func testReplacingAnEditedPaletteRequiresConfirmationAndBacksUpThePair() throws {
        let fixture = try makeFixture()
        try fixture.install(firstVersion, source: palette(firstColor))
        let expected = try fixture.installedReceipt()
        let edited = palette(nextColor)
        try edited.write(to: fixture.file)
        let updated = palette(firstColor)

        XCTAssertThrowsError(try fixture.install(
            nextVersion, source: updated, expected: .init(receipt: expected, confirmedEdits: false)
        ))
        XCTAssertEqual(try Data(contentsOf: fixture.file), edited)
        XCTAssertEqual(try fixture.installedReceipt(), expected)

        let backup = try XCTUnwrap(try fixture.install(
            nextVersion, source: updated, expected: .init(receipt: expected, confirmedEdits: true)
        ))
        XCTAssertEqual(try fixture.backedUpPalette(in: backup), edited)
        XCTAssertEqual(try fixture.backedUpReceipt(in: backup), expected)
        XCTAssertEqual(try Data(contentsOf: fixture.file), updated)
        XCTAssertEqual(try fixture.installedReceipt().version, nextVersion)
    }

    func testFailedSecondUpdateMoveRestoresTheOriginalPair() throws {
        let fixture = try makeFixture()
        let original = palette(firstColor)
        try fixture.install(firstVersion, source: original)
        let receipt = try fixture.installedReceipt()

        XCTAssertThrowsError(try fixture.install(
            nextVersion,
            source: palette(nextColor),
            expected: .init(receipt: receipt, confirmedEdits: false),
            move: failSecondMove()
        )) { error in
            XCTAssertEqual(error as? InjectedFailure, .secondMove)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertEqual(try fixture.installedReceipt(), receipt)
    }

    func testFailedSecondRemovalMoveRestoresTheOriginalPair() throws {
        let fixture = try makeFixture()
        let original = palette(firstColor)
        try fixture.install(firstVersion, source: original)
        let receipt = try fixture.installedReceipt()

        XCTAssertThrowsError(try ShellStyleInstaller.removePalette(
            fixture.name, from: fixture.shell, expected: receipt, move: failSecondMove()
        )) { error in
            XCTAssertEqual(error as? InjectedFailure, .secondMove)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertEqual(try fixture.installedReceipt(), receipt)
    }

    func testFailedSelectionCommitRestoresTheOriginalPair() throws {
        let fixture = try makeFixture()
        let original = palette(firstColor)
        try fixture.install(firstVersion, source: original)
        let receipt = try fixture.installedReceipt()

        XCTAssertThrowsError(try ShellStyleInstaller.removePalette(
            fixture.name, from: fixture.shell, expected: receipt,
            commitSelection: { throw InjectedFailure.selectionEdit }
        )) { error in
            XCTAssertEqual(error as? InjectedFailure, .selectionEdit)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertEqual(try fixture.installedReceipt(), receipt)
    }

    func testRemovalReturnsTwoProfilesToTheirOwnPalettesAndPreservesScheme() async throws {
        let fixture = try makeFixture()
        let profileThemes = ["first-style": "first-own", "second-style": "second-own"]
        for (profile, theme) in profileThemes {
            try fixture.writeStyle(profile, theme: theme)
            try fixture.write(palette(nextColor), to: ShellStyleInstaller.paletteFile(
                theme, in: fixture.shell.appendingPathComponent(profile)
            ))
        }
        let configuration = try await fixture.configuration()
        let source = palette(firstColor)
        let previous = try await configuration.installPalette(
            fixture.payload(firstVersion, source: source), version: firstVersion, catalog: fixture.catalog,
            expected: nil
        )
        XCTAssertNil(previous)
        let scheme = ShellWallpaperScheme.vibrant
        for profile in profileThemes.keys {
            try await configuration.selectTheme(fixture.name, profile: profile)
            XCTAssertTrue(try ShellProfiles.setNodes(
                [(ShellProfiles.key("scheme", of: profile), .string(scheme.rawValue))], in: fixture.shell
            ))
        }
        let receipt = try fixture.installedReceipt()

        let backup = try await configuration.removePalette(fixture.name, expected: receipt)

        XCTAssertEqual(try fixture.backedUpPalette(in: backup), source)
        XCTAssertEqual(try fixture.backedUpReceipt(in: backup), receipt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.sidecar.path))
        for (profile, theme) in profileThemes {
            XCTAssertNil(try fixture.selection(of: profile))
            let config = try ShellProfiles.config(profile: profile, in: fixture.shell)
            XCTAssertEqual(config.themeName, theme)
            XCTAssertEqual(config.wallpaperScheme, scheme)
        }
    }

    func testRemovalClearsASelectionAliasOnlyWhereTheVolumeIgnoresCase() async throws {
        let fixture = try makeFixture()
        let profile = "alias-style"
        try fixture.writeStyle(profile)
        let configuration = try await fixture.configuration()
        try fixture.install(firstVersion, source: palette(firstColor))
        let alias = fixture.name.uppercased()
        let caseSensitive = try XCTUnwrap(
            fixture.shell.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                .volumeSupportsCaseSensitiveNames
        )
        XCTAssertTrue(try ShellProfiles.setNodes(
            [(ShellProfiles.key("theme", of: profile), .string(alias))], in: fixture.shell
        ))

        _ = try await configuration.removePalette(fixture.name, expected: fixture.installedReceipt())

        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.file.path))
        XCTAssertEqual(try fixture.selection(of: profile), caseSensitive ? .string(alias) : nil)
    }

    func testRemovalPersistsNativeWhenTheStyleInheritsTheRemovedPalette() async throws {
        let fixture = try makeFixture()
        let profile = "inherits-global"
        try fixture.writeStyle(profile, theme: fixture.name)
        let styleFile = fixture.shell.appendingPathComponent("\(profile)/shell.luau")
        let originalStyle = try Data(contentsOf: styleFile)
        let configuration = try await fixture.configuration()
        try fixture.install(firstVersion, source: palette(firstColor))
        let scheme = ShellWallpaperScheme.vibrant
        XCTAssertTrue(try ShellProfiles.setNodes(
            [(ShellProfiles.key("scheme", of: profile), .string(scheme.rawValue))], in: fixture.shell
        ))
        XCTAssertNil(try fixture.selection(of: profile))
        XCTAssertEqual(try ShellProfiles.config(profile: profile, in: fixture.shell).themeName, fixture.name)

        _ = try await configuration.removePalette(fixture.name, expected: fixture.installedReceipt())

        let native = ShellConfig().themeName
        XCTAssertEqual(try fixture.selection(of: profile), .string(native))
        XCTAssertEqual(try Data(contentsOf: styleFile), originalStyle)
        let config = try ShellProfiles.config(profile: profile, in: fixture.shell)
        XCTAssertEqual(config.themeName, native)
        XCTAssertEqual(config.wallpaperScheme, scheme)
    }

    private func makeFixture(name: String = "catalog-test-palette") throws -> Fixture {
        let shell = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShellPaletteInstallerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shell, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: shell) }
        return Fixture(shell: shell, name: name)
    }

    private func palette(_ color: String) -> Data {
        let role = ShellRole.accent
        return Data("return { light = { \(role) = \"\(color)\" }, dark = { \(role) = \"\(color)\" } }".utf8)
    }

    private func failSecondMove() -> (URL, URL, Int32) throws -> Void {
        var moveCount = 0
        let secondMove = 2
        return { source, target, flags in
            moveCount += 1
            if moveCount == secondMove { throw InjectedFailure.secondMove }
            try ShellStyleInstaller.rename(source, to: target, flags: flags)
        }
    }
}

extension ShellPaletteInstallerTests {
    private struct Fixture {
        let shell: URL
        let name: String

        var file: URL {
            ShellStyleInstaller.paletteFile(name, in: shell)
        }

        var sidecar: URL {
            ShellStyleInstaller.paletteReceiptURL(name, in: shell)
        }

        var catalog: ShellStyleInstaller.Catalog {
            let path = "palettes/\(name)"
            let kind = CatalogKind.palette.rawValue
            return .init(
                id: "omniwm-tests/\(path)", kind: kind, commit: "fixture-commit",
                origin: .init(repository: 0, kind: kind, path: path)
            )
        }

        func payload(_ version: String, source: Data) -> ShellStylePayload {
            let manifest = Data("""
            return {
                format = 1, api = \(CatalogPackage.defaultAPI), name = "\(name)", version = "\(version)",
                title = "Fixture Palette", summary = "A test palette", license = "MIT",
                category = "\(CatalogCategory.light.rawValue)"
            }
            """.utf8)
            return ShellStylePayload(name: name, source: "catalog:\(catalog.id)", files: [
                ShellStyleFile(path: "package.luau", data: manifest, executable: false),
                ShellStyleFile(path: CatalogPalette.sourceName, data: source, executable: false)
            ])
        }

        @discardableResult
        func install(
            _ version: String, source: Data, expected: ShellStyleInstaller.Expectation? = nil,
            move: (URL, URL, Int32) throws -> Void = ShellStyleInstaller.rename
        ) throws -> URL? {
            try ShellStyleInstaller.installPalette(
                payload(version, source: source), version: version, into: shell, catalog: catalog,
                expected: expected, move: move
            )
        }

        func installedReceipt() throws -> ShellStyleInstaller.Receipt {
            try XCTUnwrap(ShellStyleInstaller.paletteReceipt(name, in: shell))
        }

        func backedUpPalette(in backup: URL) throws -> Data {
            try Data(contentsOf: backup.appendingPathComponent(file.lastPathComponent))
        }

        func backedUpReceipt(in backup: URL) throws -> ShellStyleInstaller.Receipt {
            let bytes = try Data(contentsOf: backup.appendingPathComponent(sidecar.lastPathComponent))
            return try JSONDecoder().decode(ShellStyleInstaller.Receipt.self, from: bytes)
        }

        func write(_ data: Data, to url: URL) throws {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url)
        }

        func writeStyle(_ profile: String, theme: String = ShellConfig().themeName) throws {
            let directory = shell.appendingPathComponent(profile, isDirectory: true)
            let manifest = Data("""
            return {
                format = \(ShellStyleManifest.format), api = \(ShellStyleManifest.api), name = "\(profile)",
                title = "\(profile)", summary = "A test style", version = "1.0.0", license = "MIT"
            }
            """.utf8)
            try write(manifest, to: directory.appendingPathComponent(ShellStyleManifest.fileName))
            try write(Data("return { theme = \"\(theme)\" }".utf8), to: directory.appendingPathComponent("shell.luau"))
        }

        @MainActor
        func configuration() async throws -> ShellConfigurationCoordinator {
            let configuration = ShellConfigurationCoordinator(shellDirectory: shell)
            try await configuration.ensureLoaded()
            return configuration
        }

        func selection(of profile: String) throws -> SettingsLuauValue? {
            let document = try ShellLuauDocument.load(at: shell.appendingPathComponent("shell.luau"))
            return document.value[ShellConfig.profilesKey]?[profile]?["theme"]
        }
    }
}
