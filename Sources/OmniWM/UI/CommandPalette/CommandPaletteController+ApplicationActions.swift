// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

struct CommandPaletteApplicationActions {
    enum Action: Equatable {
        case open, reveal, copy, copyPath, copyName, copyIdentifier
        case running(CommandPaletteRunningAction)

        var title: String {
            switch self {
            case .open: "Open"
            case .reveal: "Show in Finder"
            case .copy: "Copy"
            case .copyPath: "Copy Path"
            case .copyName: "Copy Name"
            case .copyIdentifier: "Copy Bundle Identifier"
            case .running(.hide): "Hide"
            case .running(.quit): "Quit"
            case .running(.restart): "Restart"
            case .running(.forceQuit): "Force Quit"
            }
        }

        var rowID: String {
            switch self {
            case .open: "app-action-Open"
            case .reveal: "app-action-Show-in-Finder"
            case .copy: "app-action-Copy"
            case .copyPath: "app-action-Copy-Path"
            case .copyName: "app-action-Copy-Name"
            case .copyIdentifier: "app-action-Copy-Bundle-Identifier"
            case .running(.hide): "app-action-Hide"
            case .running(.quit): "app-action-Quit"
            case .running(.restart): "app-action-Restart"
            case .running(.forceQuit): "app-action-Force-Quit"
            }
        }

        var symbol: String {
            switch self {
            case .open: "arrow.up.forward.app"
            case .reveal: "folder"
            case .copy,
                 .copyPath,
                 .copyName,
                 .copyIdentifier: "document.on.document"
            case .running(.hide): "eye.slash"
            case .running(.quit): "power"
            case .running(.restart): "arrow.clockwise"
            case .running(.forceQuit): "bolt.fill"
            }
        }
    }

    let item: LauncherApplicationResult
    let selection: CommandPaletteSelectionID?
    let runningApplication: NSRunningApplication?
    private let actions: [Action]
    private(set) var filtered: [Action] = []
    private(set) var rowIDs: [String] = []
    private(set) var selected = 0
    var query = "" {
        didSet { filter() }
    }

    @MainActor
    init(
        item: LauncherApplicationResult, selection: CommandPaletteSelectionID? = nil,
        environment: CommandPaletteEnvironment
    ) {
        self.item = item
        self.selection = selection
        runningApplication = CommandPaletteRunningAction.target(
            for: item,
            selection: selection,
            environment: environment
        )
        var actions: [Action] = [.open, .reveal, .copy, .copyPath, .copyName]
        if item.bundleIdentifier?.isEmpty == false { actions.append(.copyIdentifier) }
        if let runningApplication {
            for action in CommandPaletteRunningAction.allCases where action.isAvailable(for: runningApplication) {
                actions.append(.running(action))
            }
        }
        self.actions = actions
        filtered.reserveCapacity(actions.count)
        rowIDs.reserveCapacity(actions.count)
        filter()
    }

    private mutating func filter() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        selected = 0
        filtered.removeAll(keepingCapacity: true)
        rowIDs.removeAll(keepingCapacity: true)
        for action in actions where text.isEmpty || action.title.localizedStandardContains(text) {
            filtered.append(action)
            rowIDs.append(action.rowID)
        }
    }

    mutating func move(by step: Int) {
        guard !filtered.isEmpty else { return }
        selected = (selected + step + filtered.count) % filtered.count
    }
}

extension CommandPaletteController {
    private var selectedApplication: LauncherApplicationResult? {
        if isUnifiedSearch, case let .window(token) = selectedItemID {
            guard let window = windows.first(where: { $0.id == token }),
                  let item = environment.windowApplicationForPID(token.pid), item.bundleURL.isFileURL,
                  !item.bundleURL.path.isEmpty else { return nil }
            if let expected = window.bundleIdentifier, expected != item.bundleIdentifier { return nil }
            return item
        }
        if isUnifiedSearch {
            guard !unifiedPendingSearches.contains(.applications) else { return nil }
        } else {
            guard selectedMode == .applications, launcherPublishedGeneration == launcherRequestGeneration else {
                return nil
            }
        }
        switch selectedItemID {
        case let .application(section, id):
            return applicationResult(section, id)
        case let .launcherEntry(id):
            return launcherSavedEntries.first { $0.id == id }?.paletteApplication
        default:
            return nil
        }
    }

