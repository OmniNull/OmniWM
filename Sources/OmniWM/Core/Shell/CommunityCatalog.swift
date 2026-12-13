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
        case otherCopy(from: String?)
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
        let listing: CommunityListing
        let addedCapabilities: [String]
        let addedHosts: [ShellNetworkHostDelta.Change]
        let programs: [String]
        let editedLocally: Bool
        let receipt: ShellStyleInstaller.Receipt
        let prepared: ShellPreparedNetworkUpdate?

        var id: String {
            listing.id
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
        var appReceipts: [String: ShellStyleInstaller.Receipt] = [:]
        var appNames: Set<String> = [ShellAppWindowManager.exampleID]
    }

    static let officialStyleSource: (any ShellStyleSource)? =
        ShellStyleRepository.current ?? ShellGitHubStyleSource.official()

    let configuration: ShellConfigurationCoordinator
    let source: CommunityCatalogSource?
    let service: CommunityCatalogService
    let appVersion: ReleaseVersion?
    let officialSource: (any ShellStyleSource)?
    let flexRecipes: FlexRecipeStore?
    let updateSourceID: String?
    private(set) var index: CatalogIndex?
    private(set) var sorted: [CommunityListing] = []
    var styleOffers: [CommunityStyleOffer] = []
    var styleWarnings: [String] = []
    var deferredSources: [CommunityDeferredSource] = []
    var browsing = false
    var browseProblem: String?
    @ObservationIgnored var browseTask: Task<CommunityStyleSession.Snapshot, any Error>?
    @ObservationIgnored var browseID: UUID?
    @ObservationIgnored private var replacingReceipt: ShellStyleInstaller.Receipt?
    private(set) var installed = Installed()
    private(set) var loading = false
    private(set) var problem: String?
    private(set) var busy: Set<String> = []
    var notice: String?
    @ObservationIgnored var openApp: ((String) async -> Bool)?
    var confirmingInstall: CommunityListing?
    var confirmingReplace: CommunityListing?
    var prepared: PreparedPackage?
    var confirmingRecipe: RecipeConfirmation?
    @ObservationIgnored var flexRuntime: FlexRecipeRuntime?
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
        service: CommunityCatalogService = .shared, appVersion: ReleaseVersion? = Bundle.main.releaseVersion,
        officialSource: (any ShellStyleSource)? = CommunityCatalog.officialStyleSource,
        flexRecipes: FlexRecipeStore? = nil
    ) {
        self.configuration = configuration
        self.source = source
        self.service = service
        self.appVersion = appVersion ?? source?.appVersion
        self.officialSource = officialSource
        self.flexRecipes = flexRecipes
        updateSourceID = Self.sourceID(catalog: source, official: officialSource)
    }

    var updateCount: Int {
        var count = 0
        for listing in sorted {
            if case .update = status(of: listing) { count += 1 }
        }
        return count
    }

    var removedInstalled: [RemovedEntry] {
        let removals = removalsByID
        guard !removals.isEmpty else { return [] }
        var entries: [RemovedEntry] = []
        func add(_ name: String, _ kind: CatalogKind, _ receipt: ShellStyleInstaller.Receipt?) {
            guard let receipt,
                  let removal = removal(for: name, kind: kind, receipt: receipt, in: removals)
            else { return }
            entries.append(RemovedEntry(
                id: removal.id, name: name, kind: kind, reason: removal.reason, critical: removal.critical,
                receipt: receipt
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
        for (name, receipt) in installed.appReceipts {
            add(name, .app, receipt)
        }
        for recipe in flexRecipes?.recipes ?? [] {
            add(recipe.name, .flex, recipe.receipt)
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

    var results: [CommunityListing] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        var matches: [CommunityListing] = []
        for package in sorted where accepts(package, words: words) {
            matches.append(package)
        }
        let locals = localRecipes(besides: sorted).filter { accepts($0, words: words) }
        return locals.isEmpty ? matches : (matches + locals).sorted(by: ordered)
    }

    func load() async {
        await load(refreshingStyles: false)
    }

    func reload() async {
        await load(refreshingStyles: true)
    }

    func load(refreshingStyles: Bool, includesBrowsedRepositories: Bool = true) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            try await configuration.ensureLoaded()
            let requests = styleRequests(includingBrowsed: includesBrowsedRepositories)
            async let catalog = fetchIndex()
            async let copies = scanInstalled()
            async let styles = fetchStyles(requests, refreshing: refreshingStyles)
            let (loadedIndex, loadedCopies, loadedStyles) = try await (catalog, copies, styles)
            try Task.checkCancellation()
            if let loadedIndex {
                switch loadedIndex {
                case let .success(fetch): index = fetch.index
                    problem = fetch.stale
                case let .failure(error): problem = Self.message(for: error)
                }
            } else {
                problem = nil
            }
            installed = loadedCopies
            updateStyleOffers(includingBrowsed: includesBrowsedRepositories)
            if index != nil || loadedStyles.values.contains(where: { $0.batch != nil }) {
                service.publish(updates: updateCount, sourceID: updateSourceID)
            }
            if selection == nil { selection = results.first?.id }
        } catch is CancellationError {
            return
        } catch {
            problem = Self.message(for: error)
        }
    }

    func status(of listing: CommunityListing) -> Status {
        guard let receipt = receipt(for: listing) else {
            if case .catalog = listing, let reason = incompatibility(of: listing) { return .incompatible(reason) }
            if exists(listing) { return .otherCopy(from: nil) }
            if let reason = incompatibility(of: listing) { return .incompatible(reason) }
            return .available
        }
        guard listing.owns(receipt) else { return .otherCopy(from: CommunityListing.sourceDisplayName(receipt.source)) }
        guard offers(listing, newerThan: receipt), incompatibility(of: listing) == nil else { return .installed }
        return .update(installed: receipt.version)
    }

    func blockedUpdate(of listing: CommunityListing) -> String? {
        guard let receipt = receipt(for: listing), listing.owns(receipt), offers(listing, newerThan: receipt) else {
            return nil
        }
        return incompatibility(of: listing)
    }

    func isActive(_ package: CommunityListing) -> Bool {
        switch package.kind {
        case .style: configuration.config.profile == package.name
        case .palette: configuration.config.themeName == package.name
        case .flex: flexRecipes?.rows.first { $0.name == package.name }?.enabled == true
        case .widget,
             .app: false
        }
    }

    func showRemoved() {
        query = ""
        kind = nil
        category = nil
        onlyUpdates = false
        onlyInstalled = true
    }
}

extension CommunityCatalog {
    func requestInstall(_ listing: CommunityListing) async {
        guard canInstall(listing), let prepared = await prepare(listing), canInstall(listing) else { return }
        if listing.isOfficial, prepared.programs.isEmpty {
            await install(prepared)
        } else if confirmationSlotIsFree {
            self.prepared = prepared
            confirmingInstall = listing
        }
    }

    func install(_ listing: CommunityListing) async {
        guard confirmingInstall == listing, let prepared = takePrepared(listing) else { return }
        confirmingInstall = nil
        await install(prepared)
    }

    func requestReplace(_ listing: CommunityListing) async {
        guard canReplace(listing) else { return }
        let receipt = receipt(for: listing)
        guard let prepared = await prepare(listing), canReplace(listing), receipt == self.receipt(for: listing),
              confirmationSlotIsFree else { return }
        self.prepared = prepared
        replacingReceipt = receipt
        confirmingReplace = listing
    }

    func replace(_ listing: CommunityListing) async {
        guard confirmingReplace == listing else { return }
        let receipt = replacingReceipt
        confirmingReplace = nil
        replacingReceipt = nil
        guard let prepared = takePrepared(listing), canReplace(listing),
              receipt == self.receipt(for: listing) else { return }
        await perform(listing.id) { [self] in
            try await configuration.replaceStyle(prepared.payload, expectedReceipt: receipt)
        }
    }

    func whileBusy(_ id: String, _ work: () async -> Void) async {
        guard busy.insert(id).inserted else { return }
        defer { busy.remove(id) }
        await work()
    }

    func cancelConfirmation() {
        confirmingInstall = nil
        confirmingReplace = nil
        replacingReceipt = nil
        prepared = nil
    }

    func canRemove(_ listing: CommunityListing) -> Bool {
        if case .style = listing { return exists(listing) }
        guard let receipt = receipt(for: listing) else { return false }
        return listing.owns(receipt)
    }

    func remove(_ listing: CommunityListing) async {
        guard canRemove(listing) else { return }
        let receipt = receipt(for: listing)
        await perform(listing.id) { [self] in try await removeInstalled(listing.kind, listing.name, receipt) }
    }

    func remove(_ entry: RemovedEntry) async {
        await perform(entry.id) { [self] in try await removeInstalled(entry.kind, entry.name, entry.receipt) }
    }

    func use(_ listing: CommunityListing) async {
        guard listing.kind == .style || listing.kind == .palette, let receipt = receipt(for: listing),
              listing.owns(receipt)
        else { return }
        await perform(listing.id) { [self] in
            switch listing.kind {
            case .style: _ = try await configuration.selectProfile(listing.name)
            case .palette: _ = try await configuration.selectTheme(listing.name)
            case .widget,
                 .app,
                 .flex: break
            }
            return nil
        }
    }

    func resort() {
        sorted = mergedListings().sorted(by: ordered)
    }

    func perform(_ id: String, _ operation: () async throws -> URL?) async {
        guard busy.insert(id).inserted else { return }
        defer { busy.remove(id) }
        do {
            let backup = try await operation()
            notice = backup.map { "The previous copy is kept at \($0.path)." }
            installed = try await scanInstalled()
            updateStyleOffers()
            service.publish(updates: updateCount, sourceID: updateSourceID)
        } catch is CancellationError {
            return
        } catch {
            notice = Self.message(for: error)
        }
    }
}

extension CommunityCatalog {
    private func removeInstalled(
        _ kind: CatalogKind, _ name: String, _ receipt: ShellStyleInstaller.Receipt?
    ) async throws -> URL {
        if kind == .style { return try await configuration.removeStyle(name, expected: receipt) }
        guard let receipt else { throw ShellStyleInstaller.Failure("\(name) is not installed") }
        if kind == .widget { return try await configuration.removeWidget(name, expected: receipt) }
        if kind == .app { return try await configuration.removeApp(name, expected: receipt) }
        if kind == .flex {
            guard let flexRecipes else { throw ShellStyleInstaller.Failure("OmniFlex recipes aren't available here") }
            guard let current = flexRecipes.recipes.first(where: { $0.name == name }), current.receipt == receipt else {
                throw ShellStyleInstaller.Failure("\(name) changed. Review it again.")
            }
            if current.enabled {
                guard let flexRuntime else { throw ShellStyleInstaller.Failure("Turn \(name) off first.") }
                try flexRuntime.turnOff(name)
            }
            return try flexRecipes.remove(name, expected: receipt)
        }
        return try await configuration.removePalette(name, expected: receipt)
    }

    static func message(for error: any Error) -> String {
        switch error {
        case let failure as CatalogVerification.Failure:
            "The download didn't match the catalog, so nothing was installed: \(failure.localizedDescription)"
        case let error as URLError:
            "The catalog couldn't be reached. Check your connection, then try again: \(error.localizedDescription)"
        default:
            error.localizedDescription
        }
    }

    private func canInstall(_ listing: CommunityListing) -> Bool {
        if case .installed = listing { return false }
        return status(of: listing) == .available && !isRemoved(listing)
    }

    func canReplace(_ listing: CommunityListing) -> Bool {
        guard case .style = listing, case .otherCopy = status(of: listing) else { return false }
        return !isRemoved(listing) && incompatibility(of: listing) == nil
    }

    private func install(_ prepared: PreparedPackage) async {
        guard canInstall(prepared.listing) else { return }
        await perform(prepared.listing.id) { [self] in
            switch prepared.listing {
            case .style:
                return try await configuration.installStyle(prepared.payload, replacing: false, expected: nil)
            case let .catalog(package):
                return try await placeCatalogPackage(package, payload: prepared.payload, expected: nil)
            case .installed,
                 .recipe:
                return nil
            }
        }
    }

    private func prepare(_ listing: CommunityListing) async -> PreparedPackage? {
        guard busy.insert(listing.id).inserted else { return nil }
        defer { busy.remove(listing.id) }
        do {
            switch listing {
            case let .style(offer):
                let fetched = try await Self.fetchStyle(offer)
                return PreparedPackage(listing: listing, payload: fetched.payload, programs: fetched.programs)
            case let .catalog(package):
                guard let source else { return nil }
                return try await PreparedPackage(
                    listing: listing, payload: source.payload(for: package),
                    programs: package.capabilities.programs.map(\.path)
                )
            case .installed,
                 .recipe:
                return nil
            }
        } catch is CancellationError {
            return nil
        } catch {
            notice = Self.message(for: error)
            return nil
        }
    }

    private func accepts(_ package: CommunityListing, words: [String]) -> Bool {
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

    private func ordered(_ lhs: CommunityListing, _ rhs: CommunityListing) -> Bool {
        let comparison: Bool? = switch sort {
        case .stars: compare(lhs.stars, rhs.stars, descending: true)
        case .newest: compare(lhs.firstListedAt, rhs.firstListedAt, descending: true)
        case .oldest: compare(lhs.firstListedAt, rhs.firstListedAt, descending: false)
        case .updated: compare(lhs.lastPublishedAt, rhs.lastPublishedAt, descending: true)
        case .name: nil
        }
        if let comparison { return comparison }
        if sort == .name {
            let order = lhs.title.localizedStandardCompare(rhs.title)
            if order != .orderedSame { return order == .orderedAscending }
        }
        return lhs.id < rhs.id
    }

    private func compare<Value: Comparable>(_ lhs: Value?, _ rhs: Value?, descending: Bool) -> Bool? {
        guard lhs != rhs else { return nil }
        guard let lhs else { return false }
        guard let rhs else { return true }
        return descending ? lhs > rhs : lhs < rhs
    }
}
