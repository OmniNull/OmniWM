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

    struct Installed: Equatable, Sendable {
        var widgetReceipts: [String: ShellStyleInstaller.Receipt] = [:]
        var widgetNames: Set<String> = []
    }

    let configuration: ShellConfigurationCoordinator
    let source: CommunityCatalogSource?
    private(set) var index: CatalogIndex?
    private(set) var sorted: [CatalogPackage] = []
    private(set) var installed = Installed()
    private(set) var loading = false
    private(set) var problem: String?
    private(set) var busy: Set<String> = []
    var notice: String?
    var confirming: CatalogPackage?
    var query = ""
    var kind: CatalogKind?
    var category: CatalogCategory?
    var onlyInstalled = false
    var onlyUpdates = false
    var sort = Sort.stars {
        didSet { resort() }
    }

    var selection: String?

    init(configuration: ShellConfigurationCoordinator, source: CommunityCatalogSource? = .current) {
        self.configuration = configuration
        self.source = source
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
            async let index = source.catalog()
            async let installed = scanInstalled()
            (self.index, self.installed) = try await (index, installed)
            resort()
            problem = nil
            if selection == nil { selection = results.first?.id }
        } catch is CancellationError {
            return
        } catch {
            problem = error.localizedDescription
        }
    }

    func status(of package: CatalogPackage) -> Status {
        if let reason = incompatibility(of: package) { return .incompatible(reason) }
        guard let receipt = receipt(for: package) else {
            return exists(package) ? .otherCopy : .available
        }
        guard receipt.catalog == package.id else { return .otherCopy }
        guard let current = ReleaseVersion(receipt.version), let offered = ReleaseVersion(package.version),
              offered > current
        else { return .installed }
        return .update(installed: receipt.version)
    }

    func isActive(_ package: CatalogPackage) -> Bool {
        package.kind == .style && configuration.config.profile == package.name
    }

    func install(_ package: CatalogPackage) async {
        guard status(of: package) == .available else { return }
        await perform(package) { [self] in try await place(package, expected: nil) }
    }

    func requestUpdate(_ package: CatalogPackage) async {
        guard case .update = status(of: package), let receipt = receipt(for: package) else { return }
        let folder = folder(of: package)
        let changed = await Task.detached {
            (try? ShellStyleInstaller.hasChanges(in: folder, from: receipt)) ?? true
        }.value
        if changed {
            confirming = package
        } else {
            await update(package, confirmedEdits: false)
        }
    }

    func update(_ package: CatalogPackage, confirmedEdits: Bool) async {
        confirming = nil
        guard case .update = status(of: package), let receipt = receipt(for: package) else { return }
        let expected = ShellStyleInstaller.Expectation(receipt: receipt, confirmedEdits: confirmedEdits)
        await perform(package) { [self] in try await place(package, expected: expected) }
    }

    func remove(_ package: CatalogPackage) async {
        guard let receipt = receipt(for: package), receipt.catalog == package.id else { return }
        await perform(package) { [self] in
            switch package.kind {
            case .style: try await configuration.removeStyle(package.name, expected: receipt)
            case .widget: try await configuration.removeWidget(package.name, expected: receipt)
            }
        }
    }

    func use(_ package: CatalogPackage) async {
        guard package.kind == .style, receipt(for: package)?.catalog == package.id else { return }
        await perform(package) { [self] in
            _ = try await configuration.selectProfile(package.name)
            return nil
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
        }
    }

    private func resort() {
        sorted = packages.sorted(by: ordered)
    }

    private func perform(_ package: CatalogPackage, _ operation: () async throws -> URL?) async {
        busy.insert(package.id)
        defer { busy.remove(package.id) }
        do {
            let backup = try await operation()
            notice = backup.map { String(localized: "The previous copy is kept at \($0.path).") }
            installed = try await scanInstalled()
        } catch is CancellationError {
            return
        } catch {
            notice = error.localizedDescription
        }
    }

    private func scanInstalled() async throws -> Installed {
        try await configuration.edit(refreshMetadata: false, scansSources: false) { shell in
            var installed = Installed()
            let layers = [shell] + ShellProfiles.names(in: shell).map { shell.appendingPathComponent($0) }
                + [ShellDefaults.bundled].compactMap(\.self)
            for layer in layers {
                for folder in ShellConfig.widgetFolders(in: layer) {
                    installed.widgetNames.insert(folder.lastPathComponent)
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
        }
    }

    private func exists(_ package: CatalogPackage) -> Bool {
        switch package.kind {
        case .style: configuration.styles.contains { $0.name == package.name }
        case .widget: installed.widgetNames.contains(package.name)
        }
    }

    private func folder(of package: CatalogPackage) -> URL {
        switch package.kind {
        case .style:
            configuration.shellDirectory.appendingPathComponent(package.name, isDirectory: true)
        case .widget:
            configuration.shellDirectory.appendingPathComponent(ShellStyleInstaller.widgetsFolder, isDirectory: true)
                .appendingPathComponent(package.name, isDirectory: true)
        }
    }

    private func incompatibility(of package: CatalogPackage) -> String? {
        guard let minimum = package.minOmniWM, let required = ReleaseVersion(minimum),
              let app = Bundle.main.releaseVersion, app < required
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

extension ShellStyleInstaller.Catalog {
    init(_ package: CatalogPackage) {
        self.init(
            id: package.id,
            kind: package.kind.rawValue,
            commit: package.commit,
            origin: .init(repository: package.repository.id, kind: package.kind.rawValue, path: package.path)
        )
    }
}

extension CatalogPackage {
    func matches(_ word: String) -> Bool {
        if title.localizedStandardContains(word) || name.localizedStandardContains(word)
            || summary.localizedStandardContains(word) || category.rawValue.localizedStandardContains(word)
            || repository.fullName.localizedStandardContains(word)
        {
            return true
        }
        if let description, description.localizedStandardContains(word) { return true }
        if let author, author.localizedStandardContains(word) { return true }
        for tag in tags where tag.localizedStandardContains(word) {
            return true
        }
        return false
    }
}
