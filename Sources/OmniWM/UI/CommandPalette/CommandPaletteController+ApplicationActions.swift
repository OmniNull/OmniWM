// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

struct CommandPaletteApplicationActions {
    enum Action: Equatable {
        case open, reveal, copy, copyPath, copyName, copyIdentifier(String)
        case running(CommandPaletteRunningAction)
        case uninstall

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
            case .uninstall: "Uninstall App…"
            }
        }

        var symbol: String {
            switch self {
            case .open: "arrow.up.forward.app"
            case .reveal: "folder"
            case .copy,
                 .copyPath,
                 .copyName,
                 .copyIdentifier: "doc.on.doc"
            case .running(.hide): "eye.slash"
            case .running(.quit): "power"
            case .running(.restart): "arrow.clockwise"
            case .uninstall: "trash"
            }
        }
    }

    let item: LauncherApplicationResult
    private let actions: [Action]
    private(set) var filtered: [Action]
    private(set) var selected = 0
    var query = "" {
        didSet {
            let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
            filtered = text.isEmpty ? actions : actions.filter { $0.title.localizedStandardContains(text) }
            selected = 0
        }
    }

    @MainActor
    init(item: LauncherApplicationResult, environment: CommandPaletteEnvironment) {
        self.item = item
        var actions: [Action] = [.open, .reveal, .copy, .copyPath, .copyName]
        if let identifier = item.bundleIdentifier, !identifier.isEmpty {
            actions.append(.copyIdentifier(identifier))
        }
        let running = CommandPaletteRunningAction.available(for: item, runtime: .live(environment))
        actions.append(contentsOf: running.map(Action.running))
        if environment.canUninstallApplication(item) { actions.append(.uninstall) }
        self.actions = actions
        filtered = actions
    }

    mutating func move(by step: Int) {
        guard !filtered.isEmpty else { return }
        selected = (selected + step + filtered.count) % filtered.count
    }

    func rowID(_ action: Action) -> String {
        "app-action-" + action.title.replacingOccurrences(of: " ", with: "-")
    }
}

extension CommandPaletteController {
    private var selectedApplication: LauncherApplicationResult? {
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
            applicationActions = CommandPaletteApplicationActions(item: item, environment: environment)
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
        guard let panel = applicationActions, let item = selectedApplication,
              item.bundleURL == panel.item.bundleURL else { return }
        let action: CommandPaletteApplicationActions.Action
        if let id {
            guard let match = panel.filtered.first(where: { panel.rowID($0) == id }) else { return }
            action = match
        } else {
            guard panel.filtered.indices.contains(panel.selected) else { return }
            action = panel.filtered[panel.selected]
        }
        if action == .open || action == .reveal {
            selectCurrent(trigger: action == .open ? .primary : .reveal)
            return
        }
        dismissForLauncherSelection()
        switch action {
        case .copy: environment.copyFiles([item.bundleURL])
        case .copyPath: environment.copyText(item.bundleURL.path)
        case .copyName: environment.copyText(item.displayName)
        case let .copyIdentifier(identifier): environment.copyText(identifier)
        case .uninstall:
            do {
                try environment.uninstallApplication(panel.item)
            } catch {
                environment.presentCommandFailure(error.localizedDescription)
            }
        case let .running(operation):
            Task { @MainActor [environment] in
                await operation.perform(on: item, environment: environment, runtime: .live(environment))
            }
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
        let ids = panel.filtered.map(panel.rowID)
        for index in sliceRows(ids: ids, selectedIndex: panel.selected, limit: limit, into: &data) {
            let action = panel.filtered[index]
            data.rows.append(.init(
                id: ids[index], kind: .command, title: action.title, subtitle: panel.item.displayName,
                icon: .init(app: nil, pid: nil, symbol: action.symbol), badges: [], marks: [],
                hint: nil, hintShortcut: nil, selected: index == panel.selected, enabled: true
            ))
        }
    }

    func addApplicationActionsHint(to row: inout ShellCommandPaletteData.Row) {
        let shortcut = shortcuts.paletteLabel(for: .applicationActions)
        guard !shortcut.isEmpty else { return }
        row.hint = "Actions"
        row.hintShortcut = shortcut
    }
}
