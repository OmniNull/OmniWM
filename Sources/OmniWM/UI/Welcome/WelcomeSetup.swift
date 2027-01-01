// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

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
        case .macOS: "Windows share the display. You click and drag."
        case .tiling: "Windows share the display. H, J, K and L take you from one to the next."
        case .scrolling: "Windows keep their width in columns you scroll through."
        }
    }
}

struct WelcomePreset: Codable, Equatable {
    private(set) var profile: WelcomeProfile
    var usesLetters = false
    var showBar: Bool?
    var animations: Bool?

    init(_ profile: WelcomeProfile) {
        self.profile = profile
    }

    init(_ profile: WelcomeProfile, animations: Bool) {
        self.profile = profile
        usesLetters = profile == .tiling
        showBar = profile != .macOS
        self.animations = animations
    }

    mutating func select(_ profile: WelcomeProfile) {
        guard self.profile != profile else { return }
        self = WelcomePreset(profile, animations: animations ?? true)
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

    func apply(to settings: inout SettingsExport) {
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
    }
}

struct WelcomeShortcuts: Codable, Equatable {
    var isOn = true
    var set = HotkeySet()

    func apply(to settings: inout SettingsExport) {
        settings.hotkeysEnabled = isOn
        settings.use(set.printed(on: .now))
    }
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
    func apply(_ preset: WelcomePreset, shortcuts: WelcomeShortcuts? = nil) -> Bool {
        adjust {
            preset.apply(to: &$0)
            shortcuts?.apply(to: &$0)
        }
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
