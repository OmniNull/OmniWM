// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Observation
import OmniWMCatalog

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

@MainActor @Observable
final class FlexRecipeStore {
    struct Failure: LocalizedError, Equatable {
        static let registryChanged = Failure("\(FlexRecipeStore.registryName) changed outside OmniWM. Review it again.")

        let message: String

        init(_ message: String) {
            self.message = message
        }

        var errorDescription: String? {
            message
        }
    }

    struct Row: Codable, Equatable, Sendable {
        let name: String
        var version: String
        var enabled: Bool
    }

    struct Approval: Codable, Equatable, Sendable {
        let name: String
        let version: String
        let receipt: String

        init(_ recipe: FlexRecipe) throws {
            name = recipe.name
            version = recipe.version
            receipt = try FlexRecipeStore.digest(of: recipe.receipt)
        }
    }

    private struct Registry: Codable {
        static let format = 1

        var format = Registry.format
        var recipes: [Row] = []
    }

    private struct RegistryFile {
        let rows: [Row]
        let version: ConfigScriptFileVersion
        let target: URL
    }

    private struct Approvals: Codable {
        static let format = 1

        var format = Approvals.format
        var recipes: [Approval] = []
    }

    nonisolated static let entryName = "init.luau"
    nonisolated static let maximumEnabled = 8
    nonisolated static let folderName = "flex"
    nonisolated static let registryName = "recipes.json"
    nonisolated static let approvalsName = "flex-approvals.json"
    nonisolated static let storesFolderName = "flex-stores"
    nonisolated static let absentRegistry = ConfigScriptFileVersion.unresolved(link: nil, error: Int(ENOENT))
    static let live = FlexRecipeStore()

    static func shared(for settings: SettingsStore) -> FlexRecipeStore {
        let configDirectory = settings.settingsFileURL.deletingLastPathComponent()
        let stateDirectory = settings.runtimeStateDirectory
        let isLive = configDirectory.standardizedFileURL == live.configDirectory.standardizedFileURL
            && stateDirectory.standardizedFileURL == live.stateDirectory.standardizedFileURL
        return isLive ? live : FlexRecipeStore(configDirectory: configDirectory, stateDirectory: stateDirectory)
    }

    let configDirectory: URL
    let stateDirectory: URL
    private(set) var rows: [Row] = []
    private(set) var recipes: [FlexRecipe] = []
    private(set) var problems: [String: String] = [:]
    private(set) var approvals: [Approval] = []
    @ObservationIgnored private var registryVersion = FlexRecipeStore.absentRegistry
    @ObservationIgnored private var registryTarget: URL?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored var onChange: (@MainActor () -> Void)?
    @ObservationIgnored var onPlacementCommitted: (@MainActor () -> Void)?

    init(
        configDirectory: URL = OmniWMStoragePaths.live.configDirectory,
        stateDirectory: URL = OmniWMStoragePaths.live.stateDirectory
    ) {
        self.configDirectory = configDirectory
        self.stateDirectory = stateDirectory
    }

    var root: URL {
        configDirectory.appendingPathComponent(Self.folderName, isDirectory: true)
    }

    var registryURL: URL {
        root.appendingPathComponent(Self.registryName)
    }

    var enabled: [FlexRecipe] {
        recipes.filter(\.enabled)
    }

    var unresolvedReceiptURLs: [URL] {
        rows.compactMap { row in
            problems[row.name] == nil || !Self.isValid(row) ? nil : folder(for: row.name, version: row.version)
                .appendingPathComponent(ShellStyleInstaller.receiptName)
        }
    }

    func folder(for name: String, version: String) -> URL {
        root.appendingPathComponent(name, isDirectory: true).appendingPathComponent(version, isDirectory: true)
    }

    func storeURL(for name: String) -> URL {
        stateDirectory.appendingPathComponent(Self.storesFolderName, isDirectory: true)
            .appendingPathComponent("\(name).json")
    }

    func load() throws {
        approvals = try readApprovals()
        let registry = try readRegistry()
        registryVersion = registry.version
        registryTarget = registry.target
        adopt(registry.rows)
        loaded = true
    }

