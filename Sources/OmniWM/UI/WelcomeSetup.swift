// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import Foundation
import Observation

enum WelcomeProfile: CaseIterable, Identifiable {
    case macOS, tiling, scrolling

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .macOS: String(localized: "Mouse-first tiling")
        case .tiling: String(localized: "Keyboard-first tiling")
        case .scrolling: String(localized: "Scrolling columns")
        }
    }

    var detail: String {
        switch self {
        case .macOS: String(localized: "Dwindle tiles with roomy gaps and click to focus.")
        case .tiling: String(
                localized: "Dwindle with keyboard controls familiar from AeroSpace, i3, yabai and Amethyst."
            )
        case .scrolling: String(localized: "Niri columns for users of niri, PaperWM or Paneru.")
        }
    }
}

struct WelcomePreset {
    let profile: WelcomeProfile
    var mouseFirst: Bool
    var showBar: Bool
    var animations: Bool
    var replaceShortcuts: Bool

    init(_ profile: WelcomeProfile, animations: Bool, replaceShortcuts: Bool) {
        self.profile = profile
        mouseFirst = profile == .macOS
        showBar = !mouseFirst
        self.animations = animations
        self.replaceShortcuts = replaceShortcuts
    }

    func apply(to settings: inout SettingsExport) {
        let layout: LayoutType = profile == .scrolling ? .niri : .dwindle
        settings.defaultLayoutType = layout
        for index in settings.workspaceConfigurations.indices {
            let row = settings.workspaceConfigurations[index]
            if let stock = BuiltInSettingsDefaults.workspaceConfigurations.first(where: {
                   $0.id == row.id && $0.name == row.name
               }),
               row.layoutType == stock.layoutType, row.layoutType != layout
            {
                settings.workspaceConfigurations[index].layoutType = .defaultLayout
            }
        }
        if profile == .macOS { settings.gaps.size = 24 }
        if profile == .scrolling { settings.niri.centerFocusedColumn = .onOverflow }
        if mouseFirst { settings.focus.followsMouse = false }
        settings.animationsEnabled = animations
        settings.workspaceBar.enabled = showBar
        if replaceShortcuts {
            settings.hotkeysEnabled = true
            applyShortcuts(to: &settings)
        }
    }

    private static let tourShortcuts: Set<String> = ["openCommandPalette", "openMenuAnywhere", "toggleQuakeTerminal"]
    static let tilingShortcuts = [
        "focus.left": kVK_ANSI_H,
        "focus.down": kVK_ANSI_J,
        "focus.up": kVK_ANSI_K,
        "focus.right": kVK_ANSI_L
    ].mapValues {
        HotkeyTrigger.chord(KeyBinding(keyCode: UInt32($0), modifiers: UInt32(optionKey)))
    }

    private func applyShortcuts(to settings: inout SettingsExport) {
        let desired = settings.hotkeyBindings.map { row -> HotkeyTrigger? in
            guard !row.command.isPresentationLocal, let factory = HotkeyBindingRegistry.defaultBinding(for: row.id)
            else { return nil }
            let standard = retargetHyper(factory.binding, from: .default, to: settings.hyperKeyModifiers)
            guard !standard.isUnassigned else { return nil }
            if mouseFirst { return Self.tourShortcuts.contains(row.id) ? standard : .unassigned }
            return profile == .tiling ? Self.tilingShortcuts[row.id] ?? standard : standard
        }
        let custom = settings.hotkeyBindings.indices.compactMap { index -> HotkeyTrigger? in
            let row = settings.hotkeyBindings[index]
            guard desired[index] == nil, !row.command.isPresentationLocal else { return nil }
            return row.binding
        }
        for (index, trigger) in desired.enumerated() {
            guard let trigger else { continue }
            settings.hotkeyBindings[index].binding = custom
                .contains { $0.conflicts(with: trigger) } ? .unassigned : trigger
        }
    }
}

private func retargetHyper(
    _ trigger: HotkeyTrigger, from previous: HyperKeyModifiers, to current: HyperKeyModifiers
) -> HotkeyTrigger {
    let mask = previous.carbonMask
    guard previous != current, let key = trigger.chordBinding,
          key.sidedModifiers.isEmpty, key.modifiers & mask == mask
    else { return trigger }
    return .chord(KeyBinding(keyCode: key.keyCode, modifiers: key.modifiers & ~mask | current.carbonMask))
}

@MainActor @Observable
final class WelcomeSetup {
    let settings: SettingsStore
    var preset: WelcomePreset
    private(set) var errorMessage: String?
    private var undoEdit: WelcomeSetupUndo?

    var canUndo: Bool {
        undoEdit != nil
    }

