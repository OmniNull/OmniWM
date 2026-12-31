// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

extension FlexRecipeStore {
    nonisolated static let manifestName = "package.luau"

    func install(
        _ payload: ShellStylePayload, version: String, catalog: ShellStyleInstaller.Catalog?
    ) async throws -> FlexRecipe {
        guard CatalogVerification.isPackageVersion(version) else {
            throw Failure("\(payload.name) has an invalid version \(version)")
        }
        try Self.validate(payload)
        try requireFreeName(payload.name)
        let parent = try reserveFolder(for: payload.name)
        do {
            let staging = try await Self.stage(payload, version: version, catalog: catalog, in: parent)
            let recipe = try placeStaged(staging, name: payload.name, version: version, in: parent)
            do {
                try add(recipe)
            } catch {
                try? FileManager.default.removeItem(at: recipe.folder)
                throw error
            }
            onPlacementCommitted?()
            return recipes.first { $0.name == recipe.name } ?? recipe
        } catch {
            rmdir(parent.path)
            throw error
        }
    }

    func update(
        _ payload: ShellStylePayload, version: String, catalog: ShellStyleInstaller.Catalog?,
        expected: ShellStyleInstaller.Receipt
    ) async throws -> URL {
        let current = try installed(payload.name, expected: expected)
        guard current.version != version else { throw Failure("\(payload.name) \(version) is already installed") }
        let parent = current.folder.deletingLastPathComponent()
        let staging = try await Self.stage(payload, version: version, catalog: catalog, in: parent)
        guard recipes.first(where: { $0.name == payload.name }) == current else {
            try? FileManager.default.removeItem(at: staging)
            throw Failure("\(payload.name) changed. Review the update again.")
        }
        let recipe = try placeStaged(staging, name: payload.name, version: version, in: parent)
        do {
            try replace(recipe)
        } catch {
            try? FileManager.default.removeItem(at: recipe.folder)
            throw error
        }
        onPlacementCommitted?()
        return backUp(current)
    }

    func stageUpdate(
        _ payload: ShellStylePayload, version: String, catalog: ShellStyleInstaller.Catalog?,
        expected: ShellStyleInstaller.Receipt
    ) async throws -> (current: FlexRecipe, staged: FlexRecipe) {
        guard let current = recipes.first(where: { $0.name == payload.name }), current.enabled else {
            throw Failure("\(payload.name) is not turned on")
        }
        guard current.receipt == expected else { throw Failure("\(payload.name) changed. Review it again.") }
        guard current.version != version else { throw Failure("\(payload.name) \(version) is already installed") }
        let parent = current.folder.deletingLastPathComponent()
        let staging = try await Self.stage(payload, version: version, catalog: catalog, in: parent)
        var staged = try placeStaged(staging, name: payload.name, version: version, in: parent)
        staged.enabled = true
        return (current, staged)
    }

    func discardStaged(_ staged: FlexRecipe) {
        guard !recipes.contains(where: { $0.folder == staged.folder }) else { return }
        try? FileManager.default.removeItem(at: staged.folder)
    }

    func backUpReplaced(_ previous: FlexRecipe) -> URL {
        guard !recipes.contains(where: { $0.folder == previous.folder }) else { return previous.folder }
        return backUp(previous)
    }

    func remove(_ name: String, expected: ShellStyleInstaller.Receipt) throws -> URL {
        let current = try installed(name, expected: expected)
        let backup = try moveToBackups(current)
        do { try removeRow(name) } catch {
            try ShellStyleInstaller.rename(backup, to: current.folder, flags: RENAME_EXCL)
            throw error
        }
        rmdir(current.folder.deletingLastPathComponent().path)
        return backup
    }

    func putBack(_ recipe: FlexRecipe, from backup: URL, approved: Bool) throws {
        try reload()
        guard try ShellStyleInstaller.receipt(in: backup) == recipe.receipt else {
            throw Failure("The kept copy of \(recipe.name) changed, so it wasn’t put back")
        }
        try requireFreeName(recipe.name)
        let parent = try reserveFolder(for: recipe.name)
        do {
            try ShellStyleInstaller.rename(backup, to: recipe.folder, flags: RENAME_EXCL)
            do { try add(recipe, enabled: recipe.enabled && !approved, approving: approved) } catch {
                try ShellStyleInstaller.rename(recipe.folder, to: backup, flags: RENAME_EXCL)
                throw error
            }
        } catch {
            rmdir(parent.path)
            throw error
        }
    }

