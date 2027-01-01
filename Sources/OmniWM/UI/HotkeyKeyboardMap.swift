// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import SwiftUI

struct HotkeyKeyboardLayer {
    static let rows: [[UInt32]] = [
        ActionCatalog.digitCodes + [UInt32(kVK_ANSI_0)],
        [
            kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_E, kVK_ANSI_R, kVK_ANSI_T,
            kVK_ANSI_Y, kVK_ANSI_U, kVK_ANSI_I, kVK_ANSI_O, kVK_ANSI_P
        ].map { UInt32($0) },
        [
            kVK_ANSI_A, kVK_ANSI_S, kVK_ANSI_D, kVK_ANSI_F, kVK_ANSI_G,
            kVK_ANSI_H, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_Semicolon
        ].map { UInt32($0) },
        [
            kVK_ANSI_Z, kVK_ANSI_X, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_B,
            kVK_ANSI_N, kVK_ANSI_M, kVK_ANSI_Comma, kVK_ANSI_Period, kVK_ANSI_Slash
        ].map { UInt32($0) },
        [
            kVK_Escape, kVK_Tab, kVK_Space, kVK_Return, kVK_Delete,
            kVK_LeftArrow, kVK_UpArrow, kVK_DownArrow, kVK_RightArrow
        ].map { UInt32($0) }
    ]

    private static let keyCodes = Set(rows.joined())
    let modifiers: UInt32
    private(set) var commands: [UInt32: [HotkeyBinding]] = [:]
    private(set) var otherKeys: [UInt32] = []
    private(set) var count = 0

    init(bindings: [HotkeyBinding], modifiers: UInt32) {
        self.modifiers = modifiers
        for row in bindings {
            guard let chord = row.binding.chordBinding, chord.modifiers == modifiers,
                  !row.command.isPresentationLocal
            else { continue }
            let code = chord.keyCode
            if !Self.keyCodes.contains(code), commands[code] == nil { otherKeys.append(code) }
            commands[code, default: []].append(row)
            count += 1
        }
    }

    static func symbol(for code: UInt32, layout: [UInt16: UInt16]) -> String {
        if code == UInt32(kVK_Space) { return "␣" }
        let fallback = KeySymbolMapper.keySymbol(code)
        guard fallback.count == 1, let key = UInt16(exactly: code), let value = layout[key],
              let scalar = Unicode.Scalar(value), !CharacterSet.controlCharacters.contains(scalar),
              !CharacterSet.whitespaces.contains(scalar), scalar.properties.generalCategory != .privateUse
        else { return fallback }
        return String(scalar).uppercased()
    }

    static func description(for row: HotkeyBinding, symbol: String) -> String {
        guard let chord = row.binding.chordBinding else { return row.command.displayName }
        let modifiers = KeySymbolMapper.modifierSymbols(chord.modifiers, sides: chord.sidedModifiers)
        return "\(modifiers)\(symbol)   \(row.command.displayName)"
    }

    static func label(for command: HotkeyCommand) -> String {
        switch command {
        case let .workspace(.switchTo(index)): "Go \(index + 1)"
        case let .workspace(.moveTo(index)): "To \(index + 1)"
        case let .focus(direction): direction.displayName
        case .focusNavigation(.previous): "Previous"
        case .focusNavigation(.columnFirst): "First"
        case .focusNavigation(.columnLast): "Last"
        case let .focusNavigation(.column(index)): "Focus \(index + 1)"
        case let .move(direction): "Move \(direction.displayName)"
        case let .moveColumn(direction): "Swap \(direction.displayName)"
        case .sizing(.cycleSizeForward): "Next size"
        case .sizing(.cycleSizeBackward): "Prev size"
        case let .sizing(.resizeContainerPrimarySpan(grow)): grow ? "Larger" : "Smaller"
        case let .sizing(.resizeWindowSecondarySpan(grow)): grow ? "More" : "Less"
        case .sizing(.toggleContainerFullPrimarySpan): "Full size"
        case .sizing(.expandContainerToAvailablePrimarySpan): "Fill"
        case .sizing(.resetWindowSecondarySpan): "Reset"
        case .sizing(.balanceSizes): "Balance"
        case .column(.toggleTabbed): "Tabs"
        case .workspace(.toggleLayout): "Layout"
        case .windowState(.toggleFloating): "Float"
        case .toggleFloatingFocus: "Floating"
        case .windowState(.close): "Close"
        case .fullscreen(.managed): "Full"
        case .fullscreen(.native): "Native"
        case .presentation(.overview): "Overview"
        case .presentation(.quakeTerminal): "Terminal"
        case .openCommandPalette: "Palette"
        case .openMenuAnywhere: "Menu"
        default: command.displayName
        }
    }
}