    init(settings: SettingsStore) {
        self.settings = settings
        let defaults = settings.withDynamicHotkeys(HotkeyBindingRegistry.defaults())
        preset = WelcomePreset(
            .macOS, animations: settings.animationsEnabled,
            replaceShortcuts: settings.hotkeysEnabled && settings.hotkeyBindings == defaults
        )
    }

    func select(_ profile: WelcomeProfile) {
        guard preset.profile != profile else { return }
        preset = WelcomePreset(profile, animations: preset.animations, replaceShortcuts: preset.replaceShortcuts)
    }

    func clearError() {
        errorMessage = nil
    }

    @discardableResult
    func apply() -> Bool {
        let before = settings.toExport()
        var draft = before
        preset.apply(to: &draft)
        do {
            try settings.commitSettingsDraft(draft)
            undoEdit = before == draft ? nil : WelcomeSetupUndo(before: before, after: draft)
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func undo() -> Bool {
        guard let undoEdit else { return false }
        var draft = settings.toExport()
        undoEdit.restore(in: &draft)
        do {
            try settings.commitSettingsDraft(draft)
            self.undoEdit = nil
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

private struct WelcomeSetupUndo {
    let before: SettingsExport
    let after: SettingsExport

    func restore(in current: inout SettingsExport) {
        func restore<Value: Equatable>(_ field: WritableKeyPath<SettingsExport, Value>) {
            if before[keyPath: field] != after[keyPath: field], current[keyPath: field] == after[keyPath: field] {
                current[keyPath: field] = before[keyPath: field]
            }
        }
        restore(\.defaultLayoutType)
        restore(\.gaps.size)
        restore(\.niri.centerFocusedColumn)
        restore(\.focus.followsMouse)
        restore(\.animationsEnabled)
        restore(\.workspaceBar.enabled)
        restore(\.hotkeysEnabled)
        restoreWorkspaceLayouts(in: &current.workspaceConfigurations)
        restoreShortcuts(in: &current)
    }

    private func restoreShortcuts(in current: inout SettingsExport) {
        let hyper = current.hyperKeyModifiers
        func retargetedGlobals(
            _ rows: [HotkeyBinding],
            from composition: HyperKeyModifiers
        ) -> [String: HotkeyTrigger] {
            Dictionary(uniqueKeysWithValues: rows.lazy.filter { !$0.command.isPresentationLocal }.map {
                ($0.id, retargetHyper($0.binding, from: composition, to: hyper))
            })
        }
        let previous = retargetedGlobals(before.hotkeyBindings, from: before.hyperKeyModifiers)
        let applied = retargetedGlobals(after.hotkeyBindings, from: after.hyperKeyModifiers)
        let globalIndices = current.hotkeyBindings.indices.filter {
            !current.hotkeyBindings[$0].command.isPresentationLocal
        }
        let currentTriggers = current.hotkeyBindings.map(\.binding)
        var restored = currentTriggers
        for index in globalIndices {
            let row = current.hotkeyBindings[index]
            if let trigger = previous[row.id], row.binding == applied[row.id] {
                restored[index] = trigger
            }
        }

        var blocked: [Int]
        repeat {
            blocked = globalIndices.filter { index in
                restored[index] != currentTriggers[index] && globalIndices.contains { other in
                    index != other && restored[index].conflicts(with: restored[other])
                }
            }
            for index in blocked {
                restored[index] = currentTriggers[index]
            }
        } while !blocked.isEmpty

        for index in globalIndices {
            current.hotkeyBindings[index].binding = restored[index]
        }
    }

    private func restoreWorkspaceLayouts(in current: inout [WorkspaceConfiguration]) {
        let reusedIDs = Set([before.workspaceConfigurations, after.workspaceConfigurations, current]
            .flatMap { rows -> [UUID] in
                Dictionary(grouping: rows, by: \.id).compactMap { id, group in group.count > 1 ? id : nil }
            })
        func layouts(_ rows: [WorkspaceConfiguration]) -> [WorkspaceKey: LayoutType] {
            Dictionary(rows.map { (key($0), $0.layoutType) }, uniquingKeysWith: { first, _ in first })
        }
        func key(_ row: WorkspaceConfiguration) -> WorkspaceKey {
            WorkspaceKey(id: row.id, name: reusedIDs.contains(row.id) ? row.name : nil)
        }
        let previous = layouts(before.workspaceConfigurations)
        let applied = layouts(after.workspaceConfigurations)
        for index in current.indices {
            let identity = key(current[index])
            if let layout = previous[identity], layout != applied[identity],
               current[index].layoutType == applied[identity]
            {
                current[index].layoutType = layout
            }
        }
    }

    private struct WorkspaceKey: Hashable {
        let id: UUID
        let name: String?
    }
}
