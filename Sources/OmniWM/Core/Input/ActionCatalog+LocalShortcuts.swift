// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import Foundation

enum PaletteShortcut: Hashable {
    case mode(CommandPaletteMode)
    case topHit(Int)
    case nextGroup, previousGroup, nextResult, previousResult
    case togglePreview, quickLook, reveal, alternate, setMark, removeMark
}

enum OverviewShortcut: Hashable, CaseIterable {
    case nextDisplay, previousDisplay, nextSelection, previousSelection, closeSelection
}

extension ActionCatalog {
    static func appendLocalShortcutBindings(_ specs: inout [ActionSpec]) {
        let command = UInt32(cmdKey)
        let control = UInt32(controlKey)
        let shift = UInt32(shiftKey)
        let mark = UInt32(controlKey | optionKey | shiftKey)
        for (index, mode) in CommandPaletteMode.allCases.enumerated() {
            appendPalette(.mode(mode), "mode.\(mode.rawValue)", key: Int(digitCodes[index]), modifiers: command)
        }
        for (index, code) in digitCodes.prefix(UnifiedSearch.topHitLimit).enumerated() {
            appendPalette(.topHit(index), "topHit.\(index + 1)", key: Int(code), modifiers: command)
        }
        appendPalette(.nextGroup, "nextGroup", key: kVK_Tab)
        appendPalette(.previousGroup, "previousGroup", key: kVK_Tab, modifiers: shift)
        appendPalette(.nextResult, "nextResult", key: kVK_ANSI_N, modifiers: control)
        appendPalette(.previousResult, "previousResult", key: kVK_ANSI_P, modifiers: control)
        appendPalette(.togglePreview, "togglePreview", key: kVK_ANSI_Y, modifiers: command)
        appendPalette(.quickLook, "quickLook", key: kVK_Space)
        appendPalette(.reveal, "reveal", key: kVK_ANSI_R, modifiers: command)
        appendPalette(.alternate, "alternate", key: kVK_Return, modifiers: shift)
        appendPalette(.setMark, "setMark", key: kVK_ANSI_M, modifiers: mark)
        appendPalette(.removeMark, "removeMark", key: kVK_ANSI_R, modifiers: mark)
        appendOverview(.nextDisplay, "nextDisplay", key: kVK_Tab, modifiers: control)
        appendOverview(.previousDisplay, "previousDisplay", key: kVK_Tab, modifiers: control | shift)
        appendOverview(.nextSelection, "nextSelection", key: kVK_Tab)
        appendOverview(.previousSelection, "previousSelection", key: kVK_Tab, modifiers: shift)
        appendOverview(.closeSelection, "closeSelection", key: kVK_ANSI_W, modifiers: command)

        func appendPalette(_ shortcut: PaletteShortcut, _ id: String, key: Int, modifiers: UInt32 = 0) {
            specs.append(action(
                id: "palette.\(id)", command: .paletteShortcut(shortcut), category: .commandPalette,
                binding: KeyBinding(keyCode: UInt32(key), modifiers: modifiers)
            ))
        }
        func appendOverview(_ shortcut: OverviewShortcut, _ id: String, key: Int, modifiers: UInt32 = 0) {
            specs.append(action(
                id: "overview.\(id)", command: .overviewShortcut(shortcut), category: .overview,
                binding: KeyBinding(keyCode: UInt32(key), modifiers: modifiers)
            ))
        }
    }
}

extension PaletteShortcut {
    var title: LocalizedStringResource {
        switch self {
        case let .mode(mode): LocalizedStringResource("Switch to \(mode.localizedDisplayName) mode", bundle: .omniWM)
        case let .topHit(index): LocalizedStringResource("Open top hit \(index + 1)", bundle: .omniWM)
        case .nextGroup: LocalizedStringResource("Next mode or section", bundle: .omniWM)
        case .previousGroup: LocalizedStringResource("Previous mode or section", bundle: .omniWM)
        case .nextResult: LocalizedStringResource("Next result", bundle: .omniWM)
        case .previousResult: LocalizedStringResource("Previous result", bundle: .omniWM)
        case .togglePreview: LocalizedStringResource("Toggle file preview", bundle: .omniWM)
        case .quickLook: LocalizedStringResource("Quick Look", bundle: .omniWM)
        case .reveal: LocalizedStringResource("Reveal in Finder", bundle: .omniWM)
        case .alternate: LocalizedStringResource("Alternate action", bundle: .omniWM)
        case .setMark: LocalizedStringResource("Set window mark", bundle: .omniWM)
        case .removeMark: LocalizedStringResource("Remove window mark", bundle: .omniWM)
        }
    }
}

extension OverviewShortcut {
    var title: LocalizedStringResource {
        switch self {
        case .nextDisplay: LocalizedStringResource("Next display", bundle: .omniWM)
        case .previousDisplay: LocalizedStringResource("Previous display", bundle: .omniWM)
        case .nextSelection: LocalizedStringResource("Next selection", bundle: .omniWM)
        case .previousSelection: LocalizedStringResource("Previous selection", bundle: .omniWM)
        case .closeSelection: LocalizedStringResource("Close selected window", bundle: .omniWM)
        }
    }
}
