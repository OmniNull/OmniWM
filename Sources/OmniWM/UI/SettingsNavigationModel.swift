// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Observation

struct SettingsRoute: Equatable, Hashable {
    var section: SettingsSection
    var tab: String?
    var anchor: String?
    var itemID: String?
    var requiresAllDisplays = false
}

@MainActor
@Observable
final class SettingsNavigationModel {
    private(set) var route = SettingsRoute(section: .general)
    private(set) var pendingRoute: SettingsRoute?
    private(set) var hasPendingMonitorSetupPresentation = false
    let ruleEditorState = AppRulesEditorState()
    var launcherEditorRequest: LauncherEditorRequest?
    var searchText = "" {
        didSet {
            guard oldValue != searchText else { return }
            searchResults = SettingsSearchIndex.results(for: searchText)
            selectedSearchResultID = nil
        }
    }

    private(set) var searchResults: [SettingsSearchEntry] = []
    var selectedSearchResultID: String?
    var spacingDisplay: MonitorOverrideTarget.ID?
    var spacingFullscreenPreview = false
    private(set) var searchReveal: SearchReveal?
    var searchAnchor: String? {
        searchReveal?.route.anchor
    }

    var canReturnToSearch: Bool {
        lastSearch != nil
    }

    private var lastSearch: SearchReturn?
    @ObservationIgnored private var pendingRequest: PendingRequest?

    var pendingRequestID: UUID? {
        pendingRequest?.id
    }

    struct SearchReveal: Equatable {
        let id = UUID()
        let route: SettingsRoute
    }

    private struct PendingRequest {
        let id = UUID()
        let destination: SettingsRoute?
        var search: SearchAction?
        var ruleDraft: AppRuleDraft?
    }

    private struct SearchReturn {
        let route: SettingsRoute
        let text: String
        let selection: String
    }

    private enum SearchAction {
        case open(SearchReturn)
        case restore(SearchReturn)
    }

    @ObservationIgnored var leaveGuard: (@MainActor (SettingsRoute?) -> Bool)?
    @ObservationIgnored var closeWindow: (@MainActor () -> Void)?

    var section: SettingsSection {
        get { route.section }
        set { request(SettingsRoute(section: newValue)) }
    }

    func selectSidebarSection(_ section: SettingsSection) {
        if section == self.section.sidebarSection {
            clearSearch()
        } else {
            self.section = section
        }
    }

    func request(_ destination: SettingsRoute) {
        request(destination, from: nil)
    }

    func openSearchResult(_ result: SettingsSearchEntry) {
        let originRoute = route == SettingsRoute(section: .styles) ? SettingsRoute(section: .styles, tab: "bar") : route
        let origin = SearchReturn(route: originRoute, text: searchText, selection: result.id)
        request(result.route, from: .open(origin))
    }

    func returnToSearch() {
        guard let lastSearch else { return }
        request(lastSearch.route, from: .restore(lastSearch))
    }

    func clearSearch() {
        searchText = ""
        selectedSearchResultID = nil
    }

    private func request(_ destination: SettingsRoute, from search: SearchAction?, ruleDraft: AppRuleDraft? = nil) {
        guard route != destination || search != nil || ruleDraft != nil else { return }
        pendingRequest = PendingRequest(destination: destination, search: search, ruleDraft: ruleDraft)
        let needsLeaveGuard = switch search {
        case .restore: route != destination
        default: route.section != destination.section
        }
        if ruleEditorState.isDirty, ruleDraft != nil || (route != destination && route.section == .appRules) {
            pendingRoute = destination
        } else if !needsLeaveGuard || leaveGuard?(destination) != true {
            proceed(to: destination)
        }
    }

    func deferWindowClose() -> Bool {
        guard let leaveGuard else { return false }
        pendingRequest = PendingRequest(destination: nil)
        if leaveGuard(nil) { return true }
        pendingRequest = nil
        return false
    }

    func proceed(to destination: SettingsRoute?, requestID: UUID? = nil) {
        let request = pendingRequest.flatMap { $0.destination == destination ? $0 : nil }
        guard requestID == nil || requestID == request?.id else { return }
        pendingRequest = nil
        guard let destination else { return closeWindow?() ?? () }
        switch request?.search {
        case let .restore(origin): restore(origin)
        case let .open(origin): apply(destination, from: origin)
        case nil: apply(destination, from: nil)
        }
        if let draft = request?.ruleDraft {
            ruleEditorState.requestedDraft = draft
        }
    }

    private func restore(_ search: SearchReturn) {
        route = search.route
        searchReveal = nil
        searchText = search.text
        selectedSearchResultID = search.selection
        lastSearch = nil
    }

    private func apply(_ destination: SettingsRoute, from search: SearchReturn?) {
        route = destination
        lastSearch = search
        searchReveal = search.map { _ in SearchReveal(route: destination) }
        clearSearch()
    }

    func discardAndNavigate() {
        guard let pendingRoute else { return }
        ruleEditorState.isDirty = false
        self.pendingRoute = nil
        proceed(to: pendingRoute)
    }

    func reflect(_ destination: SettingsRoute) {
        route = destination
    }

    func presentLauncherEntry(_ request: LauncherEditorRequest) {
        launcherEditorRequest = request
        self.request(SettingsRoute(section: .launcher))
    }

    func cancelNavigation(requestID: UUID? = nil) {
        guard requestID == nil || requestID == pendingRequestID else { return }
        if section != .launcher { launcherEditorRequest = nil }
        if pendingRoute?.section == .monitors || route.section != .monitors {
            hasPendingMonitorSetupPresentation = false
        }
        pendingRoute = nil
        pendingRequest = nil
    }

    func moveSearchSelection(by step: Int) {
        guard !searchResults.isEmpty else { return }
        let current = searchResults.firstIndex { $0.id == selectedSearchResultID } ?? 0
        let next = min(searchResults.count - 1, max(0, current + step))
        selectedSearchResultID = searchResults[next].id
    }

    @discardableResult
    func openSelectedSearchResult() -> Bool {
        guard let result = searchResults.first(where: { $0.id == selectedSearchResultID }) ?? searchResults.first
        else { return false }
        openSearchResult(result)
        return true
    }

    func selectTab(_ tab: String) {
        request(SettingsRoute(section: route.section, tab: tab))
    }

    func presentRuleDraft(_ draft: AppRuleDraft) {
        request(SettingsRoute(section: .appRules), from: nil, ruleDraft: draft)
    }

    func requestMonitorSetupPresentation() {
        request(SettingsRoute(section: .monitors))
        hasPendingMonitorSetupPresentation = true
    }

    func consumeMonitorSetupPresentationRequest() -> Bool {
        guard section == .monitors, hasPendingMonitorSetupPresentation else { return false }
        hasPendingMonitorSetupPresentation = false
        return true
    }
}
