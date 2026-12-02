// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation

@MainActor @Observable
final class PresentationShortcutCache {
    private(set) var shortcuts: PresentationShortcuts
    @ObservationIgnored let layoutObserver = KeyboardLayoutObserver()
    @ObservationIgnored private var bindings: [HotkeyBinding]
    @ObservationIgnored private var overviewToggleChords: [KeyBinding] = []
    @ObservationIgnored private var layout: [UInt16: UInt16]

    init(bindings: [HotkeyBinding], layout: [UInt16: UInt16] = KeyboardLayoutKeyCode.charactersByKeyCode()) {
        let localBindings = bindings.filter { $0.command.isPresentationLocal }
        self.bindings = localBindings
        self.layout = layout
        shortcuts = PresentationShortcuts(bindings: localBindings, layout: layout)
    }

    func updateBindings(
        _ settingsBindings: borrowing [HotkeyBinding], effectiveBindings: borrowing [HotkeyBinding]
    ) -> Bool {
        let localChanged = !matchesLocalBindings(settingsBindings)
        let toggleChanged = !matchesOverviewToggleChords(effectiveBindings)
        guard localChanged || toggleChanged else { return false }
        if localChanged {
            let supplied = settingsBindings.span
            bindings.removeAll(keepingCapacity: true)
            for index in supplied.indices where supplied[index].command.isPresentationLocal {
                bindings.append(supplied[index])
            }
        }
        if toggleChanged {
            let supplied = effectiveBindings.span
            overviewToggleChords.removeAll(keepingCapacity: true)
            for index in supplied.indices where supplied[index].command == .presentation(.overview) {
                if let chord = supplied[index].binding.chordBinding {
                    overviewToggleChords.append(chord)
                }
            }
        }
        return rebuild()
    }

    private func matchesLocalBindings(_ settingsBindings: borrowing [HotkeyBinding]) -> Bool {
        let saved = bindings.span
        let settings = settingsBindings.span
        var localIndex = 0
        for index in settings.indices where settings[index].command.isPresentationLocal {
            guard localIndex < saved.count, saved[localIndex] == settings[index] else { return false }
            localIndex += 1
        }
        return localIndex == saved.count
    }

    private func matchesOverviewToggleChords(_ effectiveBindings: borrowing [HotkeyBinding]) -> Bool {
        let saved = overviewToggleChords.span
        let effective = effectiveBindings.span
        var chordIndex = 0
        for index in effective.indices where effective[index].command == .presentation(.overview) {
            guard let chord = effective[index].binding.chordBinding else { continue }
            guard chordIndex < saved.count, saved[chordIndex] == chord else { return false }
            chordIndex += 1
        }
        return chordIndex == saved.count
    }

    func updateLayout(_ layout: [UInt16: UInt16]) -> Bool {
        guard layout != self.layout else { return false }
        self.layout = layout
        return rebuild()
    }

    private func rebuild() -> Bool {
        let updated = PresentationShortcuts(
            bindings: bindings,
            layout: layout,
            overviewToggleChords: overviewToggleChords
        )
        guard updated != shortcuts else { return false }
        shortcuts = updated
        return true
    }
}
