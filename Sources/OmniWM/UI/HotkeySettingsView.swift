// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct HotkeySettingsView: View {
    let settings: SettingsStore
    let controller: WMController
    @Environment(SettingsNavigationModel.self) private var navigation
    @State private var observer = KeyboardLayoutObserver()
    @State private var shifted = SecureInputShortcutRisk.currentLayoutShiftedCharacters()

    var body: some View {
        let hyper = settings.systemHyperTrigger != .none
        let modifiers = settings.hyperKeyModifiers.carbonMask
        let keys = settings.hotkeyBindings
        let index = HotkeyIndex(keys, presentation: controller.presentationShortcuts()) { row in
            !row.command.isPresentationLocal && SecureInputShortcutRisk.isPaused(
                row.binding, hyperTriggerConfigured: hyper, hyperModifiers: modifiers, shiftedCharacters: shifted
            )
        }
        HotkeyBrowser(
            context: SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo),
            index: index,
            failures: keys.contains { $0.modeKey != nil }
                ? KeyboardModeTable(bindings: keys.filter { !$0.command.isPresentationLocal }).failures : [:],
            hasLeader: Self.hasAssignedModeLeader(
                keys,
                scriptBindings: controller.configScript?.effectiveBindings ?? []
            )
        )
        .onAppear { observer.observe { shifted = SecureInputShortcutRisk.currentLayoutShiftedCharacters() } }
        .onDisappear { observer.observe(nil) }
    }
}

enum HotkeyPane: Equatable {
    case command(String), set, hyper, modes, secure, reset

    static func destination(_ route: SettingsRoute, index: HotkeyIndex) -> Self? {
        if let id = route.itemID, index.byID[id] != nil { return .command(id) }
        switch route.anchor {
        case "Keyboard Shortcuts",
             "Shortcut Set": return .set
        case "System Hyper Trigger",
             "Controls",
             "Hyper Key Modifiers",
             "Toggle Caps Lock on Tap": return .hyper
        case "Pause Timeout",
             "Keyboard Modes": return .modes
        case "Pause Palette Paste During Secure Input",
             "Automatically Show Secure Input Explanation": return .secure
        case "Reset to Defaults",
             "Reset Hotkeys": return .reset
        default: return nil
        }
    }

    var id: String? {
        if case let .command(id) = self { return id }
        return nil
    }
}

private struct HotkeyBrowser: View {
    let context: SettingsControlContext
    let index: HotkeyIndex
    let failures: [HotkeyCommand: KeyboardModeKeyFailure]
    let hasLeader: Bool

    @Environment(SettingsNavigationModel.self) private var navigation
    @State private var pane: HotkeyPane?
    @State private var filter = HotkeyFilter()
    @State private var showsKeyboard = false
    @State private var finding = false
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var recordRequest: String?
    @State private var inspectorTop = 0

    private var controller: WMController {
        context.controller
    }

    private var firstID: String? {
        index.groups.first?.indices.first.map { index.entries[$0].binding.id }
    }

    private var selected: HotkeyPane? {
        if let pane, pane.id.map({ index.byID[$0] != nil }) ?? true { return pane }
        return firstID.map(HotkeyPane.command)
    }

    var body: some View {
        GeometryReader { geometry in
            let narrow = geometry.size.width < 990
            let split = max(312, min(490, geometry.size.width * 0.416))
            HStack(alignment: .top, spacing: 16) {
                browser(narrow: narrow)
                    .padding(.top, 14)
                    .settingsPanel(tint: .blue)
                inspector.frame(width: split)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .onChange(of: navigation.visit, initial: true) { prior, visit in
            guard navigation.section == .hotkeys else { return }
            let target = HotkeyPane.destination(navigation.route, index: index)
            guard target != nil || prior != visit else { return }
            filter = HotkeyFilter()
            showsKeyboard = false
            open(target ?? firstID.map(HotkeyPane.command), scroll: true)
        }
        .onDisappear { stopFinding() }
    }

    private func browser(narrow: Bool) -> some View {
        let groups = showsKeyboard ? [] : index.matching(filter)
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                search(groups)
                if !showsKeyboard { jumpMenu(groups, narrow: narrow) }
            }
            .padding(.horizontal, 14)
            HStack(spacing: 10) {
                Picker("View", selection: Binding(get: { showsKeyboard }, set: { next in
                    stopFinding()
                    filter = HotkeyFilter()
                    showsKeyboard = next
                    if !next { scroll(to: selected?.id) }
                })) {
                    Text("List").tag(false)
                    Text("Keyboard").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: narrow ? 135 : 153)
                Spacer(minLength: 0)
                if !showsKeyboard {
                    filters(narrow: narrow)
                }
            }
            .padding(.horizontal, 14)
            Divider()
            if showsKeyboard {
                ScrollView {
                    HotkeyKeyboardMap(bindings: index.entries.map(\.binding), selected: selected?.id) {
                        open(.command($0))
                    }
                    .padding(.horizontal, 14).padding(.bottom, 14)
                }
            } else {
                commands(groups)
            }
        }
    }

