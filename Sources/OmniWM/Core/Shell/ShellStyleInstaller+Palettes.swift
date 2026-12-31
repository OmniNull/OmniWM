// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
import OmniWMCatalog
import OmniWMMetadata

extension ShellStyleInstaller {
    static let themesFolder = "themes"

    typealias PaletteMove = (URL, URL, Int32) throws -> Void

    private struct PalettePaths {
        let file: URL
        let receipt: URL

        init(_ name: String, in directory: URL) {
            file = directory.appendingPathComponent("\(name).luau")
            receipt = directory.appendingPathComponent(".\(name)\(ShellStyleInstaller.receiptName)")
        }
    }

    static func putBack(
        _ backup: URL, as kind: CatalogKind, named name: String, receipt: Receipt?, in shell: URL
    ) throws {
        let home: URL
        switch kind {
        case .palette:
            let folder = themesDirectory(in: shell), kept = PalettePaths(name, in: backup)
            guard try readReceipt(at: kept.receipt) == receipt else { throw changed(name) }
            return try movePalettePair(kept, to: PalettePaths(name, in: folder), flags: RENAME_EXCL, move: rename)
        case .style: home = shell
        case .widget: home = shell.appendingPathComponent(widgetsFolder, isDirectory: true)
        case .app: home = appsDirectory(for: shell)
        case .flex: throw Failure("\(name) is a recipe")
        }
        guard try Self.receipt(in: backup) == receipt else { throw changed(name) }
        try rename(backup, to: home.appendingPathComponent(name, isDirectory: true), flags: RENAME_EXCL)
    }

    private static func changed(_ name: String) -> Failure {
        Failure("The kept copy of \(name) changed, so it wasn’t put back")
    }

    private struct PaletteRollbackFailure: LocalizedError {
        let failure: any Error
        let rollback: any Error
        let recoveryDirectories: [URL]

        var errorDescription: String? {
            let paths = recoveryDirectories.map(\.path).joined(separator: " and ")
            return "\(failure.localizedDescription) Could not restore the palette: \(rollback.localizedDescription) "
                + "Check \(paths) for the preserved files."
        }
    }

    static func paletteFile(_ name: String, in shell: URL) -> URL {
        PalettePaths(name, in: themesDirectory(in: shell)).file
    }

    static func paletteReceiptURL(_ name: String, in shell: URL) -> URL {
        PalettePaths(name, in: themesDirectory(in: shell)).receipt
    }

    static func paletteReceipt(_ name: String, in shell: URL) throws -> Receipt? {
        try readReceipt(at: paletteReceiptURL(name, in: shell))
    }

    static func paletteHasChanges(_ name: String, in shell: URL, from receipt: Receipt) throws -> Bool {
        let data = try SettingsFileAccess.readContents(
            at: paletteFile(name, in: shell), maximumBytes: CatalogLimits.luauSourceBytes
        ).data
        return receipt.files != [CatalogPalette.sourceName: digest(data)]
    }

    static func paletteFolder(_ name: String, in shell: URL, excluding target: URL? = nil) -> URL? {
        let profiles = ShellProfiles.names(in: shell).map { shell.appendingPathComponent($0, isDirectory: true) }
        let layers = [shell] + profiles + [ShellDefaults.bundled].compactMap(\.self)
        for layer in layers {
            let file = paletteFile(name, in: layer)
            guard file.standardizedFileURL != target?.standardizedFileURL else { continue }
            if FileManager.default.fileExists(atPath: file.path) { return file }
        }
        return nil
    }

    @discardableResult
    static func installPalette(
        _ payload: ShellStylePayload, version: String, into shell: URL, catalog: Catalog,
        expected: Expectation? = nil, day: String = ShellDefaults.today, move: PaletteMove = ShellStyleInstaller.rename
    ) throws -> URL? {
        let name = payload.name
        let data = try validatePalette(payload)
        let themes = themesDirectory(in: shell)
        let target = PalettePaths(name, in: themes)
        if let clash = paletteFolder(name, in: shell, excluding: expected == nil ? nil : target.file) {
            throw Failure("A palette named \(name) is already in \(clash.path)")
        }
        if let expected {
            try confirmPalette(expected.receipt, name: name, in: shell)
            if !expected.confirmedEdits, try paletteHasChanges(name, in: shell, from: expected.receipt) {
                throw Failure("You changed \(name)'s files. Update it again to confirm.")
            }
        }

        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        let folder = if expected != nil {
            try paletteBackupURL(name, in: shell, day: day)
        } else {
            themes.appendingPathComponent(stagingPrefix + UUID().uuidString, isDirectory: true)
        }
        let staged = PalettePaths(name, in: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            try data.write(to: staged.file, options: .withoutOverwriting)
            try writeReceipt(
                for: payload, version: version, catalog: catalog,
                hashes: [CatalogPalette.sourceName: digest(data)], to: staged.receipt
            )
            try movePalettePair(staged, to: target, flags: expected == nil ? RENAME_EXCL : RENAME_SWAP, move: move)
        } catch {
            if !(error is PaletteRollbackFailure) { try? FileManager.default.removeItem(at: folder) }
            throw error
        }
        if expected != nil { return folder }
        _ = rmdir(folder.path)
        return nil
    }

