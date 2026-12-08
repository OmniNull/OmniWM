// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Observation
import OmniWMCatalog

@MainActor
@Observable
final class CommunityCatalog {
    enum Status: Equatable {
        case available
        case installed
        case update(installed: String)
        case otherCopy
        case incompatible(String)
    }

    enum Sort: CaseIterable, Hashable {
        case stars
        case newest
        case oldest
        case updated
        case name
    }

    struct PendingUpdate: Identifiable {
        let package: CatalogPackage
        let addedCapabilities: [String]
        let editedLocally: Bool

        var id: String {
            package.id
        }
    }

    struct RemovedEntry: Identifiable, Equatable {
        let id: String
        let name: String
        let kind: CatalogKind
        let reason: String
        let critical: Bool
        let receipt: ShellStyleInstaller.Receipt
    }

    struct Installed: Equatable, Sendable {
        var widgetReceipts: [String: ShellStyleInstaller.Receipt] = [:]
        var widgetNames: Set<String> = []
        var paletteReceipts: [String: ShellStyleInstaller.Receipt] = [:]
        var paletteNames: Set<String> = []
    }

    let configuration: ShellConfigurationCoordinator
    let source: CommunityCatalogSource?
    let service: CommunityCatalogService
    let appVersion: ReleaseVersion?
    private(set) var index: CatalogIndex?
    private(set) var sorted: [CatalogPackage] = []
    private(set) var installed = Installed()
    private(set) var loading = false
    private(set) var problem: String?
    private(set) var busy: Set<String> = []
    var notice: String?
    var confirmingInstall: CatalogPackage?
    var pendingUpdate: PendingUpdate?
    var query = ""
    var kind: CatalogKind?
    var category: CatalogCategory?
    var onlyInstalled = false
    var onlyUpdates = false
    var sort = Sort.stars {
        didSet { resort() }
    }

    var selection: String?

    init(
        configuration: ShellConfigurationCoordinator, source: CommunityCatalogSource? = .current,
        service: CommunityCatalogService = .shared, appVersion: ReleaseVersion? = Bundle.main.releaseVersion
    ) {
        self.configuration = configuration
        self.source = source
        self.service = service
        self.appVersion = appVersion ?? source?.appVersion
    }

    var updateCount: Int {
        var count = 0
        for package in packages {
            if case .update = status(of: package) { count += 1 }
        }
        return count
    }

    var removedInstalled: [RemovedEntry] {
        guard let removed = index?.removed, !removed.isEmpty else { return [] }
        var removals: [String: CatalogRemoval] = [:]
        for removal in removed {
            removals[removal.id] = removal
        }
        var entries: [RemovedEntry] = []
        func add(_ name: String, _ kind: CatalogKind, _ receipt: ShellStyleInstaller.Receipt?) {
            guard let receipt, let id = receipt.catalog, let removal = removals[id] else { return }
            entries.append(RemovedEntry(
                id: id, name: name, kind: kind, reason: removal.reason, critical: removal.critical, receipt: receipt
            ))
        }
        for style in configuration.styles {
            add(style.name, .style, style.receipt)
        }
        for (name, receipt) in installed.widgetReceipts {
            add(name, .widget, receipt)
        }
        for (name, receipt) in installed.paletteReceipts {
            add(name, .palette, receipt)
        }
        return entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var removedResults: [RemovedEntry] {
        guard !onlyUpdates, category == nil else { return [] }
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        var entries: [RemovedEntry] = []
        for entry in removedInstalled where kind == nil || entry.kind == kind {
            var matches = true
            for word in words where !entry.name.localizedStandardContains(word)
                && !entry.reason.localizedStandardContains(word)
            {
                matches = false
            }
            if matches { entries.append(entry) }
        }
        return entries
    }

    var packages: [CatalogPackage] {
        index?.packages ?? []
    }

    var categories: [CatalogCategory] {
        guard let kind else { return [] }
        return CatalogCategory.allCases.filter { $0.supports(kind) }
    }

    var results: [CatalogPackage] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        var matches: [CatalogPackage] = []
        for package in sorted where accepts(package, words: words) {
            matches.append(package)
        }
        return matches
    }

    func load() async {
        guard let source else {
            problem = String(localized: "The community catalog isn't available in this build yet.")
            return
        }
        loading = true
        defer { loading = false }
        do {
            try await configuration.ensureLoaded()
            async let index = service.refresh { try await source.catalog() }.value
            async let installed = scanInstalled()
            (self.index, self.installed) = try await (index, installed)
            resort()
            problem = nil
            service.publish(updates: updateCount, from: source)
            if selection == nil { selection = results.first?.id }
        } catch is CancellationError {
            return
        } catch {
            problem = Self.message(for: error)
        }
    }