    func loadIfNeeded() throws {
        guard !loaded else { return }
        try load()
    }

    @discardableResult
    func reload() throws -> Bool {
        let target = try SettingsFileAccess.settingsTarget(for: registryURL)
        var next = rows
        if ConfigScriptFileVersion(at: registryURL) != registryVersion || target != registryTarget {
            let registry = try readRegistry()
            registryVersion = registry.version
            registryTarget = registry.target
            next = registry.rows
        } else if problems.isEmpty {
            return false
        }
        let resolved = resolve(next)
        guard next != rows || resolved.recipes != recipes || resolved.problems != problems else { return false }
        adopt(next, resolved: resolved)
        return true
    }

    func setEnabled(_ name: String, _ enabled: Bool, approving recipe: FlexRecipe? = nil) throws {
        try save(approvals: recipe.map { try approvals(adding: $0) }) { rows in
            guard let index = rows.firstIndex(where: { $0.name == name }) else {
                throw Failure("\(name) is not installed")
            }
            guard rows[index].enabled != enabled else { return }
            if enabled, rows.lazy.filter(\.enabled).count >= Self.maximumEnabled {
                throw Failure("At most \(Self.maximumEnabled) OmniFlex recipes can be on at once")
            }
            rows[index].enabled = enabled
        }
    }

    func add(_ recipe: FlexRecipe, enabled: Bool = false, approving: Bool = false) throws {
        let key = CatalogVerification.pathKey(recipe.name)
        try save(approvals: approving ? approvals(adding: recipe) : nil) { rows in
            guard let index = rows.firstIndex(where: { CatalogVerification.pathKey($0.name) == key }) else {
                rows.append(Row(name: recipe.name, version: recipe.version, enabled: enabled))
                return
            }
            guard problems[rows[index].name] != nil else { throw Failure("\(recipe.name) is already installed") }
            rows[index] = Row(name: recipe.name, version: recipe.version, enabled: rows[index].enabled)
        }
    }

    func replace(_ recipe: FlexRecipe, approving: Bool = false) throws {
        try save(approvals: approving ? approvals(adding: recipe) : nil) { rows in
            guard let index = rows.firstIndex(where: { $0.name == recipe.name }) else {
                throw Failure("\(recipe.name) is not installed")
            }
            rows[index] = Row(name: recipe.name, version: recipe.version, enabled: recipe.enabled)
        }
    }

    func removeRow(_ name: String) throws {
        try save(approvals: approvals.filter { $0.name != name }) { rows in rows.removeAll { $0.name == name } }
    }

    func isApproved(_ recipe: FlexRecipe) -> Bool {
        guard let approval = try? Approval(recipe) else { return false }
        return approvals.contains(approval)
    }

    func approve(_ recipe: FlexRecipe) throws {
        let next = try approvals(adding: recipe)
        guard next != approvals else { return }
        try saveApprovals(next)
    }