struct HotkeyKeyboardMap: View {
    let bindings: [HotkeyBinding]
    let selected: String?
    let choose: (String) -> Void

    @Environment(SettingsStore.self) private var settings: SettingsStore?
    @State private var layer = HotkeyKeyboardLayer(bindings: [], modifiers: UInt32(optionKey))
    @State private var layout: [UInt16: UInt16] = [:]
    @State private var observer: KeyboardLayoutObserver?

    var body: some View {
        VStack(spacing: 5) {
            modifierButtons.padding(.bottom, 8)
            ForEach(HotkeyKeyboardLayer.rows.indices, id: \.self) { index in
                HStack(spacing: 4) {
                    ForEach(HotkeyKeyboardLayer.rows[index], id: \.self) { code in
                        key(code)
                    }
                }
            }
            if !layer.otherKeys.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 4)], spacing: 5) {
                    ForEach(layer.otherKeys, id: \.self) { code in key(code) }
                }
            }
            if layer.commands.isEmpty {
                Text("No global shortcuts use these modifiers.").foregroundStyle(.secondary).padding(.top, 12)
            }
        }
        .onChange(of: bindings, initial: true) { _, bindings in
            layer = HotkeyKeyboardLayer(bindings: bindings, modifiers: layer.modifiers)
        }
        .onAppear {
            let observer = KeyboardLayoutObserver()
            observer.observe { [layout = $layout] in
                layout.wrappedValue = KeyboardLayoutKeyCode.charactersByKeyCode()
            }
            self.observer = observer
            layout = KeyboardLayoutKeyCode.charactersByKeyCode()
        }
        .onDisappear {
            observer?.observe(nil)
            observer = nil
        }
    }

    private var modifierButtons: some View {
        let hyper = settings?.hyperKeyModifiers.carbonMask ?? KeySymbolMapper.hyperModifiers
        return HStack(spacing: 5) {
            ForEach(HyperKeyModifiers.allModifierFlags, id: \.self) { flag in
                Button {
                    layer = HotkeyKeyboardLayer(bindings: bindings, modifiers: layer.modifiers ^ flag)
                } label: {
                    SettingsChip(title: KeySymbolMapper.modifierSymbols(flag), isSelected: layer.modifiers & flag != 0)
                }
                .help(KeySymbolMapper.modifierNames(flag))
            }
            Button {
                layer = HotkeyKeyboardLayer(bindings: bindings, modifiers: layer.modifiers == hyper ? 0 : hyper)
            } label: {
                SettingsChip(title: "Hyper", isSelected: layer.modifiers == hyper)
            }
            .help(KeySymbolMapper.literalModifierSymbols(hyper))
            Spacer(minLength: 4)
            Text("\(layer.count) global").font(.callout).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func key(_ code: UInt32) -> some View {
        let rows = layer.commands[code] ?? []
        let symbol = HotkeyKeyboardLayer.symbol(for: code, layout: layout)
        if rows.count > 1 {
            Menu {
                ForEach(rows) { row in
                    Button(HotkeyKeyboardLayer.description(for: row, symbol: symbol)) { choose(row.id) }
                }
            } label: {
                keycap(symbol, text: "\(rows.count) ▾", active: rows.contains { $0.id == selected })
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
        } else if let row = rows.first {
            Button { choose(row.id) } label: {
                keycap(symbol, text: HotkeyKeyboardLayer.label(for: row.command), active: row.id == selected)
            }
            .buttonStyle(.plain)
            .help(HotkeyKeyboardLayer.description(for: row, symbol: symbol))
        } else {
            keycap(symbol, text: nil, active: false)
        }
    }

    private func keycap(_ symbol: String, text: String?, active: Bool) -> some View {
        let tint = SettingsTint.orange.color
        let shape = RoundedRectangle(cornerRadius: 8)
        return shape
            .fill(text == nil ? Color.primary.opacity(0.055) : tint.opacity(active ? 0.29 : 0.15))
            .frame(height: 49)
            .overlay {
                VStack(spacing: 2) {
                    Text(symbol).font(.system(size: 15, weight: .semibold))
                    if let text {
                        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(tint)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .padding(.horizontal, 2)
            }
            .overlay { shape.strokeBorder(active ? tint : Color.primary.opacity(0.095), lineWidth: active ? 2 : 1) }
            .contentShape(.rect)
    }
}