    func status(of package: CatalogPackage) -> Status {
        guard let receipt = receipt(for: package) else {
            if let reason = incompatibility(of: package) { return .incompatible(reason) }
            return exists(package) ? .otherCopy : .available
        }
        guard receipt.catalog == package.id else { return .otherCopy }
        guard offers(package, newerThan: receipt), incompatibility(of: package) == nil else { return .installed }
        return .update(installed: receipt.version)
    }

    func blockedUpdate(of package: CatalogPackage) -> String? {
        guard let receipt = receipt(for: package), receipt.catalog == package.id,
              offers(package, newerThan: receipt)
        else { return nil }
        return incompatibility(of: package)
    }

    func isActive(_ package: CatalogPackage) -> Bool {
        switch package.kind {
        case .style: configuration.config.profile == package.name
        case .palette: configuration.config.themeName == package.name
        case .widget: false
        }
    }

    func showRemoved() {
        query = ""
        kind = nil
        category = nil
        onlyUpdates = false
        onlyInstalled = true
    }

    func requestInstall(_ package: CatalogPackage) {
        guard status(of: package) == .available else { return }
        confirmingInstall = package
    }

    func install(_ package: CatalogPackage) async {
        confirmingInstall = nil
        guard status(of: package) == .available else { return }
        await perform(package.id) { [self] in try await place(package, expected: nil) }
    }

    func requestUpdate(_ package: CatalogPackage) async {
        guard case .update = status(of: package), let receipt = receipt(for: package) else { return }
        let location = location(of: package)
        let kind = package.kind
        let name = package.name
        let shell = configuration.shellDirectory
        let changed = await Task.detached {
            if kind == .palette {
                return (try? ShellStyleInstaller.paletteHasChanges(name, in: shell, from: receipt)) ?? true
            }
            return (try? ShellStyleInstaller.hasChanges(in: location, from: receipt)) ?? true
        }.value
        let added = Self.addedCapabilities(package, since: receipt)
        if changed || !added.isEmpty {
            pendingUpdate = PendingUpdate(package: package, addedCapabilities: added, editedLocally: changed)
        } else {
            await update(package, confirmedEdits: false)
        }
    }

    func update(_ package: CatalogPackage, confirmedEdits: Bool) async {
        pendingUpdate = nil
        guard case .update = status(of: package), let receipt = receipt(for: package) else { return }
        let expected = ShellStyleInstaller.Expectation(receipt: receipt, confirmedEdits: confirmedEdits)
        await perform(package.id) { [self] in try await place(package, expected: expected) }
    }

    func remove(_ package: CatalogPackage) async {
        guard let receipt = receipt(for: package), receipt.catalog == package.id else { return }
        await perform(package.id) { [self] in try await removeInstalled(package.kind, package.name, receipt) }
    }

    func remove(_ entry: RemovedEntry) async {
        await perform(entry.id) { [self] in try await removeInstalled(entry.kind, entry.name, entry.receipt) }
    }

    func use(_ package: CatalogPackage) async {
        guard package.kind != .widget, receipt(for: package)?.catalog == package.id else { return }
        await perform(package.id) { [self] in
            switch package.kind {
            case .style: _ = try await configuration.selectProfile(package.name)
            case .palette: _ = try await configuration.selectTheme(package.name)
            case .widget: break
            }
            return nil
        }
    }

    private func resort() {
        sorted = packages.sorted(by: ordered)
    }

    private func perform(_ id: String, _ operation: () async throws -> URL?) async {
        busy.insert(id)
        defer { busy.remove(id) }
        do {
            let backup = try await operation()
            notice = backup.map { String(localized: "The previous copy is kept at \($0.path).") }
            installed = try await scanInstalled()
            service.publish(updates: updateCount, from: source)
        } catch is CancellationError {
            return
        } catch {
            notice = Self.message(for: error)
        }
    }
}

extension CommunityCatalog {
    private func removeInstalled(
        _ kind: CatalogKind, _ name: String, _ receipt: ShellStyleInstaller.Receipt
    ) async throws -> URL {
        switch kind {
        case .style: try await configuration.removeStyle(name, expected: receipt)
        case .widget: try await configuration.removeWidget(name, expected: receipt)
        case .palette: try await configuration.removePalette(name, expected: receipt)
        }
    }

    static func addedCapabilities(_ package: CatalogPackage, since receipt: ShellStyleInstaller.Receipt) -> [String] {
        let current = package.capabilityLines
        guard let previous = receipt.capabilities else { return current }
        let installed = CatalogPackage.capabilityLines(kind: package.kind, capabilities: previous)
        var added: [String] = []
        for line in current where !installed.contains(line) {
            added.append(line)
        }
        return added
    }

    static func message(for error: any Error) -> String {
        switch error {
        case let failure as CatalogVerification.Failure:
            String(
                localized: "The download didn't match the catalog, so nothing was installed: \(failure.localizedDescription)"
            )
        case let error as URLError:
            String(
                localized: "The catalog couldn't be reached. Check your connection, then try again: \(error.localizedDescription)"
            )
        default:
            error.localizedDescription
        }
    }

