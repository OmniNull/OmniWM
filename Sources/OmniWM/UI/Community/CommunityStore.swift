// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Observation
import OmniWMCatalog

@MainActor
@Observable
final class CommunityStore {
    enum Shelf: Hashable {
        case everything
        case kind(CatalogKind)
        case installed
    }

    let catalog: CommunityCatalog
    let desktop: ShellDesktopEditor
    let editor: BarEditor
    let pictures: CommunityPictures
    private(set) var draft = CommunityDraft()
    private(set) var shelf = Shelf.everything
    private(set) var isMixed = true
    var opened: CommunityListing.ID? {
        didSet { if opened != oldValue { isInside = false } }
    }

    var isInside = false
    private(set) var origin: CGPoint?
    var done: Done?
    var fetching: String?
    var isApplying = false
    @ObservationIgnored var pending: CommunityDraft?
    var isAddingRepository = false
    private(set) var trial: CommunityTrial
    @ObservationIgnored private var tried: [CommunityStyleOffer] = []
    @ObservationIgnored private let makeTrial: () -> CommunityTrial
    @ObservationIgnored let session: URLSession
    @ObservationIgnored let openPage: (URL) -> Void

    init(
        catalog: CommunityCatalog, desktop: ShellDesktopEditor, session: URLSession = .shared,
        openPage: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
        makeTrial: @escaping () -> CommunityTrial = { CommunityTrial() }
    ) {
        self.session = session
        self.openPage = openPage
        pictures = CommunityPictures(session: session)
        self.catalog = catalog
        self.desktop = desktop
        self.makeTrial = makeTrial
        trial = makeTrial()
        editor = BarEditor(desktop: desktop)
    }

    var shelves: [Shelf] {
        let kinds = Set(catalog.sorted.map(\.kind))
        let shown = [CatalogKind.style, .widget, .flex, .palette, .app].filter { kinds.contains($0) }
        return [.everything] + shown.map(Shelf.kind)
    }

    var openedListing: CommunityListing? {
        opened.flatMap { id in catalog.listing(id) ?? catalog.results.first { $0.id == id } }
    }

    var listings: [CommunityListing] {
        let results = catalog.results
        guard shelf == .everything else { return isMixed ? Self.mixed(results) : results }
        let ids = Set(results.map(\.id))
        let shown = results.filter { listing in
            guard listing.kind == .flex, let widget = catalog.partner(of: listing) else { return true }
            return !ids.contains(widget.id)
        }
        return isMixed ? Self.mixed(shown) : shown
    }

    func show(_ shelf: Shelf) {
        self.shelf = shelf
        catalog.onlyUpdates = false
        catalog.onlyInstalled = shelf == .installed
        catalog.category = nil
        if case let .kind(kind) = shelf { catalog.kind = kind }
        else { catalog.kind = nil }
    }

    var isWorking: Bool {
        isApplying || catalog.reviewTask != nil || editor.isSwitching
    }

    var asksFirst: Bool {
        draft.picks.compactMap(catalog.listing).contains { !$0.isOfficial && !catalog.exists($0) }
    }

    func showUpdates() {
        show(.installed)
        catalog.onlyUpdates = true
    }

    func open(_ listing: CommunityListing, from origin: CGPoint?) {
        self.origin = origin
        opened = listing.id
    }

    func sort(by sort: CommunityCatalog.Sort?) {
        isMixed = sort == nil
        catalog.sort = sort ?? .stars
    }

    func toggle(_ listing: CommunityListing) {
        guard !isWorking, draft.contains(listing.id) || catalog.canTry(listing) else { return }
        draft.toggle(listing)
        done = nil
    }

    func addRepository(_ address: String) async -> Bool {
        guard await catalog.addRepository(address) else { return false }
        shelf = .everything
        return true
    }

    func clear() {
        guard !isWorking else { return }
        draft = CommunityDraft()
    }

    func refuse(_ ids: Set<CommunityListing.ID>) {
        draft.keep { !ids.contains($0) }
    }

    func drop(_ used: CommunityDraft) {
        draft.keep { !used.contains($0) }
    }

    func close() {
        catalog.cancelRecipe()
        cancelReview()
        editor.confirmation.canPresent = nil
        editor.confirmation.discard()
        trial.end()
    }

    func tidy() {
        let offers = catalog.styleOffers.filter(\.official)
        if !tried.isEmpty, offers != tried {
            trial.end()
            trial = makeTrial()
        }
        tried = offers
        draft.keep { id in catalog.listing(id).map(catalog.canTry) == true }
        if openedListing == nil { opened = nil }
    }

    static func mixed(_ listings: [CommunityListing]) -> [CommunityListing] {
        let ranks = Dictionary(uniqueKeysWithValues: CommunityLook.styles.enumerated().map { ($1.key, $0) })
        let own = listings.filter { $0.isOfficial }.sorted {
            (ranks[$0.name] ?? ranks.count, $0.name) < (ranks[$1.name] ?? ranks.count, $1.name)
        }
        let styles = own + listings.filter { $0.kind == .style && !$0.isOfficial }
        let widgets = listings.filter { $0.kind == .widget }
        let others = widgets.filter { $0.blockPicture != nil } + widgets.filter { $0.blockPicture == nil }
            + listings.filter { $0.kind != .style && $0.kind != .widget }
        var mixed: [CommunityListing] = []
        for index in 0 ..< max(styles.count, others.count) {
            if index < styles.count { mixed.append(styles[index]) }
            if index < others.count { mixed.append(others[index]) }
        }
        return mixed
    }
}
