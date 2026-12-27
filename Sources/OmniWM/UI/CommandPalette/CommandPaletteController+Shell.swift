// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Observation

extension CommandPaletteController {
    func preparePresentation(_ wmController: WMController) -> NSPanel? {
        if presentation.panel == nil {
            presentation.create(controller: self)
        }
        guard presentation.prepareShell(from: wmController.workspaceBarManager, controller: self, checksFiles: false)
        else {
            dismiss(reason: .failure)
            return nil
        }
        return presentation.panel
    }

    var emptyStateSymbol: String {
        switch selectedMode {
        case .windows: "interface.window.on.rectangle"
        case .menu: isMenuModeAvailable ? "text.magnifyingglass" : "menubar.rectangle"
        case .clipboard: "clipboard"
        case .commands: "command"
        case .themes: "paintpalette"
        case .applications: "app.fill"
        case .files: "folder"
        }
    }

    var emptyStateText: String {
        switch selectedMode {
        case .windows:
            return searchText.isEmpty
                ? "No windows available"
                : "No windows found. Check the mark name or try a title, app, or workspace."
        case .menu:
            if !isMenuModeAvailable {
                return menuStatusText
            }
            return searchText.isEmpty
                ? "No menu items available" : "No menu items found"
        case .clipboard:
            return searchText.isEmpty
                ? "No clipboard items available" : "No clipboard items found"
        case .commands:
            return searchText.isEmpty
                ? "No commands available" : "No commands found"
        case .themes:
            return "No themes found"
        case .applications:
            return "No applications found"
        case .files:
            return "No files found"
        }
    }

    func prewarmShell(from source: WorkspaceBarManager?) {
        guard !isVisible else {
            deferredShellSource = source
            source?.refreshCommandPaletteAppearance(ifThemeChanged: true)
            return
        }
        deferredShellSource = nil
        if presentation.panel == nil {
            presentation.create(controller: self)
        }
        _ = presentation.prepareShell(from: source, controller: self, checksFiles: true)
    }

    func syncShellContent() {
        presentation.showContent()
        publishShellData()
    }

    static func shellRowID(_ token: WindowToken) -> String {
        "window-\(token.pid)-\(token.windowId)"
    }

    func shellData(size: CGSize) -> ShellCommandPaletteData {
        var data = ShellCommandPaletteData()
        data.open = isVisible
        data.expanded = isExpanded
        data.width = Double(size.width)
        data.height = Double(size.height)
        if let applicationActions {
            applicationActionRows(applicationActions, into: &data, limit: Float(size.height))
            return data
        }
        data.mode = selectedMode.rawValue
        if let config = wmController?.workspaceBarManager.commandPaletteConfig,
           config.desktopThemeName == config.themeName
        {
            data.desktopTheme = config.desktopThemeName
        }
        data.query = searchText
        data.feedback = actionFeedbackText
        data.unified = isUnifiedSearch
        data.browseModes = isExpanded && !data.unified
        if data.unified {
            data.placeholder = Self.shellSearchPlaceholder
            if data.open { unifiedRows(into: &data, limit: Float(size.height)) }
            return data
        }
        let header = shellHeader()
        data.modes = header.modes
        data.placeholder = header.placeholder
        guard data.open else { return data }
        data.actions = header.actions
        fillShellRows(into: &data, size: size)
        if data.rows.isEmpty, data.state == "results" {
            data.state = "empty"
            data.emptyText = emptyStateText
            data.emptySymbol = emptyStateSymbol
        }
        return data
    }

    private func fillShellRows(into data: inout ShellCommandPaletteData, size: CGSize) {
        switch selectedMode {
        case .windows:
            windowRows(into: &data, limit: Float(size.height))
        case .commands:
            commandRows(into: &data, limit: Float(size.height))
        case .themes:
            themeRows(into: &data, limit: Float(size.height))
        case .menu:
            if isMenuLoading {
                data.state = "loading"
                data.emptyText = "Loading menu items..."
                return
            }
            menuRows(into: &data, limit: Float(size.height))
        case .clipboard:
            data.error = clipboardErrorText
            guard isClipboardHistoryEnabled else {
                data.state = "disabled"
                data.emptyText = "Clipboard history is off"
                data.emptySymbol = "clipboard"
                data.emptyAction = Self.shellEnableAction
                return
            }
            clipboardRows(into: &data, limit: Float(size.height))
            if !data.rows.isEmpty { data.preview = shellClipboardPreview() }
        case .applications,
             .files:
            launcherRows(into: &data, size: size)
        }
    }

