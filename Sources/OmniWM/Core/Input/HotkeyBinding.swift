// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import Foundation

enum ModifierSide: Equatable, Hashable {
    case either
    case left
    case right
}

struct SidedModifiers: Equatable, Hashable {
    var left: UInt32
    var right: UInt32

    init(left: UInt32 = 0, right: UInt32 = 0) {
        self.left = left
        self.right = right
    }

    static let none = SidedModifiers()

    var isEmpty: Bool {
        left == 0 && right == 0
    }

    func side(for modifier: UInt32) -> ModifierSide {
        if left & modifier != 0 { return .left }
        if right & modifier != 0 { return .right }
        return .either
    }
}

struct KeyBinding: Equatable, Hashable {
    let keyCode: UInt32
    let modifiers: UInt32
    let sidedModifiers: SidedModifiers

    static let unassigned = KeyBinding(keyCode: UInt32.max, modifiers: 0)

    init(keyCode: UInt32, modifiers: UInt32, sidedModifiers: SidedModifiers = .none) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.sidedModifiers = sidedModifiers
    }

    var isUnassigned: Bool {
        keyCode == UInt32.max && modifiers == 0
    }

    var side: ModifierSide {
        if sidedModifiers.isEmpty { return .either }
        if sidedModifiers.left == modifiers, sidedModifiers.right == 0 { return .left }
        if sidedModifiers.right == modifiers, sidedModifiers.left == 0 { return .right }
        return .either
    }

    func settingSide(_ side: ModifierSide) -> KeyBinding {
        let sided: SidedModifiers
        switch side {
        case .either: sided = .none
        case .left: sided = SidedModifiers(left: modifiers)
        case .right: sided = SidedModifiers(right: modifiers)
        }
        return KeyBinding(keyCode: keyCode, modifiers: modifiers, sidedModifiers: sided)
    }

    var displayString: String {
        if isUnassigned {
            return "Unassigned"
        }
        return KeySymbolMapper.displayString(keyCode: keyCode, modifiers: modifiers, sides: sidedModifiers)
    }

    var humanReadableString: String {
        if isUnassigned {
            return "Unassigned"
        }
        return KeySymbolMapper.humanReadableString(keyCode: keyCode, modifiers: modifiers, sides: sidedModifiers)
    }

    func conflicts(with other: KeyBinding) -> Bool {
        guard !isUnassigned, !other.isUnassigned else { return false }
        guard keyCode == other.keyCode, modifiers == other.modifiers else { return false }
        var remaining = modifiers
        while remaining != 0 {
            let bit = remaining & (0 &- remaining)
            remaining &= remaining - 1
            let lhs = sidedModifiers.side(for: bit)
            let rhs = other.sidedModifiers.side(for: bit)
            if lhs != .either, rhs != .either, lhs != rhs { return false }
        }
        return true
    }
}

extension KeyBinding: Codable {
    private enum CodingKeys: String, CodingKey {
        case keyCode, modifiers, left, right
    }

    init(from decoder: Decoder) throws {
        if let container = try? decoder.singleValueContainer(),
           let string = try? container.decode(String.self),
           let binding = KeySymbolMapper.fromHumanReadable(string)
        {
            self = binding
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        keyCode = try container.decode(UInt32.self, forKey: .keyCode)
        modifiers = try container.decode(UInt32.self, forKey: .modifiers)
        sidedModifiers = SidedModifiers(
            left: try container.decodeIfPresent(UInt32.self, forKey: .left) ?? 0,
            right: try container.decodeIfPresent(UInt32.self, forKey: .right) ?? 0
        )
    }

    func encode(to encoder: Encoder) throws {
        if isUnassigned || KeySymbolMapper.keyName(keyCode) != "?" {
            var container = encoder.singleValueContainer()
            try container.encode(humanReadableString)
        } else {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(keyCode, forKey: .keyCode)
            try container.encode(modifiers, forKey: .modifiers)
            if sidedModifiers.left != 0 {
                try container.encode(sidedModifiers.left, forKey: .left)
            }
            if sidedModifiers.right != 0 {
                try container.encode(sidedModifiers.right, forKey: .right)
            }
        }
    }
}

struct HyperKeyModifiers: Equatable, Hashable, Sendable {
    static let allModifierFlags: [UInt32] = [
        UInt32(controlKey), UInt32(optionKey), UInt32(shiftKey), UInt32(cmdKey)
    ]
    static let minimumModifierCount = 2
    static let `default` = HyperKeyModifiers(
        uncheckedCarbonMask: UInt32(controlKey | optionKey | shiftKey | cmdKey)
    )

    let carbonMask: UInt32

    private init(uncheckedCarbonMask: UInt32) {
        carbonMask = uncheckedCarbonMask
    }

    init?(carbonMask: UInt32) {
        let allowedMask = Self.allModifierFlags.reduce(UInt32(0)) { $0 | $1 }
        guard carbonMask & ~allowedMask == 0,
              Self.modifierCount(of: carbonMask) >= Self.minimumModifierCount
        else { return nil }
        self.carbonMask = carbonMask
    }