    nonisolated static func digest(of receipt: ShellStyleInstaller.Receipt) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try ShellStyleInstaller.digest(encoder.encode(receipt))
    }

    private func approvals(adding recipe: FlexRecipe) throws -> [Approval] {
        let approval = try Approval(recipe)
        return approvals.contains(approval) ? approvals : approvals.filter { $0.name != recipe.name } + [approval]
    }

    private func save(approvals next: [Approval]? = nil, _ change: (inout [Row]) throws -> Void) throws {
        let target = try SettingsFileAccess.settingsTarget(for: registryURL)
        guard ConfigScriptFileVersion(at: registryURL) == registryVersion,
              registryTarget == nil || registryTarget == target
        else { throw Failure.registryChanged }
        var nextRows = rows
        try change(&nextRows)
        let previous = approvals
        if let next, next != approvals { try saveApprovals(next) }
        guard nextRows != rows else {
            if !problems.isEmpty { adopt(rows) }
            return
        }
        do {
            try writeRegistry(nextRows, to: target)
        } catch {
            if approvals != previous { restoreApprovals(previous) }
            throw error
        }
        adopt(nextRows)
    }

    private func adopt(_ next: [Row], resolved: (recipes: [FlexRecipe], problems: [String: String])? = nil) {
        let resolved = resolved ?? resolve(next)
        rows = next
        recipes = resolved.recipes
        problems = resolved.problems
        onChange?()
    }

    private func resolve(_ rows: [Row]) -> (recipes: [FlexRecipe], problems: [String: String]) {
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        var recipes: [FlexRecipe] = []
        var problems: [String: String] = [:]
        for row in rows {
            guard Self.isValid(row) else {
                problems[row.name] = "\(row.name) \(row.version) isn't a valid recipe name and version."
                continue
            }
            let named = base.appendingPathComponent(row.name, isDirectory: true)
            let folder = named.appendingPathComponent(row.version, isDirectory: true)
            guard Self.isRealDirectory(named), Self.isRealDirectory(folder) else {
                problems[row.name] = "\(row.name) \(row.version) is missing from \(Self.folderName)/\(row.name)."
                continue
            }
            guard let receipt = try? ShellStyleInstaller.receipt(in: folder), receipt.version == row.version else {
                problems[row.name] = "\(row.name) \(row.version) has no matching install receipt."
                continue
            }
            recipes.append(FlexRecipe(
                name: row.name, version: row.version, folder: folder, receipt: receipt, enabled: row.enabled
            ))
        }
        return (recipes, problems)
    }

    private static func isValid(_ row: Row) -> Bool {
        ShellComponentCatalog.validName(row.name) && CatalogVerification.isPackageVersion(row.version)
    }

    private static func isRealDirectory(_ url: URL) -> Bool {
        var status = stat()
        return lstat(url.path, &status) == 0 && status.st_mode & S_IFMT == S_IFDIR
    }

    private func readRegistry() throws -> RegistryFile {
        let version = ConfigScriptFileVersion(at: registryURL)
        let target = try SettingsFileAccess.settingsTarget(for: registryURL)
        guard version != Self.absentRegistry else { return RegistryFile(rows: [], version: version, target: target) }
        let contents = try SettingsFileAccess.readContents(at: target, maximumBytes: ConfigScriptLoader.sourceLimit)
        let registry: Registry
        do {
            registry = try JSONDecoder().decode(Registry.self, from: contents.data)
        } catch {
            throw Failure("\(registryURL.path) can't be read: \(error.localizedDescription)")
        }
        guard registry.format == Registry.format else {
            throw Failure("\(registryURL.path) has an unsupported format \(registry.format)")
        }
        var names: Set<String> = []
        for row in registry.recipes where !names.insert(CatalogVerification.pathKey(row.name)).inserted {
            throw Failure("\(Self.registryName) lists \(row.name) more than once")
        }
        return RegistryFile(rows: registry.recipes, version: .target(contents.fingerprint), target: target)
    }

    private func writeRegistry(_ rows: [Row], to target: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Registry(recipes: rows))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if registryVersion == Self.absentRegistry {
            try SettingsFileAccess.createAtomically(data, at: target)
        } else {
            try data.write(to: target, options: .atomic)
        }
        registryVersion = ConfigScriptFileVersion(at: registryURL)
        registryTarget = target
    }

    private func readApprovals() throws -> [Approval] {
        let url = stateDirectory.appendingPathComponent(Self.approvalsName)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let file = try JSONDecoder().decode(Approvals.self, from: Data(contentsOf: url))
        guard file.format == Approvals.format else {
            throw Failure("\(url.path) has an unsupported format \(file.format)")
        }
        return file.recipes
    }

    private func saveApprovals(_ next: [Approval]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try SettingsFileAccess.replacePrivately(
            encoder.encode(Approvals(recipes: next)), at: stateDirectory.appendingPathComponent(Self.approvalsName)
        )
        approvals = next
    }

    private func restoreApprovals(_ previous: [Approval]) {
        do {
            try saveApprovals(previous)
        } catch {
            Log.config.error("OmniFlex approvals couldn't be restored: \(error.localizedDescription)")
        }
    }
}
