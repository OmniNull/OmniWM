// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon

@MainActor
struct WelcomeDesk {
    static let gaps = [0, 4, 8, 12, 16, 24, 32]
    static let widths = [50, 60, 67, 80]
    static let colors = [
        BorderChoice("cyan", light: 0x00859E, dark: 0x40E0FF), BorderChoice("blue", light: 0x0A66E6, dark: 0x4D99FF),
        BorderChoice("purple", light: 0x7340D9, dark: 0xB38CFF), BorderChoice("pink", light: 0xD91A80, dark: 0xFF6BB8),
        BorderChoice("orange", light: 0xD96100, dark: 0xFF9E40), BorderChoice("green", light: 0x008045, dark: 0x59DB80),
        BorderChoice("white", light: 0x595E6B, dark: 0xFFFFFF)
    ]

    struct BorderChoice {
        let name: String
        let light: SettingsColor
        let dark: SettingsColor

        init(_ name: String, light: UInt32, dark: UInt32) {
            self.name = name
            self.light = .hex(light)
            self.dark = .hex(dark)
        }
    }

    let setup: WelcomeSetup
    let display: WelcomeDisplay
    let adjust: @MainActor (WelcomeStep) -> Void

    private var settings: SettingsStore {
        setup.settings
    }

    private var isScrolling: Bool {
        display.isScrolling
    }

    var sentences: [[WelcomePiece]] {
        let start = isScrolling ? "Windows stand in" : "Windows"
        let first: [WelcomePiece] = if display.isOneOfSeveral {
            [
                .words(start), .word(layout, "."), .words("On \(display.monitor.name) they’re"), .word(gap, ""),
                .words("points apart, and one on its own"), .word(width, ".")
            ]
        } else {
            [
                .words(start), .word(layout, ","), .word(gap, ""), .words("points apart. One on its own"),
                .word(width, ".")
            ]
        }
        let overview: [[WelcomePiece]] = display.shortcut(for: .presentation(.overview))
            .map { [[.words("See all of them at once with \($0).")]] } ?? []
        return [
            first,
            [.words("The one you’re in has"), .word(border, "."), .words("Everything moves"), .word(motion, ".")],
            [.words("You go from window to window with"), .word(keys, ","), .words("and"), .word(bar, ".")]
        ] + overview
    }

    private func word(_ id: String, _ text: String, _ choices: [WelcomeWord.Choice]) -> WelcomeWord {
        WelcomeWord(id: id, text: text, choices: choices)
    }

    private func choice(
        _ title: String, isOn: Bool, swatch: SettingsColor? = nil, _ change: @escaping (inout SettingsExport) -> Void
    ) -> WelcomeWord.Choice {
        .init(title: title, isOn: isOn, swatch: swatch) { setup.adjust(change) }
    }

    private var layout: WelcomeWord {
        word("layout", isScrolling ? "columns you scroll through" : "share the display", [
            choice("They share the display", isOn: !isScrolling, setLayout(.dwindle)),
            choice("Columns you scroll through", isOn: isScrolling, setLayout(.niri))
        ])
    }

    private func choiceHere(
        _ title: String, isOn: Bool, _ change: @escaping @MainActor () -> Void
    ) -> WelcomeWord.Choice {
        .init(title: title, isOn: isOn) { setup.write(change) }
    }

    private func setLayout(_ layout: LayoutType) -> (inout SettingsExport) -> Void {
        let current = display.workspaceId.flatMap(display.controller.workspaceManager.descriptor)?.name
        return { settings in
            WelcomePreset.setLayout(layout, in: &settings)
            for index in settings.workspaceConfigurations.indices
                where settings.workspaceConfigurations[index].name == current
            {
                settings.workspaceConfigurations[index].layoutType = .defaultLayout
            }
        }
    }

    private var gap: WelcomeWord {
        let size = Int(display.gap.rounded())
        let choices = (Self.gaps + (Self.gaps.contains(size) ? [] : [size])).sorted().map { value in
            choiceHere("\(value) points", isOn: value == size) { display.gap = Double(value) }
        }
        return WelcomeWord(id: "gap", text: String(size), choices: choices) { adjust(.gap) }
    }

    private var width: WelcomeWord {
        let fit = display.fit
        let title = switch fit.mode {
        case .fill: "fills the screen"
        case .widthPercent: "is \(fit.widthPercent) % wide"
        case .custom: "keeps a size"
        case .containerPrimarySpan: "stays a column"
        }
        let known = fit.mode != .widthPercent || Self.widths.contains(fit.widthPercent)
        let fill = choiceHere("Fills the screen", isOn: fit.mode == .fill) {
            display.setFit(SingleWindowFit(mode: .fill))
        }
        let shares = (Self.widths + (known ? [] : [fit.widthPercent])).sorted().map { percent in
            choiceHere("\(percent) % wide", isOn: fit.mode == .widthPercent && fit.widthPercent == percent) {
                display.setFit(SingleWindowFit(mode: .widthPercent, widthPercent: percent))
            }
        }
        return WelcomeWord(id: "width", text: title, choices: [fill] + shares) { adjust(.width) }
    }