    private static let shellEnableAction = ShellCommandPaletteData.Action(
        id: "enable", title: "Enable", symbol: "power", shortcut: ""
    )

    private func shellHeader() -> CommandPaletteShellHeader {
        let menuAvailable = isMenuModeAvailable
        let enabled = enabledModes
        if let cached = shellHeaderCache, cached.mode == selectedMode,
           cached.menuAvailable == menuAvailable, cached.enabledModes == enabled
        {
            return cached
        }
        let header = CommandPaletteShellHeader(
            mode: selectedMode,
            menuAvailable: menuAvailable,
            enabledModes: enabled,
            modes: enabled.map { mode in
                let hint = CommandPalettePresentation.modeHint(for: mode, shortcuts: shortcuts)
                return ShellCommandPaletteData.Mode(
                    id: mode.rawValue,
                    title: hint.title,
                    symbol: mode.symbolName,
                    shortcut: hint.shortcut,
                    selected: mode == selectedMode,
                    enabled: mode != .menu || menuAvailable
                )
            },
            placeholder: CommandPalettePresentation.searchPlaceholder(for: selectedMode),
            actions: selectedMode == .windows ? windowActions : []
        )
        shellHeaderCache = header
        return header
    }

    func windowRows(into data: inout ShellCommandPaletteData, limit: Float) {
        let items = selectableWindowItems
        let selectedToken: WindowToken? = if case let .window(token)? = selectedItemID { token } else { nil }
        var ids: [String] = []
        ids.reserveCapacity(items.count)
        var selectedIndex: Int?
        for (index, item) in items.enumerated() {
            ids.append(shellRowKey(.window(item.id)))
            if item.id == selectedToken { selectedIndex = index }
        }
        let range = sliceRows(ids: ids, selectedIndex: selectedIndex, limit: limit, into: &data)
        let summonAvailable = isSummonRightAvailable
        for index in range {
            let item = items[index]
            var row = cachedShellRow(item)
            if index == selectedIndex {
                row.selected = true
                if summonAvailable, allowsWindowAlternateAction(item) {
                    let hint = CommandPalettePresentation.selectedWindowHint(
                        isSummonRightAvailable: true, shortcuts: shortcuts
                    )
                    row.hint = hint?.title
                    row.hintShortcut = hint?.shortcut
                }
                addWindowApplicationActionsHint(for: item.id, to: &row)
            }
            data.rows.append(row)
        }
    }

    private func commandRows(into data: inout ShellCommandPaletteData, limit: Float) {
        let items = filteredCommandItems
        let grouped = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let selectedID: String? = if case let .command(id)? = selectedItemID { id } else { nil }
        var ids: [String] = []
        ids.reserveCapacity(items.count + (grouped ? Self.shellHeadings.count : 0))
        var selectedIndex: Int?
        for index in items.indices {
            if grouped, Self.startsCategory(items, at: index) {
                ids.append(Self.shellHeading(items[index].spec.category).id)
            }
            if items[index].isLayoutCompatible, items[index].id == selectedID { selectedIndex = ids.count }
            ids.append(items[index].id)
        }
        let range = sliceRows(ids: ids, selectedIndex: selectedIndex, limit: limit, into: &data)
        var position = 0
        for index in items.indices {
            guard position < range.upperBound else { break }
            if grouped, Self.startsCategory(items, at: index) {
                if range.contains(position) { data.rows.append(Self.shellHeading(items[index].spec.category)) }
                position += 1
            }
            if range.contains(position) {
                var row = cachedShellRow(items[index])
                if grouped { row.subtitle = "" }
                row.selected = position == selectedIndex
                data.rows.append(row)
            }
            position += 1
        }
    }