    private func place(_ package: CatalogPackage, expected: ShellStyleInstaller.Expectation?) async throws -> URL? {
        guard let source else { return nil }
        let payload = try await source.payload(for: package)
        let catalog = ShellStyleInstaller.Catalog(package)
        switch package.kind {
        case .style:
            return try await configuration.installStyle(
                payload, replacing: expected != nil, catalog: catalog, expected: expected
            )
        case .widget:
            return try await configuration.installWidget(
                payload, version: package.version, catalog: catalog, expected: expected
            )
        case .palette:
            return try await configuration.installPalette(
                payload, version: package.version, catalog: catalog, expected: expected
            )
        }
    }

    private func scanInstalled() async throws -> Installed {
        try await configuration.edit(refreshMetadata: false, scansSources: false) { shell in
            var installed = Installed()
            let layers = [shell] + ShellProfiles.names(in: shell).map { shell.appendingPathComponent($0) }
                + [ShellDefaults.bundled].compactMap(\.self)
            installed.paletteNames = ["native", ShellWallpaperPalette.themeName]
            for layer in layers {
                for folder in ShellConfig.widgetFolders(in: layer) {
                    installed.widgetNames.insert(folder.lastPathComponent)
                }
                for file in ShellProfiles.paletteFiles(in: layer) {
                    let name = file.deletingPathExtension().lastPathComponent
                    installed.paletteNames.insert(name)
                    if layer == shell, let receipt = try? ShellStyleInstaller.paletteReceipt(name, in: shell) {
                        installed.paletteReceipts[name] = receipt
                    }
                }
            }
            for folder in ShellConfig.widgetFolders(in: shell) {
                if let receipt = try? ShellStyleInstaller.receipt(in: folder) {
                    installed.widgetReceipts[folder.lastPathComponent] = receipt
                }
            }
            return (false, installed)
        }
    }

    private func receipt(for package: CatalogPackage) -> ShellStyleInstaller.Receipt? {
        switch package.kind {
        case .style: configuration.styles.first { $0.name == package.name }?.receipt
        case .widget: installed.widgetReceipts[package.name]
        case .palette: installed.paletteReceipts[package.name]
        }
    }

    private func exists(_ package: CatalogPackage) -> Bool {
        switch package.kind {
        case .style: configuration.styles.contains { $0.name == package.name }
        case .widget: installed.widgetNames.contains(package.name)
        case .palette: installed.paletteNames.contains(package.name)
        }
    }

    private func location(of package: CatalogPackage) -> URL {
        switch package.kind {
        case .style:
            configuration.shellDirectory.appendingPathComponent(package.name, isDirectory: true)
        case .widget:
            configuration.shellDirectory.appendingPathComponent(ShellStyleInstaller.widgetsFolder, isDirectory: true)
                .appendingPathComponent(package.name, isDirectory: true)
        case .palette:
            ShellStyleInstaller.paletteFile(package.name, in: configuration.shellDirectory)
        }
    }

    private func offers(_ package: CatalogPackage, newerThan receipt: ShellStyleInstaller.Receipt) -> Bool {
        guard let current = ReleaseVersion(receipt.version), let offered = ReleaseVersion(package.version) else {
            return false
        }
        return offered > current
    }

    private func incompatibility(of package: CatalogPackage) -> String? {
        let supported = package.kind == .style ? ShellStyleManifest.api : CatalogPackage.defaultAPI
        if package.api != supported {
            return String(localized: "Made for package API \(package.api); this OmniWM supports \(supported)")
        }
        guard let minimum = package.minOmniWM, let required = ReleaseVersion(minimum),
              let appVersion, appVersion < required
        else { return nil }
        return String(localized: "Needs OmniWM \(minimum) or later")
    }

    private func accepts(_ package: CatalogPackage, words: [String]) -> Bool {
        if let kind, package.kind != kind { return false }
        if let category, package.category != category { return false }
        if onlyInstalled || onlyUpdates {
            switch status(of: package) {
            case .installed: if onlyUpdates { return false }
            case .update: break
            default: return false
            }
        }
        for word in words where !package.matches(word) {
            return false
        }
        return true
    }

    private func ordered(_ lhs: CatalogPackage, _ rhs: CatalogPackage) -> Bool {
        switch sort {
        case .stars where lhs.stars != rhs.stars: return lhs.stars > rhs.stars
        case .newest where lhs.firstListedAt != rhs.firstListedAt: return lhs.firstListedAt > rhs.firstListedAt
        case .oldest where lhs.firstListedAt != rhs.firstListedAt: return lhs.firstListedAt < rhs.firstListedAt
        case .updated where lhs.lastPublishedAt != rhs.lastPublishedAt:
            return lhs.lastPublishedAt > rhs.lastPublishedAt
        case .name:
            let order = lhs.title.localizedStandardCompare(rhs.title)
            if order != .orderedSame { return order == .orderedAscending }
        default: break
        }
        return lhs.id < rhs.id
    }
}
