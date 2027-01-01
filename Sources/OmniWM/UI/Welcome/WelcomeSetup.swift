// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import Foundation
import Observation

enum WelcomeProfile: String, Codable, CaseIterable, Identifiable {
    case macOS, tiling, scrolling

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .macOS: "Rectangle, Magnet or plain macOS"
        case .tiling: "AeroSpace, yabai, i3 or Amethyst"
        case .scrolling: "niri, PaperWM or Paneru"
        }
    }

    var icon: String {
        switch self {
        case .macOS: "cursorarrow"
        case .tiling: "square.split.2x2"
        case .scrolling: "rectangle.split.3x1"
        }
    }

    var tint: SettingsTint {
        switch self {
        case .macOS: .mint
        case .tiling: .blue
        case .scrolling: .purple
        }
    }

    var detail: String {
        switch self {
        case .macOS: "Windows share the display. You click and drag, few shortcuts."
        case .tiling: "Windows share the display. Option with H, J, K and L goes from one to the next."
        case .scrolling: "Windows keep their width in columns you scroll through."
        }
    }
}

struct WelcomePreset: Codable, Equatable {
    private(set) var profile: WelcomeProfile
    var usesLetters = false
    var showBar: Bool?
    var animations: Bool?
    var replaceShortcuts: Bool?

    init(_ profile: WelcomeProfile) {
        self.profile = profile
    }

    init(_ profile: WelcomeProfile, animations: Bool, replaceShortcuts: Bool) {
        self.profile = profile
        usesLetters = profile == .tiling
        showBar = profile != .macOS
        self.animations = animations
        self.replaceShortcuts = replaceShortcuts
    }

    mutating func select(_ profile: WelcomeProfile) {
        guard self.profile != profile else { return }
        self = WelcomePreset(profile, animations: animations ?? true, replaceShortcuts: replaceShortcuts ?? true)
    }

    static func setLayout(_ layout: LayoutType, in settings: inout SettingsExport) {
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
    }

    func apply(to settings: inout SettingsExport, replacingShortcuts: Bool) {
        Self.setLayout(profile == .scrolling ? .niri : .dwindle, in: &settings)
        if profile == .macOS {
            settings.gaps.size = 24
            settings.focus.followsMouse = false
        }
        if profile == .scrolling,
           settings.niri.centerFocusedColumn == SettingsExport.Niri.defaults().centerFocusedColumn
        {
            settings.niri.centerFocusedColumn = .onOverflow
        }
        if let animations { settings.animationsEnabled = animations }
        if let showBar { settings.workspaceBar.enabled = showBar }
        if replacingShortcuts {
            settings.hotkeysEnabled = true
            applyShortcuts(to: &settings)
        }
    }

    private static let tourShortcuts: Set<String> = [
        "openCommandPalette", "openMenuAnywhere", "toggleOverview", "toggleQuakeTerminal"
    ]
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
            if profile == .macOS { return Self.tourShortcuts.contains(row.id) ? standard : .unassigned }
            return usesLetters ? Self.tilingShortcuts[row.id] ?? standard : standard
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

func retargetHyper(
    _ trigger: HotkeyTrigger, from previous: HyperKeyModifiers, to current: HyperKeyModifiers
) -> HotkeyTrigger {
    let mask = previous.carbonMask
    guard previous != current, let key = trigger.chordBinding,
          key.sidedModifiers.isEmpty, key.modifiers & mask == mask
    else { return trigger }
    return .chord(KeyBinding(keyCode: key.keyCode, modifiers: key.modifiers & ~mask | current.carbonMask))
}

struct WelcomeSetupChange: Codable, Equatable {
    let before: SettingsFileModel
    let after: SettingsFileModel
}

@MainActor @Observable
final class WelcomeSetup {
    let settings: SettingsStore
    private(set) var errorMessage: String?
    private var undoEdit: WelcomeSetupUndo?
    var tourEdits: SettingsUndo?
    @ObservationIgnored private var span: (before: SettingsExport, after: SettingsExport)?

    var canUndo: Bool {
        undoEdit != nil || tourEdits?.name != nil
    }

    var hasStandardShortcuts: Bool {
        settings.hotkeysEnabled
            && settings.hotkeyBindings == settings.withDynamicHotkeys(HotkeyBindingRegistry.defaults())
    }

    var change: WelcomeSetupChange? {
        span.map { WelcomeSetupChange(before: SettingsFileModel(export: $0.before), after: .init(export: $0.after)) }
    }

    init(settings: SettingsStore, change: WelcomeSetupChange? = nil) {
        self.settings = settings
        if let change { note(from: change.before.toSettingsExport(), to: change.after.toSettingsExport()) }
    }

    func dismissError() {
        errorMessage = nil
    }

    @discardableResult
    func apply(_ preset: WelcomePreset) -> Bool {
        let replaces = preset.replaceShortcuts ?? hasStandardShortcuts
        return adjust { preset.apply(to: &$0, replacingShortcuts: replaces) }
    }

    @discardableResult
    func adjust(_ change: (inout SettingsExport) -> Void) -> Bool {
        let before = settings.toExport()
        var draft = before
        change(&draft)
        do {
            try settings.commitSettingsDraft(draft)
            note(from: before, to: draft)
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func write(_ change: () -> Void) {
        let before = settings.toExport()
        change()
        note(since: before)
    }

    func note(since before: SettingsExport) {
        note(from: before, to: settings.toExport())
    }

    private func note(from before: SettingsExport, to after: SettingsExport) {
        guard before != after else { return }
        if undoEdit == nil { undoEdit = WelcomeSetupUndo(before) }
        undoEdit?.include(from: before, to: after)
        span = (span?.before ?? before, after)
    }

    @discardableResult
    func undo() -> Bool {
        let undidTour = tourEdits?.name != nil
        while tourEdits?.name != nil { tourEdits?.undo() }
        guard let undoEdit else { return undidTour }
        var draft = settings.toExport()
        undoEdit.restore(in: &draft)
        do {
            try settings.commitSettingsDraft(draft)
            self.undoEdit = nil
            span = nil
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