    @discardableResult
    static func removePalette(
        _ name: String, from shell: URL, expected: Receipt, day: String = ShellDefaults.today,
        move: PaletteMove = ShellStyleInstaller.rename, commitSelection: () throws -> Void = {}
    ) throws -> URL {
        try validatePaletteName(name)
        try confirmPalette(expected, name: name, in: shell)
        let target = PalettePaths(name, in: themesDirectory(in: shell))
        let folder = try paletteBackupURL(name, in: shell, day: day)
        let backup = PalettePaths(name, in: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            try movePalettePair(target, to: backup, flags: RENAME_EXCL, move: move)
            do { try commitSelection() } catch {
                do { try movePalettePair(backup, to: target, flags: RENAME_EXCL, move: rename) } catch let rollback {
                    throw PaletteRollbackFailure(
                        failure: error, rollback: rollback, recoveryDirectories: [folder, themesDirectory(in: shell)]
                    )
                }
                throw error
            }
        } catch {
            _ = rmdir(folder.path)
            throw error
        }
        return folder
    }

    private static func themesDirectory(in shell: URL) -> URL {
        shell.appendingPathComponent(themesFolder, isDirectory: true)
    }

    private static func paletteBackupURL(_ name: String, in shell: URL, day: String) throws -> URL {
        backupURL(for: "palettes-\(name)", in: try backupsFolder(in: shell), day: day)
    }

    private static func validatePaletteName(_ name: String) throws {
        guard ShellComponentCatalog.validName(name) else { throw Failure("\(name) is not a valid palette name") }
        guard !["native", ShellWallpaperPalette.themeName].contains(name.lowercased()) else {
            throw Failure("\(name) is a built-in palette")
        }
    }

    private static func validatePalette(_ payload: ShellStylePayload) throws -> Data {
        try validatePaletteName(payload.name)
        let sources = payload.files.filter { $0.path == CatalogPalette.sourceName }
        guard sources.count == 1, let source = sources.first, payload.files.allSatisfy({ !$0.executable }),
              source.data.count <= CatalogLimits.luauSourceBytes
        else { throw Failure("\(payload.name) does not contain a valid palette file") }
        let json = try LuauLiteralMetadata.json(source.data, filename: CatalogPalette.sourceName)
        let palette = try JSONDecoder().decode(CatalogPalette.self, from: json)
        let values: [String: SettingsLuauValue] = [
            "light": .record(palette.light.mapValues(SettingsLuauValue.string)),
            "dark": .record(palette.dark.mapValues(SettingsLuauValue.string))
        ]
        var problems: [String] = []
        _ = ShellTheme(values: values, name: payload.name, problems: &problems)
        if let problem = problems.first { throw Failure(problem) }
        return source.data
    }

    private static func confirmPalette(_ expected: Receipt, name: String, in shell: URL) throws {
        guard FileManager.default.fileExists(atPath: paletteFile(name, in: shell).path),
              try paletteReceipt(name, in: shell) == expected
        else { throw Failure("\(name) changed since Community was opened. Reopen it and try again.") }
    }

    private static func movePalettePair(
        _ pair: PalettePaths,
        to target: PalettePaths,
        flags: Int32,
        move: PaletteMove
    ) throws {
        try move(pair.file, target.file, flags)
        do { try move(pair.receipt, target.receipt, flags) } catch {
            do { try rename(target.file, to: pair.file, flags: flags) } catch let rollback {
                throw PaletteRollbackFailure(
                    failure: error, rollback: rollback, recoveryDirectories: [
                        pair.file.deletingLastPathComponent(), target.file.deletingLastPathComponent()
                    ]
                )
            }
            throw error
        }
    }
}
