// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon

struct MenuNavigationKeys: Equatable {
    var next: KeyBinding?
    var previous: KeyBinding?
}

struct PresentationShortcuts: Equatable {
    private enum Context: Hashable {
        case palette(CommandPaletteMode)
        case unified
        case overview

        static let all = CommandPaletteMode.allCases.map(Self.palette) + [.unified, .overview]

        func accepts(_ command: HotkeyCommand) -> Bool {
            switch (self, command) {
            case (.overview, .overviewShortcut):
                true
            case (.palette, .paletteShortcut(.mode)):
                true
            case (.unified, .paletteShortcut(.topHit)):
                true
            case (.palette(.files), .paletteShortcut(.togglePreview)),
                 (.palette(.files), .paletteShortcut(.quickLook)),
                 (.palette(.windows), .paletteShortcut(.setMark)),
                 (.palette(.windows), .paletteShortcut(.removeMark)),
                 (.palette(.applications), .paletteShortcut(.applicationActions)),
                 (.unified, .paletteShortcut(.applicationActions)),
                 (.unified, .paletteShortcut(.setMark)),
                 (.unified, .paletteShortcut(.removeMark)):
                true
            case (.palette, .paletteShortcut(let action)),
                 (.unified, .paletteShortcut(let action)):
                switch action {
                case .nextGroup,
                     .previousGroup,
                     .nextResult,
                     .previousResult,
                     .reveal,
                     .alternate: true
                default: false
                }
            default:
                false
            }
        }
    }

    static let defaults = Self(bindings: HotkeyBindingRegistry.defaults())

    private let byCommand: [HotkeyCommand: [KeyBinding]]
    private let maps: [Context: [KeyBinding: HotkeyCommand]]
    private let labels: [HotkeyCommand: String]
    private let paletteLabels: [PaletteShortcut: String]
    private let modeFallback: [KeyBinding: PaletteShortcut]
    private let ambiguousCommands: Set<HotkeyCommand>
    private let overviewToggleChords: [KeyBinding]
    let menuNavigation: MenuNavigationKeys
    let paletteChords: [KeyBinding]
    let overviewChords: [KeyBinding]
    let overviewUndoKey: UInt16?

    init(
        bindings: [HotkeyBinding],
        layout: [UInt16: UInt16] = [:],
        overviewToggleChords: [KeyBinding] = []
    ) {
        let layout = layout.mapValues(KeyboardLayoutKeyCode.lowercased)
        overviewUndoKey = Self.letterKeyCodes("z", fallback: UInt16(kVK_ANSI_Z), layout: layout).first
        let rows = bindings.compactMap { row -> (HotkeyCommand, [KeyBinding])? in
            guard row.command.isPresentationLocal else { return nil }
            return (row.command, Self.resolvedChords(for: row, layout: layout))
        }
        byCommand = Dictionary(rows, uniquingKeysWith: { first, _ in first })
        self.overviewToggleChords = overviewToggleChords
        let defaultCommands = Set(bindings.lazy.filter { $0.binding == .presentationDefault }.map(\.command))

        var maps: [Context: [KeyBinding: HotkeyCommand]] = [:]
        var modeFallback: [KeyBinding: PaletteShortcut] = [:]
        var ambiguousCommands: Set<HotkeyCommand> = []
        var palette: Set<KeyBinding> = []
        var overview: Set<KeyBinding> = []
        for context in Context.all {
            let map = Self.activeMap(
                for: context, rows: rows,
                overviewToggleChords: overviewToggleChords, ambiguousCommands: &ambiguousCommands
            )
            maps[context] = map
            switch context {
            case .overview: overview.formUnion(map.keys)
            case .palette:
                palette.formUnion(map.keys)
                for (chord, command) in map {
                    if case let .paletteShortcut(action) = command, case .mode = action { modeFallback[chord] = action }
                }
            case .unified: palette.formUnion(map.keys)
            }
        }
        self.maps = maps
        self.modeFallback = modeFallback
        self.ambiguousCommands = ambiguousCommands
        var configuredLabels: [HotkeyCommand: String] = [:]
        var paletteLabels: [PaletteShortcut: String] = [:]
        for (command, chords) in rows {
            let letter = defaultCommands.contains(command) ? Self.layoutLetter(for: command) : nil
            if let first = chords.first {
                configuredLabels[command] = Self.label(for: first, letter: letter)
            }
            guard case let .paletteShortcut(action) = command,
                  let chord = chords.first(where: { chord in Context.all.contains { maps[$0]?[chord] == command } })
            else { continue }
            paletteLabels[action] = Self.label(for: chord, letter: chord == chords.first ? letter : nil)
        }
        menuNavigation = Self.menuKeys(byCommand, defaults: defaultCommands, in: maps[.palette(.menu)], layout: layout)
        labels = configuredLabels
        self.paletteLabels = paletteLabels
        paletteChords = rows.flatMap(\.1).filter { palette.remove($0) != nil }
        overviewChords = rows.flatMap(\.1).filter { overview.remove($0) != nil }
    }

