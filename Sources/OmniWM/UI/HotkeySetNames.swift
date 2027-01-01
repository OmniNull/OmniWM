// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension HotkeySet.Directions {
    var title: String {
        switch self {
        case .arrows: "Arrow keys"
        case .vim: "Vim keys"
        }
    }

    var keys: String {
        switch self {
        case .arrows: "← ↓ ↑ →"
        case .vim: "H J K L"
        }
    }
}

extension HotkeySet.Hold {
    var title: String {
        switch self {
        case .controlOption: "Control + Option"
        case .option: "Option"
        }
    }
}

extension HotkeySet {
    static func steering(_ bindings: [HotkeyBinding], letters: KeyboardLetters?) -> HotkeySet? {
        let all = Directions.allCases.flatMap { directions in
            Hold.allCases.map { HotkeySet(directions: directions, hold: $0, letters: letters) }
        }
        return all.first { set in
            [Direction.left, .down, .up, .right].allSatisfy { direction in
                bindings.first { $0.command == .focus(direction) }.map { $0.binding == set.trigger(for: $0.id) } == true
            }
        }
    }

    var words: String {
        hold.title + (directions == .arrows ? " and the arrow keys" : " and H, J, K, L")
    }

    var price: String? {
        guard hold == .option else { return nil }
        let signs = printed(on: .now).lostSigns()
        let typing = signs.isEmpty ? "Signs you type with Option, like ß and –, don’t work then."
            : "You can’t type \(signs.formatted(.list(type: .and))) then."
        switch directions {
        case .arrows: return typing + " Option + arrow doesn’t jump from word to word in text."
        case .vim: return "As in AeroSpace, Rift and Dinky. " + typing
        }
    }
}

struct KeyboardLegendsReader<Content: View>: View {
    @State private var observer = KeyboardLayoutObserver()
    @State private var legends = KeyboardLegends.now
    @ViewBuilder let content: (KeyboardLegends) -> Content

    var body: some View {
        content(legends)
            .id(legends)
            .background {
                Color.clear
                    .onAppear {
                        follow()
                        observer.observe(follow)
                    }
                    .onDisappear { observer.observe(nil) }
            }
    }

    private func follow() {
        KeyboardLegends.followCurrentLayout()
        legends = .now
    }
}

struct HotkeySetPicker: View {
    @Binding var set: HotkeySet?

    var body: some View {
        Picker("Shortcut set", selection: Binding(get: { set?.directions }, set: { next in
            guard let next else { return }
            set = HotkeySet(directions: next, hold: set?.hold ?? .controlOption)
        })) {
            ForEach(HotkeySet.Directions.allCases, id: \.self) { directions in
                Text("\(directions.title)   \(directions.keys)").tag(Optional(directions))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .buttonSizing(.flexible)
        .controlSize(.large)
        HStack {
            Text("Hold")
            Spacer()
            Picker("Hold", selection: Binding(get: { set?.hold ?? .controlOption }, set: { set?.hold = $0 })) {
                ForEach(HotkeySet.Hold.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(set == nil)
        }
        if let price = set?.price {
            Text(price).font(.system(size: 12)).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
