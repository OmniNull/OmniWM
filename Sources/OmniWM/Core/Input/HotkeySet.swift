// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon

struct HotkeySet: Codable, Equatable {
    enum Directions: String, Codable, CaseIterable {
        case arrows, vim
    }

    enum Hold: String, Codable, CaseIterable {
        case controlOption = "Control+Option"
        case option = "Option"

        var modifiers: UInt32 {
            UInt32(self == .option ? optionKey : controlKey | optionKey)
        }
    }

    private struct Key {
        let code: Int
        var added = 0
    }

    var directions = Directions.arrows
    var hold = Hold.controlOption
    var letters: KeyboardLetters?

    private static let arrows = keys(.arrows)
    private static let vim = keys(.vim)

    private static func keys(_ directions: Directions) -> [String: Key] {
        var keys = [
            "workspaceBackAndForth": Key(code: kVK_Tab),
            "resizeContainerPrimarySpan.shrink": Key(code: kVK_ANSI_Minus),
            "resizeContainerPrimarySpan.grow": Key(code: kVK_ANSI_Equal),
            "cycleSizeForward": Key(code: kVK_ANSI_S),
            "cycleSizeBackward": Key(code: kVK_ANSI_S, added: shiftKey),
            "balanceSizes": Key(code: kVK_ANSI_B),
            "toggleColumnTabbed": Key(code: kVK_ANSI_W),
            "toggleWorkspaceLayout": Key(code: kVK_ANSI_W, added: shiftKey),
            "toggleFullscreen": Key(code: kVK_Return),
            "toggleContainerFullPrimarySpan": Key(code: kVK_Return, added: shiftKey),
            "toggleFocusedWindowFloating": Key(code: kVK_ANSI_F),
            "toggleFloatingFocus": Key(code: kVK_ANSI_F, added: shiftKey),
            "openCommandPalette": Key(code: kVK_ANSI_P),
            "toggleQuakeTerminal": Key(code: kVK_ANSI_T),
            "toggleOverview": Key(code: kVK_ANSI_O),
            "openMenuAnywhere": Key(code: kVK_ANSI_M),
            "undo": Key(code: kVK_ANSI_Z),
            "redo": Key(code: kVK_ANSI_Z, added: shiftKey)
        ]
        let codes = directions == .arrows ? [kVK_LeftArrow, kVK_DownArrow, kVK_UpArrow, kVK_RightArrow]
            : [kVK_ANSI_H, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L]
        for (direction, code) in zip(["left", "down", "up", "right"], codes) {
            keys["focus.\(direction)"] = Key(code: code)
            keys["move.\(direction)"] = Key(code: code, added: shiftKey)
            keys["moveColumn.\(direction)"] = Key(code: code, added: cmdKey)
        }
        for (index, code) in ActionCatalog.digitCodes.enumerated() {
            keys["switchWorkspace.\(index)"] = Key(code: Int(code))
            keys["moveToWorkspace.\(index)"] = Key(code: Int(code), added: shiftKey)
        }
        return keys
    }

    func printed(on legends: KeyboardLegends) -> HotkeySet {
        HotkeySet(directions: directions, hold: hold, letters: legends.letters)
    }

    func trigger(for id: String) -> HotkeyTrigger {
        guard let key = (directions == .arrows ? Self.arrows : Self.vim)[id] else { return .unassigned }
        let code = UInt32(key.code)
        let held = key.added == cmdKey ? Hold.controlOption : hold
        return .chord(KeyBinding(
            keyCode: letters?.code(ofLetterAt: code) ?? code,
            modifiers: held.modifiers | UInt32(key.added)
        ))
    }
}

extension HotkeySet {
    private static let typed: ClosedRange<UInt16> = 0x21 ... 0x7E

    func lostSigns(
        characters: (UInt32) -> [UInt16: UInt16] = { KeyboardLayoutKeyCode.charactersByKeyCode(modifiers: $0) }
    ) -> [String] {
        guard hold == .option else { return [] }
        let chords = HotkeyBindingRegistry.defaults().compactMap { trigger(for: $0.id).chordBinding }
        let taken = Dictionary(grouping: chords, by: \.modifiers).mapValues { Set($0.map { UInt16($0.keyCode) }) }
        var stays = Set(characters(0).values).union(characters(UInt32(shiftKey)).values)
        var lost: [UInt16] = []
        for (modifiers, keys) in taken {
            for (key, character) in characters(modifiers) {
                if keys.contains(key) { lost.append(character) } else { stays.insert(character) }
            }
        }
        return Set(lost).subtracting(stays).filter(Self.typed.contains).sorted()
            .compactMap { Unicode.Scalar($0).map(String.init) }
    }
}

extension SettingsExport {
    mutating func use(_ set: HotkeySet) {
        guard hotkeySet != set else { return }
        hotkeyBindings = HotkeySetChange(hotkeyBindings, from: hotkeySet, to: set).changed
        hotkeySet = set
    }
}

struct HotkeySetChange {
    struct Row: Identifiable {
        let command: HotkeyBinding
        let next: HotkeyTrigger
        var isOwn = false
        var isBlocked = false

        var id: String {
            command.id
        }

        var changes: Bool {
            command.binding != next
        }
    }

    let set: HotkeySet
    let rows: [Row]
    private let bindings: [HotkeyBinding]

    init(_ bindings: [HotkeyBinding], from old: HotkeySet?, to set: HotkeySet) {
        let globals = bindings.filter { !$0.command.isPresentationLocal }
        let own = globals.map { $0.binding != HotkeyBindingRegistry.defaultBinding(for: $0.id, in: old)?.binding }
        let wanted = zip(globals, own).map { row, isOwn in
            isOwn ? row.binding : HotkeyBindingRegistry.defaultBinding(for: row.id, in: set)?.binding ?? .unassigned
        }
        let fixed = zip(globals, own).compactMap { row, isOwn in isOwn ? row.binding : nil }
        self.set = set
        self.bindings = bindings
        rows = globals.indices.map { index in
            let row = globals[index], isOwn = own[index]
            guard !isOwn, fixed.contains(where: { $0.conflicts(with: wanted[index]) })
            else { return Row(command: row, next: wanted[index], isOwn: isOwn) }
            let isFree = !wanted.contains { $0.conflicts(with: row.binding) }
            return Row(command: row, next: isFree ? row.binding : .unassigned, isBlocked: true)
        }
    }

    var changed: [HotkeyBinding] {
        let next = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.next) })
        return bindings.map { row in
            guard let trigger = next[row.id] else { return row }
            return HotkeyBinding(id: row.id, command: row.command, trigger: trigger, modeKey: row.modeKey)
        }
    }
}