    var modifierCount: Int {
        Self.modifierCount(of: carbonMask)
    }

    func contains(_ flag: UInt32) -> Bool {
        carbonMask & flag != 0
    }

    func setting(_ flag: UInt32, included: Bool) -> HyperKeyModifiers? {
        HyperKeyModifiers(carbonMask: included ? carbonMask | flag : carbonMask & ~flag)
    }

    var humanReadableString: String {
        KeySymbolMapper.literalModifierNames(carbonMask).joined(separator: "+")
    }

    var symbolsString: String {
        KeySymbolMapper.literalModifierSymbols(carbonMask)
    }

    static func fromHumanReadable(_ string: String) -> HyperKeyModifiers? {
        var mask: UInt32 = 0
        for part in string.components(separatedBy: "+") {
            let name = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, let flag = KeySymbolMapper.baseModifierFlag(named: name) else { return nil }
            mask |= flag
        }
        return HyperKeyModifiers(carbonMask: mask)
    }

    private static func modifierCount(of mask: UInt32) -> Int {
        allModifierFlags.count { mask & $0 != 0 }
    }
}

extension HyperKeyModifiers: Codable {
    init(from decoder: Decoder) throws {
        if let container = try? decoder.singleValueContainer(),
           let string = try? container.decode(String.self),
           let modifiers = HyperKeyModifiers.fromHumanReadable(string)
        {
            self = modifiers
            return
        }
        throw DecodingError.dataCorrupted(
            .init(codingPath: decoder.codingPath, debugDescription: "Invalid Hyper key modifiers")
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(humanReadableString)
    }
}

enum HotkeyTrigger: Equatable, Hashable {
    case unassigned
    case presentationDefault
    case chord(KeyBinding)
    case mouseButton(MouseButtonBinding)

    var isUnassigned: Bool {
        switch self {
        case .unassigned:
            return true
        case let .chord(binding):
            return binding.isUnassigned
        case .mouseButton,
             .presentationDefault:
            return false
        }
    }

    var displayString: String {
        switch self {
        case .unassigned:
            return "Unassigned"
        case .presentationDefault:
            return "Default"
        case let .chord(binding):
            return binding.displayString
        case let .mouseButton(binding):
            return binding.displayString
        }
    }

    var humanReadableString: String {
        switch self {
        case .unassigned:
            return "Unassigned"
        case .presentationDefault:
            return "Default"
        case let .chord(binding):
            return binding.humanReadableString
        case let .mouseButton(binding):
            return binding.humanReadableString
        }
    }

    var chordBinding: KeyBinding? {
        guard case let .chord(binding) = self, !binding.isUnassigned else { return nil }
        return binding
    }

    var mouseButtonBinding: MouseButtonBinding? {
        guard case let .mouseButton(binding) = self else { return nil }
        return binding
    }

    func conflicts(with other: HotkeyTrigger) -> Bool {
        guard !isUnassigned, !other.isUnassigned else { return false }
        switch (self, other) {
        case let (.chord(lhs), .chord(rhs)):
            return lhs.conflicts(with: rhs)
        case let (.mouseButton(lhs), .mouseButton(rhs)):
            return lhs == rhs
        default:
            return false
        }
    }

    static func fromHumanReadable(_ string: String) -> HotkeyTrigger? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "Unassigned" { return .unassigned }
        if trimmed == "Default" { return .presentationDefault }
        if let binding = KeySymbolMapper.fromHumanReadable(trimmed) {
            return binding.isUnassigned ? .unassigned : .chord(binding)
        }
        return MouseButtonBinding.fromHumanReadable(trimmed).map(HotkeyTrigger.mouseButton)
    }
}

extension HotkeyTrigger: Codable {
    init(from decoder: Decoder) throws {
        if let container = try? decoder.singleValueContainer(),
           let string = try? container.decode(String.self),
           let trigger = HotkeyTrigger.fromHumanReadable(string)
        {
            self = trigger
            return
        }
        let binding = try KeyBinding(from: decoder)
        self = binding.isUnassigned ? .unassigned : .chord(binding)
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .unassigned,
             .presentationDefault,
             .mouseButton:
            var container = encoder.singleValueContainer()
            try container.encode(humanReadableString)
        case let .chord(binding):
            try binding.encode(to: encoder)
        }
    }
}

struct HotkeyBinding: Codable, Equatable, Identifiable {
    let id: String
    let command: HotkeyCommand
    var binding: HotkeyTrigger
    var modeKey: KeyBinding?
    let repeatWhileHeld: Bool
    let onRelease: Bool

    var category: HotkeyCategory {
        ActionCatalog.category(for: id) ?? .focus
    }

    init(id: String, command: HotkeyCommand, binding: KeyBinding) {
        self.init(id: id, command: command, trigger: binding.isUnassigned ? .unassigned : .chord(binding))
    }