    func removeMissing(_ name: String) throws {
        guard rows.contains(where: { $0.name == name }), problems[name] != nil else {
            throw Failure("\(name) is installed. Remove it from Community instead.")
        }
        try removeRow(name)
    }

    private func requireFreeName(_ name: String) throws {
        let key = CatalogVerification.pathKey(name)
        if let row = rows.first(where: { CatalogVerification.pathKey($0.name) == key }), problems[row.name] == nil {
            throw Failure("\(name) is already installed")
        }
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        if let entry = entries.first(where: { CatalogVerification.pathKey($0) == key }) {
            throw Self.occupied(entry)
        }
    }

    private func reserveFolder(for name: String) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let parent = root.appendingPathComponent(name, isDirectory: true)
        guard mkdir(parent.path, S_IRWXU | S_IRWXG | S_IRWXO) == 0 else { throw Self.occupied(name) }
        return parent
    }

    private static func occupied(_ entry: String) -> Failure {
        Failure("\(folderName)/\(entry) is already in your config folder. Move it away, then install again.")
    }

    private func installed(_ name: String, expected: ShellStyleInstaller.Receipt) throws -> FlexRecipe {
        guard let current = recipes.first(where: { $0.name == name }) else { throw Failure("\(name) is not installed") }
        guard !current.enabled else { throw Failure("Turn \(name) off first.") }
        guard current.receipt == expected else { throw Failure("\(name) changed. Review it again.") }
        return current
    }

    private func backUp(_ recipe: FlexRecipe) -> URL {
        do { return try moveToBackups(recipe) } catch {
            Log.shell
                .error("Kept \(recipe.name) \(recipe.version) at \(recipe.folder.path): \(error.localizedDescription)")
            return recipe.folder
        }
    }

    private func moveToBackups(_ recipe: FlexRecipe) throws -> URL {
        let backups = root.appendingPathComponent(ShellStyleInstaller.backupsFolder, isDirectory: true)
        let target = ShellStyleInstaller.backupURL(
            for: "\(recipe.name)-\(recipe.version)", in: backups, day: ShellDefaults.today
        )
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try ShellStyleInstaller.rename(recipe.folder, to: target, flags: RENAME_EXCL)
        return target
    }

    nonisolated static func validate(_ payload: ShellStylePayload) throws {
        guard ShellComponentCatalog.validName(payload.name) else {
            throw Failure("\(payload.name) is not a valid OmniFlex recipe name")
        }
        try ShellStyleInstaller.validatePaths(payload)
        let paths = Set(payload.files.map(\.path))
        if let path = paths.sorted().first(where: { !CatalogVerification.isFlexPath($0) }) {
            throw Failure("\(payload.name)/\(path) isn't a Luau file, README.md, a licence file or a preview")
        }
        for required in [manifestName, entryName] where !paths.contains(required) {
            throw Failure("\(payload.name) has no \(required)")
        }
        _ = try ShellPackagePrograms.validate(payload, kind: .flex)
    }

    private nonisolated static func stage(
        _ payload: ShellStylePayload, version: String, catalog: ShellStyleInstaller.Catalog?, in parent: URL
    ) async throws -> URL {
        try await Task.detached(priority: .utility) {
            guard CatalogVerification.isPackageVersion(version) else {
                throw Failure("\(payload.name) has an invalid version \(version)")
            }
            try validate(payload)
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            return try ShellStyleInstaller.stage(payload, version: version, catalog: catalog, parent: parent) { _ in }
        }.value
    }

    private func placeStaged(_ staging: URL, name: String, version: String, in parent: URL) throws -> FlexRecipe {
        let target = parent.appendingPathComponent(version, isDirectory: true)
        do {
            try ShellStyleInstaller.rename(staging, to: target, flags: RENAME_EXCL)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
        let folder = target.resolvingSymlinksInPath().standardizedFileURL
        guard let receipt = try ShellStyleInstaller.receipt(in: folder) else {
            try? FileManager.default.removeItem(at: folder)
            throw Failure("\(name) \(version) has no receipt")
        }
        return FlexRecipe(name: name, version: version, folder: folder, receipt: receipt, enabled: false)
    }
}