    func sliceRows(
        ids: [String],
        selectedIndex: Int?,
        limit: Float,
        into data: inout ShellCommandPaletteData
    ) -> Range<Int> {
        let follows = presentation.shell?.revealPending(for: selectionScrollRequest) == true
        let slice = presentation.shell?.slice(ids: ids, selected: follows ? selectedIndex : nil, limit: limit)
            ?? CommandPaletteRowWindow.Slice(range: ids.indices, before: 0, after: 0)
        data.selected = selectedIndex.map { ids[$0] } ?? ""
        data.first = slice.range.lowerBound
        data.total = ids.count
        data.before = Double(slice.before)
        data.after = Double(slice.after)
        data.rows.reserveCapacity(slice.range.count)
        return slice.range
    }

    func cachedShellRow(_ item: CommandPaletteWindowItem) -> ShellCommandPaletteData.Row {
        if let row = shellRowCache[item.id] { return row }
        let row = Self.shellRow(item)
        shellRowCache[item.id] = row
        return row
    }

    func cachedShellRow(_ item: CommandPaletteCommandItem) -> ShellCommandPaletteData.Row {
        if let row = shellCommandRowCache[item.id] { return row }
        let row = Self.shellRow(item)
        shellCommandRowCache[item.id] = row
        return row
    }

    private static func startsCategory(_ items: [CommandPaletteCommandItem], at index: Int) -> Bool {
        index == items.startIndex || items[index].spec.category != items[index - 1].spec.category
    }

    private static let shellHeadings = Dictionary(
        uniqueKeysWithValues: HotkeyCategory.allCases.map { ($0, makeShellHeading($0)) }
    )

    private static func shellHeading(_ category: HotkeyCategory) -> ShellCommandPaletteData.Row {
        shellHeadings[category] ?? makeShellHeading(category)
    }

    private static func makeShellHeading(_ category: HotkeyCategory) -> ShellCommandPaletteData.Row {
        ShellCommandPaletteData.Row(
            id: "heading-" + category.rawValue,
            kind: .heading,
            title: category.localizedDisplayName,
            subtitle: "",
            icon: .init(app: nil, pid: nil, symbol: nil),
            badges: [],
            marks: [],
            hint: nil,
            hintShortcut: nil,
            selected: false,
            enabled: false
        )
    }

    private static func shellRow(_ item: CommandPaletteCommandItem) -> ShellCommandPaletteData.Row {
        ShellCommandPaletteData.Row(
            id: item.id,
            kind: .command,
            title: item.spec.title,
            subtitle: item.spec.category.localizedDisplayName,
            icon: .init(app: nil, pid: nil, symbol: CommandPaletteMode.commands.symbolName),
            badges: [
                .init(
                    text: item.spec.layoutCompatibility.localizedDisplayName,
                    tone: item.isLayoutCompatible ? .neutral : .warning,
                    symbol: nil
                ),
                .init(text: item.shortcut, tone: item.hasShortcut ? .shortcut : .shortcutMuted, symbol: nil)
            ],
            marks: [],
            hint: nil,
            hintShortcut: nil,
            selected: false,
            enabled: item.isLayoutCompatible
        )
    }

    private var windowActions: [ShellCommandPaletteData.Action] {
        [
            ShellCommandPaletteData.Action(
                id: "mark set",
                title: "Mark selected window…",
                symbol: "tag",
                shortcut: shortcuts.paletteLabel(for: .setMark)
            ),
            ShellCommandPaletteData.Action(
                id: "mark remove",
                title: "Remove mark…",
                symbol: "tag.slash",
                shortcut: shortcuts.paletteLabel(for: .removeMark)
            )
        ]
    }