    private var border: WelcomeWord {
        let borders = settings.borders
        let known = Self.colors.first { $0.light == borders.color && $0.dark == borders.darkColor }
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let color = isDark ? borders.darkColor ?? borders.color : borders.color
        let title = borders.enabled ? "\(color.name.withArticle) border" : "no border"
        return word("border", title, Self.colors.map { color in
            choice(
                color.name.capitalized, isOn: borders.enabled && known?.name == color.name,
                swatch: isDark ? color.dark : color.light
            ) {
                $0.borders.enabled = true
                $0.borders.color = color.light
                $0.borders.darkColor = color.dark
                $0.borders.gradient = nil
            }
        } + [choice("No border", isOn: !borders.enabled) { $0.borders.enabled = false }])
    }

    private var motion: WelcomeWord {
        let moves = settings.animationsEnabled
        return word("motion", moves ? "smoothly" : "at once", [
            choice("Smoothly", isOn: moves) { $0.animationsEnabled = true },
            choice("At once", isOn: !moves) { $0.animationsEnabled = false }
        ])
    }

    private var bar: WelcomeWord {
        let shows = settings.workspaceBar.enabled
        return word("bar", shows ? "OmniWM’s bar shows where you are" : "the macOS menu bar stays", [
            choice("OmniWM’s bar", isOn: shows) { $0.workspaceBar.enabled = true },
            choice("The macOS menu bar", isOn: !shows) { $0.workspaceBar.enabled = false }
        ])
    }

    private var keys: WelcomeWord {
        let set = settings.hotkeysEnabled ? WelcomeKeys.current(in: settings.hotkeyBindings) : .none
        return word("keys", set.title, [WelcomeKeys.arrows, .letters].map { keys in
            choice(keys.name, isOn: set == keys) { keys.apply(to: &$0) }
        })
    }
}

extension String {
    fileprivate var withArticle: String {
        (first.map { "aeiou".contains($0) } == true ? "an " : "a ") + self
    }
}

extension SettingsColor {
    var name: String {
        let color = NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        guard color.saturationComponent > 0.2, color.brightnessComponent > 0.15 else {
            return color.brightnessComponent > 0.85 ? "white" : color.brightnessComponent < 0.25 ? "black" : "gray"
        }
        return switch color.hueComponent * 360 {
        case ..<14: "red"
        case ..<42: "orange"
        case ..<68: "yellow"
        case ..<165: "green"
        case ..<196: "cyan"
        case ..<248: "blue"
        case ..<288: "purple"
        case ..<345: "pink"
        default: "red"
        }
    }
}

enum WelcomeKeys: Equatable {
    case arrows, letters, own, none

    var name: String {
        switch self {
        case .arrows: "Option and the arrow keys"
        case .letters: "Option and H, J, K, L"
        case .own: "Your own shortcuts"
        case .none: "Clicks only"
        }
    }

    private static let focus: [(id: String, arrow: Int)] = [
        ("focus.left", kVK_LeftArrow), ("focus.right", kVK_RightArrow), ("focus.up", kVK_UpArrow),
        ("focus.down", kVK_DownArrow)
    ]

    private func trigger(for row: (id: String, arrow: Int)) -> HotkeyTrigger? {
        switch self {
        case .arrows: .chord(KeyBinding(keyCode: UInt32(row.arrow), modifiers: UInt32(optionKey)))
        case .letters: WelcomePreset.tilingShortcuts[row.id]
        case .own,
             .none: nil
        }
    }

    static func current(in bindings: [HotkeyBinding]) -> WelcomeKeys {
        func binding(_ id: String) -> HotkeyTrigger {
            bindings.first { $0.id == id }?.binding ?? .unassigned
        }
        if focus.allSatisfy({ binding($0.id).isUnassigned }) { return .none }
        return [.arrows, .letters].first { keys in
            focus.allSatisfy { binding($0.id) == keys.trigger(for: $0) }
        } ?? .own
    }

    var title: String {
        switch self {
        case .arrows: "Option and the arrows"
        case .letters: "Option and H, J, K, L"
        case .own: "your own shortcuts"
        case .none: "a click"
        }
    }

    func apply(to settings: inout SettingsExport) {
        settings.hotkeysEnabled = true
        for row in Self.focus {
            guard let trigger = trigger(for: row),
                  let index = settings.hotkeyBindings.firstIndex(where: { $0.id == row.id }),
                  !settings.hotkeyBindings.contains(where: { other in
                      !Self.focus.contains { $0.id == other.id } && other.binding.conflicts(with: trigger)
                  })
            else { continue }
            settings.hotkeyBindings[index].binding = trigger
        }
    }
}