    func toggleApplicationActions() {
        if applicationActions != nil {
            applicationActions = nil
        } else {
            guard isExpanded, let item = selectedApplication else { return }
            if isUnifiedSearch { highlightUnifiedRow(selectedItemID) }
            applicationActions = CommandPaletteApplicationActions(
                item: item, selection: selectedItemID, environment: environment
            )
        }
        selectionScrollRequest &+= 1
        publishShellData()
    }

    func updatePaletteQuery(_ query: String) {
        if applicationActions != nil {
            guard applicationActions?.query != query else { return }
            applicationActions?.query = query
            selectionScrollRequest &+= 1
        } else if searchText != query {
            searchText = query
        }
    }

    func performApplicationAction(id: String? = nil) {
        guard let panel = applicationActions, selectedItemID == panel.selection else { return }
        let index: Int
        if let id {
            guard let match = panel.rowIDs.firstIndex(of: id) else { return }
            index = match
        } else {
            index = panel.selected
        }
        guard panel.filtered.indices.contains(index), let item = selectedApplication,
              item.bundleIdentifier == panel.item.bundleIdentifier,
              item.bundleURL == panel.item.bundleURL || item.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
              == panel.item.bundleURL.standardizedFileURL.resolvingSymlinksInPath() else { return }
        let action = panel.filtered[index]
        if action == .open || action == .reveal {
            if case .window = panel.selection {
                dismissForLauncherSelection()
                if action == .open {
                    environment
                        .openApplication(item.bundleURL) { [report = environment.presentCommandFailure] failure in
                            if let failure { report(failure) }
                        }
                } else {
                    environment.revealInFinder(item.bundleURL)
                }
            } else {
                selectCurrent(trigger: action == .open ? .primary : .reveal)
            }
            return
        }
        dismissForLauncherSelection()
        switch action {
        case .copy: environment.copyFiles([item.bundleURL])
        case .copyPath: environment.copyText(item.bundleURL.path)
        case .copyName: environment.copyText(item.displayName)
        case .copyIdentifier:
            if let identifier = item.bundleIdentifier { environment.copyText(identifier) }
        case let .running(operation):
            guard let app = panel.runningApplication else { return }
            operation.perform(on: item, app: app, environment: environment)
        case .open,
             .reveal: break
        }
    }

    func applicationActionRows(
        _ panel: CommandPaletteApplicationActions, into data: inout ShellCommandPaletteData, limit: Float
    ) {
        data.mode = CommandPaletteMode.commands.rawValue
        data.query = panel.query
        data.placeholder = "Actions for \(panel.item.displayName)"
        data.actions = [.init(id: "back", title: "Back", symbol: "chevron.left", shortcut: "Esc")]
        guard !panel.filtered.isEmpty else {
            data.state = "empty"
            data.emptyText = "No matching actions for \(panel.item.displayName)"
            data.emptySymbol = "magnifyingglass"
            return
        }
        let ids = panel.rowIDs
        for index in sliceRows(ids: ids, selectedIndex: panel.selected, limit: limit, into: &data) {
            let action = panel.filtered[index]
            data.rows.append(.init(
                id: ids[index], kind: .command, title: action.title, subtitle: panel.item.displayName,
                icon: .init(app: nil, pid: nil, symbol: action.symbol), badges: [], marks: [],
                hint: nil, hintShortcut: nil, selected: index == panel.selected, enabled: true
            ))
        }
    }

    func addWindowApplicationActionsHint(for token: WindowToken, to row: inout ShellCommandPaletteData.Row) {
        guard isUnifiedSearch else { return }
        let shortcut = shortcuts.paletteLabel(for: .applicationActions)
        guard !shortcut.isEmpty else { return }
        if let hint = windowActionHint, hint.token == token {
            guard hint.available else { return }
        } else {
            let available = selectedApplication != nil
            windowActionHint = (token, available)
            guard available else { return }
        }
        if row.hint == nil {
            row.hint = "Actions"
            row.hintShortcut = shortcut
        } else {
            row.badges.append(.init(text: "Actions \(shortcut)", tone: .shortcut, symbol: nil))
        }
    }

    func addApplicationActionsHint(to row: inout ShellCommandPaletteData.Row) {
        let shortcut = shortcuts.paletteLabel(for: .applicationActions)
        guard !shortcut.isEmpty else { return }
        row.hint = "Actions"
        row.hintShortcut = shortcut
    }
}