    @ViewBuilder
    private func search(_ groups: [HotkeyIndex.Group]) -> some View {
        HStack(spacing: 7) {
            if finding {
                KeyRecorderView(
                    accessibilityLabel: "Find shortcut", allowsBareKeys: true,
                    isHyperActive: { controller.isHyperTriggerActive }, onCapture: find, onCancel: stopFinding
                )
                .frame(maxWidth: .infinity)
                .frame(height: 26)
            } else {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                if let chord = filter.chord {
                    Text(HotkeySettingsDisplayModel.displayString(for: chord)).fontWeight(.medium)
                    Spacer()
                } else {
                    TextField("Find command, keys or scope", text: $filter.text)
                        .textFieldStyle(.plain)
                        .onSubmit {
                            if let row = groups.first?.indices.first {
                                open(.command(index.entries[row].binding.id), scroll: true)
                            } else { scroll(to: "scripts") }
                        }
                        .onChange(of: filter.text) {
                            if !filter.text.isEmpty { showsKeyboard = false }
                        }
                }
            }
            if finding || !filter.text.isEmpty || filter.chord != nil {
                Button {
                    stopFinding()
                    filter.chord = nil
                    filter.text = ""
                } label: { Image(systemName: "xmark.circle.fill") }.help("Clear search")
            }
            if !finding {
                Button {
                    recordRequest = nil
                    finding = true
                    controller.setHotkeyRecordingActive(true)
                } label: { Image(systemName: "keyboard") }
                    .help("Press a shortcut to find its command")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 11)
        .frame(height: 34)
        .background(.primary.opacity(0.06), in: .capsule)
        .overlay { Capsule().strokeBorder(.primary.opacity(0.12)) }
    }

    private func filters(narrow: Bool) -> some View {
        HStack(spacing: 7) {
            Picker("Show", selection: $filter.assignment) {
                ForEach(HotkeyFilter.Assignment.allCases, id: \.self) { kind in Text(kind.rawValue).tag(kind) }
            }.labelsHidden().controlSize(narrow ? .small : .regular).fixedSize()
            Toggle(isOn: $filter.paused) {
                Label(narrow ? "Passwords" : "Pauses for passwords", systemImage: "lock").fixedSize()
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Show only shortcuts that pause during Secure Input")
        }
    }

    private func jumpMenu(_ groups: [HotkeyIndex.Group], narrow: Bool) -> some View {
        Menu {
            ForEach(groups) { group in
                Button(group.id.localizedDisplayName) {
                    if let row = group.indices.first { open(.command(index.entries[row].binding.id), scroll: true) }
                }
            }
            if let script = controller.configScript,
               !script.acceptedBindings.isEmpty || !script.acceptedCommands.isEmpty
            {
                Button("From scripts") { scroll(to: "scripts") }
            }
        } label: {
            if narrow { Image(systemName: "list.bullet") } else { Text("Jump to group") }
        }
        .fixedSize()
        .help("Jump to group")
    }

    private func commands(_ groups: [HotkeyIndex.Group]) -> some View {
        let selectedID = selected?.id
        let bindings = scriptBindings
        let commands = filter.chord == nil && !filter.paused && filter.assignment != .assigned
            ? HotkeySettingsDisplayModel.search(
                filter.text,
                scriptCommands: controller.configScript?.acceptedCommands ?? []
            ) : []
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                if let diagnostic = controller.configScriptDiagnostic {
                    Text(verbatim: diagnostic).textSelection(.enabled).padding(12)
                }
                ForEach(groups) { group in
                    Section {
                        ForEach(group.indices, id: \.self) { row in
                            let item = index.entries[row]
                            command(item, selected: selectedID == item.binding.id)
                        }
                    } header: {
                        HStack {
                            Text(group.id.localizedDisplayName).font(.headline)
                                .foregroundStyle(SettingsTint.blue.color)
                            Text(group.indices.count.formatted()).foregroundStyle(.secondary)
                            Spacer()
                            Text("Shortcut").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.leading, 20).padding(.trailing, 48)
                        .frame(height: 33)
                        .background(.regularMaterial)
                    }
                }
                scriptRows(bindings, commands)
                if groups.isEmpty, bindings.isEmpty, commands.isEmpty {
                    ContentUnavailableView(
                        "No shortcuts found",
                        systemImage: "keyboard",
                        description: Text("Try another command or clear the filters.")
                    )
                }
            }
            .scrollTargetLayout()
            .padding(.bottom, 16)
        }
        .scrollPosition($position)
    }

    private var scriptBindings: [ConfigScriptBinding] {
        guard !filter.paused, filter.assignment != .free else { return [] }
        let rows = controller.configScript?.acceptedBindings ?? []
        if let chord = filter.chord { return rows.filter { chord.conflicts(with: .chord($0.chord)) } }
        return HotkeySettingsDisplayModel.search(filter.text, scriptBindings: rows)
    }

