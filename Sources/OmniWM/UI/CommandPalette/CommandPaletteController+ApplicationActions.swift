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
    let selection: CommandPaletteSelectionID?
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
    init(
        item: LauncherApplicationResult, selection: CommandPaletteSelectionID? = nil,
        environment: CommandPaletteEnvironment
    ) {
        self.item = item
        self.selection = selection
        var actions: [Action] = [.open, .reveal, .copy, .copyPath, .copyName]
        if let identifier = item.bundleIdentifier, !identifier.isEmpty {
            actions.append(.copyIdentifier(identifier))
        }
        let running = CommandPaletteRunningAction.available(
            for: item, runtime: Self.runtime(environment, selection: selection)
        )
        actions.append(contentsOf: running.map(Action.running))
        if environment.canUninstallApplication(item) { actions.append(.uninstall) }
        self.actions = actions
        filtered = actions
    }

    @MainActor
    static func runtime(
        _ environment: CommandPaletteEnvironment, selection: CommandPaletteSelectionID?
    ) -> CommandPaletteRunningAction.Runtime {
        var environment = environment
        if case let .window(token) = selection {
            environment.runningApplicationForResult = { _ in token.pid }
        }
        return .live(environment)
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
        guard let panel = applicationActions, selectedItemID == panel.selection, let item = selectedApplication,
              item.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
              == panel.item.bundleURL.standardizedFileURL.resolvingSymlinksInPath(),
              item.bundleIdentifier == panel.item.bundleIdentifier else { return }
        let action: CommandPaletteApplicationActions.Action
        if let id {
            guard let match = panel.filtered.first(where: { panel.rowID($0) == id }) else { return }
            action = match
        } else {
            guard panel.filtered.indices.contains(panel.selected) else { return }
            action = panel.filtered[panel.selected]
        }
        if action == .open || action == .reveal {
            if case .window = panel.selection {
                dismissForLauncherSelection()
                if action == .open {
                    environment.openApplication(item.bundleURL) { [environment] failure in
                        if let failure { environment.presentCommandFailure(failure) }
                    }
                } else {
                    environment.revealInFinder(item.bundleURL)
                }
            } else {
                selectCurrent(trigger: action == .open ? .primary : .reveal)
            }
            return
        }
        if action == .uninstall {
            uninstallApplication(panel.item)
            return
        }
        dismissForLauncherSelection()
        switch action {
        case .copy: environment.copyFiles([item.bundleURL])
        case .copyPath: environment.copyText(item.bundleURL.path)
        case .copyName: environment.copyText(item.displayName)
        case let .copyIdentifier(identifier): environment.copyText(identifier)
        case let .running(operation):
            Task { @MainActor [environment] in
                await operation.perform(
                    on: item, environment: environment,
                    runtime: CommandPaletteApplicationActions.runtime(environment, selection: panel.selection)
                )
            }
        case .open,
             .reveal,
             .uninstall: break
        }
    }

    private func uninstallApplication(_ item: LauncherApplicationResult) {
        let restoreTarget = focusSession.restoreFocusTarget
        let restoreApp = restoreTarget.flatMap { environment.runningApplication($0.app.processIdentifier) }
        let origin = environment.frontmostApplication()
        dismissForLauncherSelection()
        let generation = launcherRequestGeneration
        Task { @MainActor [weak self, environment, focusSession] in
            do {
                try await environment.uninstallApplication(item) { app, related, policy in
                    guard let self, self.launcherRequestGeneration == generation,
                          let origin, !origin.isTerminated, environment.frontmostApplication() == origin
                    else { return nil }
                    if let selection = environment.confirmUninstall(app, related, policy) { return selection }
                    guard self.launcherRequestGeneration == generation,
                          let restoreTarget, let restoreApp, !restoreApp.isTerminated,
                          environment.runningApplication(restoreTarget.app.processIdentifier) == restoreApp,
                          environment.frontmostApplication()?.processIdentifier == environment.ownProcessIdentifier()
                    else { return nil }
                    _ = environment.restoreCommandFocus?(restoreTarget) ?? focusSession.focus(target: restoreTarget)
                    return nil
                }
            } catch {
                environment.presentCommandFailure(error.localizedDescription)
            }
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

    func addWindowApplicationActionsHint(to row: inout ShellCommandPaletteData.Row) {
        guard isUnifiedSearch, selectedApplication != nil else { return }
        let shortcut = shortcuts.paletteLabel(for: .applicationActions)
        guard !shortcut.isEmpty else { return }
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
