// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import Foundation
import Observation

enum WelcomeProfile: CaseIterable, Identifiable {
    case macOS, rectangle, tiling, scrolling

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .macOS: String(localized: "Just macOS")
        case .rectangle: "Rectangle / Magnet"
        case .tiling: "AeroSpace / i3 / yabai / Amethyst"
        case .scrolling: "niri / PaperWM / Paneru"
        }
    }

    var detail: String {
        switch self {
        case .macOS: String(localized: "Tile windows with roomy gaps, click to focus, and keep the macOS menu bar.")
        case .rectangle: String(localized: "Start with Dwindle tiling and a few shortcuts. Windows tile automatically.")
        case .tiling: String(
                localized: "Use Dwindle with Option-H/J/K/L for focus and Option-1 through 9 for workspaces. Configuration import is planned for later."
            )
        case .scrolling: String(
                localized: "Scroll through Niri columns with the standard shortcuts. The focused column centers when it would overflow."
            )
        }
    }

    var mouseFirst: Bool {
        self == .macOS || self == .rectangle
    }
}

struct WelcomePreset {
    let profile: WelcomeProfile
    var mouseFirst: Bool
    var showBar: Bool
    var animations: Bool

    init(_ profile: WelcomeProfile, animations: Bool) {
        self.profile = profile
        mouseFirst = profile.mouseFirst
        showBar = !profile.mouseFirst
        self.animations = animations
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
        settings.hotkeysEnabled = true
        applyShortcuts(to: &settings)
    }

    private static let tourShortcuts: Set<String> = ["openCommandPalette", "openMenuAnywhere", "toggleQuakeTerminal"]
    private static let tilingShortcuts = [
        "focus.left": kVK_ANSI_H,
        "focus.down": kVK_ANSI_J,
        "focus.up": kVK_ANSI_K,
        "focus.right": kVK_ANSI_L
    ].mapValues {
        HotkeyTrigger.chord(KeyBinding(keyCode: UInt32($0), modifiers: UInt32(optionKey)))
    }

    private func applyShortcuts(to settings: inout SettingsExport) {
        let desired = settings.hotkeyBindings.map { row -> HotkeyTrigger? in
            guard let factory = HotkeyBindingRegistry.defaultBinding(for: row.id) else { return nil }
            let standard = retargetHyper(factory.binding, from: .default, to: settings.hyperKeyModifiers)
            let tiling = Self.tilingShortcuts[row.id]
            guard row.binding.isUnassigned || row.binding == standard else { return nil }
            if mouseFirst { return Self.tourShortcuts.contains(row.id) ? standard : .unassigned }
            return profile == .tiling ? tiling ?? standard : standard
        }
        let custom = settings.hotkeyBindings.indices.compactMap { index in
            desired[index] == nil ? settings.hotkeyBindings[index].binding : nil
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
    enum Step: CaseIterable { case system, profile, preferences, tour }

    let settings: SettingsStore
    var step = Step.system
    var preset: WelcomePreset
    private(set) var errorMessage: String?
    private var undoEdit: WelcomeSetupUndo?
    var canUndo: Bool {
        undoEdit != nil
    }

    init(settings: SettingsStore) {
        self.settings = settings
        preset = WelcomePreset(.macOS, animations: settings.animationsEnabled)
    }

    func select(_ profile: WelcomeProfile) {
        guard preset.profile != profile else { return }
        preset = WelcomePreset(profile, animations: preset.animations)
    }

    func skip() {
        errorMessage = nil
        step = .tour
    }

    func apply() {
        let before = settings.toExport()
        var draft = before
        preset.apply(to: &draft)
        do {
            try settings.commitSettingsDraft(draft)
            undoEdit = before == draft ? nil : WelcomeSetupUndo(before: before, after: draft)
            errorMessage = nil
            step = .tour
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func undo() {
        guard let undoEdit else { return }
        var draft = settings.toExport()
        undoEdit.restore(in: &draft)
        do {
            try settings.commitSettingsDraft(draft)
            self.undoEdit = nil
            errorMessage = nil
            step = .preferences
        } catch {
            errorMessage = error.localizedDescription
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
        func currentTrigger(_ trigger: HotkeyTrigger) -> HotkeyTrigger {
            retargetHyper(trigger, from: before.hyperKeyModifiers, to: hyper)
        }
        let previous = Dictionary(uniqueKeysWithValues: before.hotkeyBindings
            .map { ($0.id, currentTrigger($0.binding)) })
        let applied = Dictionary(uniqueKeysWithValues: after.hotkeyBindings.map { ($0.id, currentTrigger($0.binding)) })
        let candidates = current.hotkeyBindings.filter {
            previous[$0.id] != nil && previous[$0.id] != applied[$0.id] && $0.binding == applied[$0.id]
        }
        let candidateIDs = Set(candidates.map(\.id))
        var kept = current.hotkeyBindings.filter { !candidateIDs.contains($0.id) }.map(\.binding)
        var restored: [String: HotkeyTrigger] = [:]
        for candidate in candidates {
            guard let trigger = previous[candidate.id], !kept.contains(where: { $0.conflicts(with: trigger) }),
                  !candidates.contains(where: { $0.id != candidate.id && $0.binding.conflicts(with: trigger) })
            else { continue }
            restored[candidate.id] = trigger
            kept.append(trigger)
        }
        for index in current.hotkeyBindings.indices {
            if let trigger = restored[current.hotkeyBindings[index].id] {
                current.hotkeyBindings[index].binding = trigger
            }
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
