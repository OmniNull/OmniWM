// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension SettingsControlContext {
    func useShortcutSet(_ set: HotkeySet) {
        let state = hotkeyConfiguration(
            field: .init(.hotkeys, .generalHotkeySet, .generalHotkeySetModifiers, .generalHotkeySetLetters)
        )
        withUndoName("Shortcut Set").change(state) {
            settings.edit {
                settings.hotkeyBindings = HotkeySetChange(
                    settings.hotkeyBindings, from: settings.hotkeySet, to: set
                ).changed
                settings.hotkeySet = set
            }
            controller.updateHotkeyBindings(settings.hotkeyBindings, force: true)
        }
    }
}

struct HotkeySetCard: View {
    private enum Part {
        case changes, goes, stays, blocked

        func title(_ count: Int) -> String {
            let isOne = count == 1
            return switch self {
            case .changes: isOne ? "1 shortcut changes" : "\(count) shortcuts change"
            case .goes: isOne ? "1 command has no shortcut then" : "\(count) commands have no shortcut then"
            case .stays: isOne ? "1 shortcut of your own stays" : "\(count) shortcuts of your own stay"
            case .blocked: isOne ? "1 keeps its key, you use the new one" : "\(count) keep their keys, you use the new ones"
            }
        }
    }

    let context: SettingsControlContext
    @State var chosen: HotkeySet?

    private var settings: SettingsStore {
        context.settings
    }

    var body: some View {
        KeyboardLegendsReader { legends in card((chosen ?? settings.hotkeySet)?.printed(on: legends)) }
            .onChange(of: settings.hotkeySet) { chosen = nil }
    }

    private func card(_ set: HotkeySet?) -> some View {
        SettingsCard(title: "Shortcut set", icon: "keyboard", tint: .blue) {
            SettingsControlView(key: .shortcuts, context: context)
                .modifier(SettingsPinnable(block: .control(.shortcuts), display: nil))
            Divider()
            HotkeySetPicker(set: Binding(get: { chosen ?? settings.hotkeySet }, set: { chosen = $0 }))
            if let set { preview(of: set) }
            else { SettingsCaption("You still use your earlier shortcuts. Choose a set to see what changes.") }
        }
    }

    @ViewBuilder private func preview(of set: HotkeySet) -> some View {
        let change = HotkeySetChange(settings.hotkeyBindings, from: settings.hotkeySet, to: set)
        if set.hold == .option, settings.windowSwitcher.enabled, settings.windowSwitcher.optionTab != .disabled {
            SettingsCaption(
                "The window switcher uses Option + Tab, so \(HotkeyCommand.workspace(.backAndForth).displayName) needs another shortcut."
            )
        }
        if set == settings.hotkeySet {
            SettingsCaption("This is your set. Change a shortcut in the list, or choose another set here.")
        } else {
            list(.changes, change.rows.filter { $0.changes && !$0.next.isUnassigned }) { row in
                HStack(spacing: 7) {
                    if !row.command.binding.isUnassigned {
                        SettingsKeyRow(trigger: row.command.binding, size: 21)
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                    }
                    SettingsKeyRow(trigger: row.next, size: 21)
                }
            }
            list(.goes, change.rows.filter { $0.changes && $0.next.isUnassigned }) { row in
                SettingsKeyRow(trigger: row.command.binding, size: 21)
            }
            list(.stays, change.rows.filter { $0.isOwn && !$0.next.isUnassigned }) { row in
                SettingsKeyRow(trigger: row.next, size: 21)
            }
            list(.blocked, change.rows.filter { $0.isBlocked && !$0.next.isUnassigned }) { row in
                SettingsKeyRow(trigger: row.next, size: 21)
            }
            Button("Use This Set") { context.useShortcutSet(set) }
                .buttonStyle(.borderedProminent)
                .settingsField(.hotkeys)
        }
    }

    @ViewBuilder private func list(
        _ part: Part, _ rows: [HotkeySetChange.Row], keys: @escaping (HotkeySetChange.Row) -> some View
    ) -> some View {
        if !rows.isEmpty {
            DisclosureGroup(part.title(rows.count)) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.command.command.displayName)
                            keys(row)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
            }
        }
    }
}
