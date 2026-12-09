// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

extension FlexRecipeStore {
    nonisolated static let manifestName = "package.luau"

    func install(
        _ payload: ShellStylePayload, version: String, catalog: ShellStyleInstaller.Catalog?
    ) async throws -> FlexRecipe {
        try requireFreeName(payload.name)
        let parent = root.appendingPathComponent(payload.name, isDirectory: true)
        let recipe = try await Self.place(payload, version: version, catalog: catalog, in: parent)
        do {
            try requireFreeName(payload.name)
            try replace(recipes + [recipe])
        } catch {
            try? FileManager.default.removeItem(at: recipe.folder)
            throw error
        }
        return recipe
    }

    func update(
        _ payload: ShellStylePayload, version: String, catalog: ShellStyleInstaller.Catalog?,
        expected: ShellStyleInstaller.Receipt
    ) async throws -> URL {
        let current = try installed(payload.name, expected: expected)
        guard current.version != version else { throw Failure("\(payload.name) \(version) is already installed") }
        let recipe = try await Self.place(
            payload, version: version, catalog: catalog, in: current.folder.deletingLastPathComponent()
        )
        guard let index = recipes.firstIndex(where: { $0.name == payload.name }), recipes[index] == current else {
            try? FileManager.default.removeItem(at: recipe.folder)
            throw Failure("\(payload.name) changed. Review the update again.")
        }
        var next = recipes
        next[index] = recipe
        do {
            try replace(next)
        } catch {
            try? FileManager.default.removeItem(at: recipe.folder)
            throw error
        }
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
        var staged = try await Self.place(
            payload, version: version, catalog: catalog, in: current.folder.deletingLastPathComponent()
        )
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
        try replace(recipes.filter { $0.name != name })
        let backup = backUp(current)
        rmdir(current.folder.deletingLastPathComponent().path)
        return backup
    }

    private func requireFreeName(_ name: String) throws {
        let key = CatalogVerification.pathKey(name)
        guard !recipes.contains(where: { CatalogVerification.pathKey($0.name) == key }) else {
            throw Failure("\(name) is already installed")
        }
    }

    private func installed(_ name: String, expected: ShellStyleInstaller.Receipt) throws -> FlexRecipe {
        guard let current = recipes.first(where: { $0.name == name }) else { throw Failure("\(name) is not installed") }
        guard !current.enabled else { throw Failure("Turn \(name) off first.") }
        guard current.receipt == expected else { throw Failure("\(name) changed. Review it again.") }
        return current
    }

    private func backUp(_ recipe: FlexRecipe) -> URL {
        let backups = root.appendingPathComponent(ShellStyleInstaller.backupsFolder, isDirectory: true)
        let target = ShellStyleInstaller.backupURL(
            for: "\(recipe.name)-\(recipe.version)", in: backups, day: ShellDefaults.today
        )
        do {
            try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
            try ShellStyleInstaller.rename(recipe.folder, to: target, flags: RENAME_EXCL)
            return target
        } catch {
            Log.shell
                .error("Kept \(recipe.name) \(recipe.version) at \(recipe.folder.path): \(error.localizedDescription)")
            return recipe.folder
        }
    }

    nonisolated static func validate(_ payload: ShellStylePayload) throws {
        guard ShellComponentCatalog.validName(payload.name) else {
            throw Failure("\(payload.name) is not a valid OmniFlex recipe name")
        }
        try ShellStyleInstaller.validatePaths(payload)
        let paths = Set(payload.files.map(\.path))
        if let path = paths.sorted().first(where: { !CatalogVerification.isFlexPath($0) }) {
            throw Failure("\(payload.name)/\(path) isn't a Luau file, README.md or a preview")
        }
        for required in [manifestName, entryName] where !paths.contains(required) {
            throw Failure("\(payload.name) has no \(required)")
        }
        _ = try ShellPackagePrograms.validate(payload, kind: .flex)
    }

    private nonisolated static func place(
        _ payload: ShellStylePayload, version: String, catalog: ShellStyleInstaller.Catalog?, in parent: URL
    ) async throws -> FlexRecipe {
        try await Task.detached(priority: .utility) {
            guard CatalogVerification.isPackageVersion(version) else {
                throw Failure("\(payload.name) has an invalid version \(version)")
            }
            try validate(payload)
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let staging = try ShellStyleInstaller.stage(
                payload, version: version, catalog: catalog, parent: parent
            ) { _ in }
            let target = parent.appendingPathComponent(version, isDirectory: true)
            do {
                try ShellStyleInstaller.rename(staging, to: target, flags: RENAME_EXCL)
            } catch {
                try? FileManager.default.removeItem(at: staging)
                throw error
            }
            let folder = target.resolvingSymlinksInPath().standardizedFileURL
            guard let receipt = try ShellStyleInstaller.receipt(in: folder) else {
                throw Failure("\(payload.name) \(version) has no receipt")
            }
            return FlexRecipe(name: payload.name, version: version, folder: folder, receipt: receipt, enabled: false)
        }.value
    }
}