    private static func menuKeys(
        _ chords: [HotkeyCommand: [KeyBinding]], defaults: Set<HotkeyCommand>,
        in active: [KeyBinding: HotkeyCommand]?, layout: [UInt16: UInt16]
    ) -> MenuNavigationKeys {
        func customChord(_ action: PaletteShortcut) -> KeyBinding? {
            let command = HotkeyCommand.paletteShortcut(action)
            guard !defaults.contains(command), let chord = chords[command]?.first,
                  active?[chord] == command
            else { return nil }
            guard chord == ActionCatalog.spec(for: command)?.defaultBinding,
                  let letter = layoutLetter(for: command)
            else { return chord }
            let expected = KeyboardLayoutKeyCode.letter(letter)
            return layout[UInt16(chord.keyCode), default: expected] == expected ? nil : chord
        }
        return MenuNavigationKeys(next: customChord(.nextResult), previous: customChord(.previousResult))
    }

    private static func activeMap(
        for context: Context, rows: [(HotkeyCommand, [KeyBinding])],
        overviewToggleChords: [KeyBinding], ambiguousCommands: inout Set<HotkeyCommand>
    ) -> [KeyBinding: HotkeyCommand] {
        var map: [KeyBinding: HotkeyCommand] = [:]
        var ambiguous: Set<KeyBinding> = []
        for (command, chords) in rows where context.accepts(command) {
            for chord in chords {
                if context == .overview, overviewToggleChords.contains(where: chord.conflicts(with:)) { continue }
                if let other = map.updateValue(command, forKey: chord), other != command {
                    ambiguous.insert(chord)
                    ambiguousCommands.insert(other)
                    ambiguousCommands.insert(command)
                }
            }
        }
        for chord in ambiguous { map.removeValue(forKey: chord) }
        return map
    }

    func paletteAction(
        keyCode: UInt16, modifiers: NSEvent.ModifierFlags, mode: CommandPaletteMode?
    ) -> PaletteShortcut? {
        let context = mode.map(Context.palette) ?? .unified
        let chord = Self.eventChord(keyCode: keyCode, modifiers: modifiers)
        if case let .paletteShortcut(action)? = maps[context]?[chord] { return action }
        return mode == nil ? modeFallback[chord] : nil
    }