    private static func shellRow(_ item: CommandPaletteWindowItem) -> ShellCommandPaletteData.Row {
        var badges: [ShellCommandPaletteData.Badge] = []
        if item.isAppHidden {
            badges.append(.init(text: "App hidden", tone: .danger, symbol: "eye.slash.fill"))
        }
        badges.append(.init(text: item.workspaceName, tone: .neutral, symbol: nil))
        return ShellCommandPaletteData.Row(
            id: shellRowID(item.id),
            kind: .window,
            title: item.title.isEmpty ? item.appName : item.title,
            subtitle: item.appName,
            icon: .init(
                app: item.bundleIdentifier,
                pid: item.hostedSymbol == nil ? item.id.pid : nil,
                symbol: item.hostedSymbol
            ),
            badges: badges,
            marks: item.markNames.map { .init(text: "Mark: \($0)", tone: .accent, symbol: nil) },
            hint: nil,
            hintShortcut: nil,
            selected: false,
            enabled: true
        )
    }

    func publishShellData() {
        shellObservationGeneration &+= 1
        let generation = shellObservationGeneration
        guard let shell = presentation.shell, isVisible else { return }
        let data = withObservationTracking {
            sessionModesEnabled ? shellData(size: presentation.shellLayoutSize(expanded: isExpanded)) : nil
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, shellObservationGeneration == generation else { return }
                publishShellData()
            }
        }
        guard let data else {
            dismiss(reason: .cancel)
            return
        }
        shell.publish(data, reveal: selectionScrollRequest)
    }

    func performShellCommand(_ command: String) {
        guard isVisible, sessionModesEnabled else { return }
        let words = command.split(separator: " ", maxSplits: 1).map(String.init)
        guard let verb = words.first else { return }
        let argument = words.count > 1 ? words[1] : ""
        if applicationActions != nil {
            switch verb {
            case "back": toggleApplicationActions()
            case "clear": updatePaletteQuery("")
            case "activate": performApplicationAction(id: argument)
            default: break
            }
            return
        }
        switch verb {
        case "activate":
            activateShellRow(argument)
        case "paste":
            activateShellRow(argument, trigger: .alternate)
        case "highlight":
            highlightShellRow(argument)
        case "enable":
            guard selectedMode == .clipboard, !isUnifiedSearch else { return }
            enableClipboardHistory()
        case "mode":
            guard let mode = CommandPaletteMode(rawValue: argument), isModeAvailable(mode) else { return }
            selectMode(mode)
        case "mark":
            guard selectedMode == .windows else { return }
            if argument == "set" { setMarkOnSelectedWindow() } else if argument == "remove" {
                removeMarkFromSelectedWindow()
            }
        case "clear":
            searchText = ""
        default:
            performLauncherShellCommand(verb, argument)
        }
    }

    private func highlightShellRow(_ id: String) {
        guard let selection = shellSelection(for: id) else { return }
        switch selection {
        case .clipboard:
            if isUnifiedSearch { highlightUnifiedRow(selection) } else { selectedItemID = selection }
        case .launcherEntry,
             .executable:
            guard !isUnifiedSearch, let item = Self.launcherSelection(selection) else { return }
            selectLauncherItem(item, activate: false)
        default:
            return
        }
    }

    private func activateShellRow(_ id: String, trigger: CommandPaletteSelectionTrigger = .primary) {
        guard let selection = shellSelection(for: id) else { return }
        if isUnifiedSearch {
            activateUnifiedRow(selection, trigger: trigger)
        } else if isLauncherMode {
            guard let item = Self.launcherSelection(selection) else { return }
            selectLauncherItem(item, activate: true)
        } else {
            selectedItemID = selection
            selectCurrent(trigger: trigger)
        }
    }

    func shellSelection(for id: String) -> CommandPaletteSelectionID? {
        shellSelectionIndex[id]
    }
}

extension CommandPaletteMode {
    var symbolName: String {
        switch self {
        case .windows: "interface.window.on.rectangle"
        case .menu: "menubar.rectangle"
        case .clipboard: "clipboard"
        case .commands: "command"
        case .themes: "paintpalette"
        case .applications: "square.grid.3x3"
        case .files: "folder"
        }
    }
}

struct CommandPaletteShellHeader {
    let mode: CommandPaletteMode
    let menuAvailable: Bool
    let enabledModes: [CommandPaletteMode]
    let modes: [ShellCommandPaletteData.Mode]
    let placeholder: String
    let actions: [ShellCommandPaletteData.Action]
}
