// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct FlexRecipe: Equatable, Sendable {
    let name: String
    let version: String
    let folder: URL
    let receipt: ShellStyleInstaller.Receipt
    var enabled: Bool

    var entry: URL {
        folder.appendingPathComponent(FlexRecipeStore.entryName)
    }
}

@MainActor
final class FlexRecipeStore {
    struct Failure: LocalizedError, Equatable {
        let message: String

        init(_ message: String) {
            self.message = message
        }

        var errorDescription: String? {
            message
        }
    }

    private struct RegistryRow: Codable, Equatable {
        let name: String
        let version: String
        var enabled: Bool
    }

    private struct Registry: Codable {
        static let format = 1

        var format = Registry.format
        var recipes: [RegistryRow] = []
    }

    nonisolated static let entryName = "init.luau"
    nonisolated static let maximumEnabled = 8
    nonisolated static let folderName = "flex"
    nonisolated static let registryName = "flex.json"
    nonisolated static let storesFolderName = "flex-stores"
    static let live = FlexRecipeStore()

    static func shared(for stateDirectory: URL) -> FlexRecipeStore {
        stateDirectory.standardizedFileURL == live.stateDirectory.standardizedFileURL
            ? live : FlexRecipeStore(stateDirectory: stateDirectory)
    }

    let stateDirectory: URL
    private(set) var recipes: [FlexRecipe] = []
    var onChange: (@MainActor () -> Void)?

    init(stateDirectory: URL = OmniWMStoragePaths.live.stateDirectory) {
        self.stateDirectory = stateDirectory
    }

    var root: URL {
        stateDirectory.appendingPathComponent(Self.folderName, isDirectory: true)
    }

    var enabled: [FlexRecipe] {
        recipes.filter(\.enabled)
    }

    func folder(for name: String, version: String) -> URL {
        root.appendingPathComponent(name, isDirectory: true).appendingPathComponent(version, isDirectory: true)
    }

    func storeURL(for name: String) -> URL {
        stateDirectory.appendingPathComponent(Self.storesFolderName, isDirectory: true)
            .appendingPathComponent("\(name).json")
    }

    func load() throws {
        let url = stateDirectory.appendingPathComponent(Self.registryName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            recipes = []
            return
        }
        let registry = try JSONDecoder().decode(Registry.self, from: Data(contentsOf: url))
        guard registry.format == Registry.format else {
            throw Failure("\(url.path) has an unsupported format \(registry.format)")
        }
        recipes = try registry.recipes.map { row in
            let folder = folder(for: row.name, version: row.version).resolvingSymlinksInPath().standardizedFileURL
            guard let receipt = try ShellStyleInstaller.receipt(in: folder), receipt.version == row.version else {
                throw Failure("\(row.name) \(row.version) has no matching receipt in \(folder.path)")
            }
            return FlexRecipe(
                name: row.name, version: row.version, folder: folder, receipt: receipt, enabled: row.enabled
            )
        }
    }

    func setEnabled(_ name: String, _ enabled: Bool) throws {
        guard let index = recipes.firstIndex(where: { $0.name == name }) else {
            throw Failure("\(name) is not installed")
        }
        guard recipes[index].enabled != enabled else { return }
        if enabled, self.enabled.count >= Self.maximumEnabled {
            throw Failure("At most \(Self.maximumEnabled) OmniFlex recipes can be on at once")
        }
        var next = recipes
        next[index].enabled = enabled
        try save(next)
    }

    func replace(_ recipes: [FlexRecipe]) throws {
        try save(recipes)
    }

    private func save(_ next: [FlexRecipe]) throws {
        let registry = Registry(recipes: next.map { .init(name: $0.name, version: $0.version, enabled: $0.enabled) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try SettingsFileAccess.replacePrivately(
            encoder.encode(registry), at: stateDirectory.appendingPathComponent(Self.registryName)
        )
        recipes = next
        onChange?()
    }
}
