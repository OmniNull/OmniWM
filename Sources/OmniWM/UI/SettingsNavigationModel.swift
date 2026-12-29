// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation

struct SettingsRoute: Equatable, Hashable {
    var section: SettingsSection
    var tab: String?
    var anchor: String?
    var itemID: String?
}

enum SettingsTab: CaseIterable {
    case pinned
    case all

    var title: String {
        switch self {
        case .pinned: "Pinned"
        case .all: "All Settings"
        }
    }

    var icon: String {
        switch self {
        case .pinned: "pin.fill"
        case .all: "square.grid.2x2"
        }
    }
}

enum SettingsDestination: Equatable, Hashable {
    case tab(SettingsTab)
    case page(SettingsRoute)
}

@MainActor
@Observable
final class SettingsNavigationModel {
    private(set) var route = SettingsRoute(section: .general)
    private(set) var tab = SettingsTab.pinned
    private(set) var showsPage = false
    private(set) var isEditingPins = false
    var galleryTopic: SettingsTopic?
    private(set) var visit = 0
    private var pendingRuleDraft: AppRuleDraft?
    private(set) var hasPendingMonitorSetupPresentation = false
    let ruleEditorState = AppRulesEditorState()
    var launcherEditorRequest: LauncherEditorRequest?
    private(set) var searchSelection = 0
    var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            searchSelection = 0
            if searchText.isEmpty { commands = [] }
            searchResults = SettingsSearchIndex.results(
                for: searchText, commands: commands, unusedLayout: unusedLayout
            )
        }
    }

    @ObservationIgnored private var commands: [SettingsSearchEntry] = []
    @ObservationIgnored private(set) var unusedLayout: LayoutType?

    func search(_ text: String, in settings: SettingsStore) {
        if commands.isEmpty, !text.isEmpty { commands = SettingsSearchIndex.commands(settings.hotkeyBindings) }
        unusedLayout = settings.workspaces.unusedLayout
        searchText = text
    }

    private(set) var searchResults: [SettingsSearchEntry] = []

    let undo = SettingsUndo()
    @ObservationIgnored var leaveGuard: (@MainActor (SettingsDestination?) -> Bool)?
    @ObservationIgnored var closeWindow: (@MainActor () -> Void)?

    var section: SettingsSection {
        get { route.section }
        set { request(SettingsRoute(section: newValue)) }
    }

    var title: String {
        showsPage ? route.pageTitle : HostedWindowMetadata.settingsTitle
    }

    var destination: SettingsDestination {
        showsPage ? .page(route) : .tab(tab)
    }

    var showsUndo: Bool {
        !showsPage || route.section != .styles
    }

    func request(_ route: SettingsRoute) {
        request(.page(route))
    }

    func request(_ destination: SettingsDestination) {
        guard destination != self.destination else {
            searchText = ""
            isEditingPins = false
            visit += 1
            return
        }
        if staysOnPage(destination) || leaveGuard?(destination) != true { open(destination) }
    }

    func proceed(to destination: SettingsDestination?) {
        guard let destination else { return closeWindow?() ?? () }
        open(destination)
        if case let .page(route) = destination, route.section == .appRules, let pendingRuleDraft {
            ruleEditorState.requestedDraft = pendingRuleDraft
            self.pendingRuleDraft = nil
        }
    }

    func startOver() {
        cancelNavigation()
        open(.tab(.pinned))
    }

    func editPins(_ topic: SettingsTopic? = nil) {
        request(.tab(.pinned))
        guard destination == .tab(.pinned) else { return }
        galleryTopic = topic
        isEditingPins = true
    }

    func finishEditingPins() {
        isEditingPins = false
    }

    func reflect(_ destination: SettingsRoute) {
        route = destination
    }

    private func staysOnPage(_ destination: SettingsDestination) -> Bool {
        guard showsPage, case let .page(route) = destination else { return false }
        return route.section == self.route.section
    }

    private func open(_ destination: SettingsDestination) {
        switch destination {
        case let .tab(tab):
            self.tab = tab
            showsPage = false
        case let .page(route):
            self.route = route
            showsPage = true
        }
        isEditingPins = false
        searchText = ""
        visit += 1
    }

    func moveSearchSelection(by offset: Int) {
        searchSelection = max(0, min(searchResults.count - 1, searchSelection + offset))
    }

    func openSearchResult() {
        if searchResults.indices.contains(searchSelection) { request(searchResults[searchSelection].route) }
    }

    func presentLauncherEntry(_ request: LauncherEditorRequest) {
        launcherEditorRequest = request
        self.request(SettingsRoute(section: .launcher))
    }

    func cancelNavigation() {
        if section != .launcher { launcherEditorRequest = nil }
        if section != .monitors { hasPendingMonitorSetupPresentation = false }
        pendingRuleDraft = nil
    }

    func selectTab(_ tab: String) {
        request(SettingsRoute(section: route.section, tab: tab))
    }

    func presentRuleDraft(_ draft: AppRuleDraft) {
        let destination = SettingsDestination.page(SettingsRoute(section: .appRules))
        request(destination)
        if self.destination == destination { ruleEditorState.requestedDraft = draft }
        else { pendingRuleDraft = draft }
    }

    func requestMonitorSetupPresentation() {
        request(SettingsRoute(section: .monitors))
        hasPendingMonitorSetupPresentation = true
    }

    func consumeMonitorSetupPresentationRequest() -> Bool {
        guard showsPage, section == .monitors, hasPendingMonitorSetupPresentation else { return false }
        hasPendingMonitorSetupPresentation = false
        return true
    }
}