    func overviewAction(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> OverviewShortcut? {
        let chord = Self.eventChord(keyCode: keyCode, modifiers: modifiers)
        guard case let .overviewShortcut(action)? = maps[.overview]?[chord]
        else { return nil }
        return action
    }

    private static func eventChord(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> KeyBinding {
        let mask = ModifierFlagMask.carbonModifiers(independent: UInt64(modifiers.rawValue))
        return KeyBinding(keyCode: UInt32(keyCode), modifiers: mask)
    }
}

extension PresentationShortcuts {
    func paletteLabel(for action: PaletteShortcut) -> String {
        paletteLabels[action] ?? ""
    }

    func label(for command: HotkeyCommand) -> String {
        labels[command] ?? ""
    }

    private static func label(for chord: KeyBinding, letter: Unicode.Scalar?) -> String {
        guard let letter, ![UInt32(kVK_Return), UInt32(kVK_ANSI_KeypadEnter)].contains(chord.keyCode)
        else { return chord.displayString }
        return KeySymbolMapper.modifierSymbols(chord.modifiers) + String(letter).uppercased()
    }

    func chords(for command: HotkeyCommand) -> [KeyBinding] {
        byCommand[command] ?? []
    }

    static func overlappingLocals(
        for trigger: HotkeyTrigger, command: HotkeyCommand, in bindings: [HotkeyBinding],
        layout: [UInt16: UInt16]? = nil
    ) -> [HotkeyBinding] {
        guard let chord = trigger.chordBinding else { return [] }
        let keys = (layout ?? KeyboardLayoutKeyCode.charactersByKeyCode()).mapValues(KeyboardLayoutKeyCode.lowercased)
        return bindings.filter { row in
            row.command != command && row.command.isPresentationLocal
                && Context.all.contains { $0.accepts(command) && $0.accepts(row.command) }
                && resolvedChords(for: row, layout: keys).contains(where: chord.conflicts(with:))
        }
    }

    func notes(for binding: HotkeyBinding, globalBindings: [HotkeyBinding]) -> [String] {
        let command = binding.command
        guard command.isPresentationLocal else {
            guard let chord = binding.binding.chordBinding else { return [] }
            var notes: [String] = []
            if paletteChords.contains(where: chord.conflicts(with:)) {
                notes.append("The Command Palette uses this shortcut while it is open.")
            }
            if overviewChords.contains(where: chord.conflicts(with:)) {
                notes.append("Overview uses this shortcut while it is open.")
            }
            return notes
        }

        let assigned = chords(for: command)
        var notes: [String] = []
        if case .overviewShortcut = command,
           assigned.contains(where: { chord in overviewToggleChords.contains(where: chord.conflicts(with:)) })
        {
            notes.append("The Overview toggle takes priority over this shortcut.")
        }
        if ambiguousCommands.contains(command) {
            notes
                .append(
                    "Another shortcut in this view uses the same key. The shared key is inactive where both actions are available."
                )
        }
        let active = assigned.filter { chord in Context.all.contains { maps[$0]?[chord] == command } }
        if globalBindings.contains(where: { row in
            active.contains { chord in row.binding.chordBinding?.conflicts(with: chord) == true }
        }) {
            notes
                .append(
                    "This shortcut takes priority over the matching global shortcut while this view is open."
                )
        }
        return notes
    }

    static func isValidLocalTrigger(_ trigger: HotkeyTrigger, for command: HotkeyCommand) -> Bool {
        switch trigger {
        case .presentationDefault,
             .unassigned: return true
        case .mouseButton: return false
        case let .chord(chord):
            guard chord.sidedModifiers.isEmpty, chord.keyCode != UInt32(kVK_Escape) else { return false }
            if chord.modifiers != 0 { return true }
            switch Int(chord.keyCode) {
            case kVK_Tab,
                 kVK_Home,
                 kVK_End,
                 kVK_PageUp,
                 kVK_PageDown,
                 kVK_F1,
                 kVK_F2,
                 kVK_F3,
                 kVK_F4,
                 kVK_F5,
                 kVK_F6,
                 kVK_F7,
                 kVK_F8,
                 kVK_F9,
                 kVK_F10,
                 kVK_F11,
                 kVK_F12,
                 kVK_F13,
                 kVK_F14,
                 kVK_F15,
                 kVK_F16,
                 kVK_F17,
                 kVK_F18,
                 kVK_F19,
                 kVK_F20:
                return true
            case kVK_Space: return command == .paletteShortcut(.quickLook)
            default: return false
            }
        }
    }

    private static func resolvedChords(for row: HotkeyBinding, layout: [UInt16: UInt16]) -> [KeyBinding] {
        guard row.binding == .presentationDefault else {
            guard let chord = row.binding.chordBinding, isValidLocalTrigger(row.binding, for: row.command)
            else { return [] }
            return [chord]
        }
        guard let spec = ActionCatalog.spec(for: row.command) else { return [] }
        let primary = spec.defaultBinding
        let fallback = UInt16(primary.keyCode)
        var keyCodes = [fallback]
        if let letter = layoutLetter(for: row.command) {
            keyCodes = letterKeyCodes(letter, fallback: fallback, layout: layout)
        }
        switch row.command {
        case .paletteShortcut(.reveal):
            keyCodes += [UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter)]
        case .paletteShortcut(.alternate): keyCodes = [fallback, UInt16(kVK_ANSI_KeypadEnter)]
        case let .paletteShortcut(.mode(mode)):
            let digit = CommandPaletteMode.allCases.firstIndex(of: mode) ?? 0
            keyCodes = digitKeyCodes(digit, fallback: fallback, layout: layout)
        case let .paletteShortcut(.topHit(index)):
            keyCodes = digitKeyCodes(index, fallback: fallback, layout: layout)
        default: break
        }
        return keyCodes.map { KeyBinding(keyCode: UInt32($0), modifiers: primary.modifiers) }
    }

    private static func layoutLetter(for command: HotkeyCommand) -> Unicode.Scalar? {
        switch command {
        case .paletteShortcut(.nextResult): "n"
        case .paletteShortcut(.previousResult): "p"
        case .paletteShortcut(.togglePreview): "y"
        case .paletteShortcut(.reveal): "r"
        case .paletteShortcut(.applicationActions): "k"
        case .overviewShortcut(.closeSelection): "w"
        default: nil
        }
    }

    private static func letterKeyCodes(
        _ letter: Unicode.Scalar, fallback: UInt16, layout: [UInt16: UInt16]
    ) -> [UInt16] {
        let character = KeyboardLayoutKeyCode.letter(letter)
        var matches = layout.keys.filter { layout[$0] == character }.sorted()
        if layout[fallback].map({ $0 > 127 }) ?? true { matches.append(fallback) }
        return matches
    }

    private static let keypadDigits = [
        kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4, kVK_ANSI_Keypad5,
        kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9
    ]

    private static let modeDigitCodes = Set(
        ActionCatalog.digitCodes.prefix(CommandPaletteMode.allCases.count).map(UInt16.init)
            + keypadDigits.prefix(CommandPaletteMode.allCases.count).map(UInt16.init)
    )

    private static func digitKeyCodes(_ index: Int, fallback: UInt16, layout: [UInt16: UInt16]) -> [UInt16] {
        let keypad = UInt16(keypadDigits[index])
        let digit = KeyboardLayoutKeyCode.letter("1") + UInt16(index)
        let aliases = layout.keys.filter { !modeDigitCodes.contains($0) && layout[$0] == digit }.sorted()
        return [fallback, keypad] + aliases
    }
}