    init(
        id: String, command: HotkeyCommand, trigger: HotkeyTrigger,
        modeKey: KeyBinding? = nil, repeatWhileHeld: Bool = false, onRelease: Bool = false
    ) {
        self.id = id
        self.command = command
        binding = HotkeyBindingRegistry.canonicalizeTrigger(trigger)
        self.modeKey = HotkeyBindingRegistry.canonicalizeModeKey(modeKey)
        self.repeatWhileHeld = repeatWhileHeld
        self.onRelease = onRelease
    }
}

extension HotkeyBinding {
    private enum CodingKeys: String, CodingKey {
        case id, binding, modeKey
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        let trigger = try container.decodeIfPresent(HotkeyTrigger.self, forKey: .binding) ?? .unassigned
        guard let command = HotkeyBindingRegistry.command(for: id) else {
            throw DecodingError.dataCorruptedError(
                forKey: .id,
                in: container,
                debugDescription: "Unknown hotkey binding id: \(id)"
            )
        }
        let modeKey = try container.decodeIfPresent(KeyBinding.self, forKey: .modeKey)
        try HotkeyBindingRegistry.validateSavedTrigger(trigger, modeKey: modeKey, command: command, id: id)
        self = HotkeyBinding(id: id, command: command, trigger: trigger, modeKey: modeKey)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(binding, forKey: .binding)
        try container.encodeIfPresent(modeKey, forKey: .modeKey)
    }
}

struct PersistedHotkeyBinding: Codable, Equatable {
    let id: String
    let binding: HotkeyTrigger
    let modeKey: KeyBinding?

    private enum CodingKeys: String, CodingKey {
        case id, binding, modeKey
    }

    init(id: String, binding: KeyBinding) {
        self.init(id: id, trigger: binding.isUnassigned ? .unassigned : .chord(binding))
    }

    init(id: String, trigger: HotkeyTrigger, modeKey: KeyBinding? = nil) {
        self.id = id
        binding = HotkeyBindingRegistry.canonicalizeTrigger(trigger)
        self.modeKey = HotkeyBindingRegistry.canonicalizeModeKey(modeKey)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        binding = try container.decodeIfPresent(HotkeyTrigger.self, forKey: .binding) ?? .unassigned
        modeKey = try HotkeyBindingRegistry.canonicalizeModeKey(
            container.decodeIfPresent(KeyBinding.self, forKey: .modeKey)
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(binding, forKey: .binding)
        try container.encodeIfPresent(modeKey, forKey: .modeKey)
    }
}

enum HotkeyBindingResolutionError: LocalizedError, Equatable {
    case unknownActionID(String)
    case unassignableActionID(String)
    case duplicateActionID(String)
    case invalidPresentationShortcut(String)

    var errorDescription: String? {
        switch self {
        case let .unknownActionID(id):
            "hotkeys: \(id) is not an action in this build."
        case let .unassignableActionID(id):
            "hotkeys: \(id) cannot be assigned as a hotkey."
        case let .duplicateActionID(id):
            "hotkeys: \(id) is listed more than once."
        case let .invalidPresentationShortcut(id):
            "hotkeys: \(id) uses a binding this action does not support."
        }
    }
}

enum HotkeyCategory: String, CaseIterable {
    case workspace = "Workspace"
    case focus = "Focus"
    case move = "Move Window"
    case monitor = "Monitor"
    case layout = "Layout"
    case column = "Container and Column"
    case script = "Script Commands"
    case commandPalette = "Command Palette"
    case overview = "Overview"

    var localizedDisplayName: String {
        Self.localizedNames[self] ?? rawValue
    }

    private static let localizedNames: [HotkeyCategory: String] = [
        .workspace: String(localized: LocalizedStringResource(
            "command.category.workspace", defaultValue: "Workspace", table: "Commands",
            bundle: .omniWM
        )),
        .focus: String(localized: LocalizedStringResource(
            "command.category.focus", defaultValue: "Focus", table: "Commands", bundle: .omniWM
        )),
        .move: String(localized: LocalizedStringResource(
            "command.category.move", defaultValue: "Move Window", table: "Commands",
            bundle: .omniWM
        )),
        .monitor: String(localized: LocalizedStringResource(
            "command.category.monitor", defaultValue: "Monitor", table: "Commands",
            bundle: .omniWM
        )),
        .layout: String(localized: LocalizedStringResource(
            "command.category.layout", defaultValue: "Layout", table: "Commands",
            bundle: .omniWM
        )),
        .column: String(localized: LocalizedStringResource(
            "command.category.column", defaultValue: "Container and Column", table: "Commands",
            bundle: .omniWM
        )),
        .script: String(localized: "Script Commands"),
        .commandPalette: String(localized: "Command Palette"),
        .overview: String(localized: "Overview")
    ]
}

extension KeyBinding: SettingsWireVariants {
    static var settingsWireVariants: [SettingsWireVariant] {
        [.sample(.string(unassigned.humanReadableString)), .sample(.record([:]))]
    }
}

extension HotkeyTrigger: SettingsWireVariants {
    static var settingsWireVariants: [SettingsWireVariant] {
        KeyBinding.settingsWireVariants
    }
}