    @ViewBuilder
    private func scriptRows(_ bindings: [ConfigScriptBinding], _ commands: [ConfigScriptNamedCommand]) -> some View {
        if !bindings.isEmpty || !commands.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if !bindings.isEmpty {
                    ScriptShortcutSection(
                        bindings: bindings,
                        masked: controller.configScript?.maskedBindingChords ?? []
                    )
                }
                if !commands.isEmpty {
                    Text("Script commands").font(.headline)
                    ForEach(commands, id: \.name) { command in
                        LabeledContent(command.name, value: command.sourceLocation).textSelection(.enabled)
                    }
                }
            }.padding(18).id("scripts")
        }
    }

    private func command(_ item: HotkeyIndex.Entry, selected isSelected: Bool) -> some View {
        let binding = item.binding
        let trouble = controller.hotkeyRegistrationFailures[binding.command] != nil || failures[binding.command] != nil
        return Button {
            open(.command(binding.id), record: binding.binding.isUnassigned)
        } label: {
            HStack(spacing: 7) {
                Text(binding.command.displayName).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if trouble { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                if item.paused { Image(systemName: "lock").foregroundStyle(.orange).help("Pauses during Secure Input") }
                if binding.binding.isUnassigned {
                    Text("Record").font(.callout).foregroundStyle(.secondary)
                        .padding(.horizontal, 9).frame(height: 24).background(.primary.opacity(0.08), in: .capsule)
                } else if !item.label.isEmpty { Text(item.label).fontWeight(.medium) }
                else { SettingsKeyRow(trigger: binding.binding, size: 25) }
            }.frame(minHeight: 28).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(SettingsPinnable(block: .shortcut(binding.id), display: nil))
        .padding(.vertical, 7).padding(.horizontal, 10)
        .background(.tint.opacity(isSelected ? 0.18 : 0), in: .rect(cornerRadius: 11))
        .overlay { if isSelected { RoundedRectangle(cornerRadius: 11).strokeBorder(.tint.opacity(0.8)) } }
        .padding(.horizontal, 10)
        .settingsField(.hotkeys, row: binding.id)
    }
}

extension HotkeyBrowser {
    private var inspector: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 14) {
                    if let id = selected?.id, let row = index.byID[id] {
                        let item = index.entries[row]
                        HotkeyCommandCard(
                            context: context,
                            item: item,
                            modeFailure: failures[item.binding.command],
                            hasLeader: hasLeader,
                            recordRequest: $recordRequest,
                            finding: $finding
                        )
                        .id(id)
                    }
                    HotkeyOptions(context: context, pane: selected, open: { open($0, scroll: true) })
                }
                .id("inspector")
                .padding(.bottom, 12)
            }
            .onChange(of: inspectorTop) { reader.scrollTo("inspector", anchor: .top) }
        }
    }

    private func open(_ next: HotkeyPane?, scroll: Bool = false, record: Bool = false) {
        stopFinding()
        pane = next
        recordRequest = record ? next?.id : nil
        inspectorTop += 1
        if scroll { self.scroll(to: next?.id) }
    }

    private func scroll(to id: String?) {
        guard let id else { return }
        if let row = index.byID[id] { position.scrollTo(id: row, anchor: .center) }
        else { position.scrollTo(edge: .bottom) }
    }

    private func stopFinding() {
        guard finding else { return }
        finding = false
        controller.setHotkeyRecordingActive(false)
    }

    private func find(_ chord: HotkeyTrigger) {
        stopFinding()
        showsKeyboard = false
        filter = HotkeyFilter(chord: chord)
        if let row = index.matching(filter).first?.indices.first {
            open(.command(index.entries[row].binding.id), scroll: true)
        }
    }
}

extension HotkeySettingsView {
    private static let defaultPauseTimeoutChoices: [Double] = [60, 300, 900, 1800, 3600]

    static func pauseTimeoutSelection(_ seconds: Double?) -> Double? {
        SettingsExport.KeyboardModes(pauseTimeoutSeconds: seconds).pauseTimeout == nil ? nil : seconds
    }

    static func pauseTimeoutChoices(including seconds: Double?) -> [Double] {
        guard let current = pauseTimeoutSelection(seconds), !defaultPauseTimeoutChoices.contains(current) else {
            return defaultPauseTimeoutChoices
        }
        return (defaultPauseTimeoutChoices + [current]).sorted()
    }

    static func hasAssignedModeLeader(_ configured: [HotkeyBinding], scriptBindings: [HotkeyBinding]) -> Bool {
        func isAssigned(_ binding: HotkeyBinding) -> Bool {
            (binding.command == .keyboardMode(.beginPrefix) || binding.command == .keyboardMode(.toggleWindowMode))
                && !binding.binding.isUnassigned
        }
        return configured.contains(where: isAssigned) || scriptBindings.contains(where: isAssigned)
    }
}
