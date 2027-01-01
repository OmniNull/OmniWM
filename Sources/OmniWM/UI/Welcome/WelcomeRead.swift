// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct WelcomeWord: Identifiable {
    struct Choice: Identifiable {
        let title: String
        let isOn: Bool
        var swatch: SettingsColor?
        let choose: @MainActor () -> Void

        var id: String {
            title
        }
    }

    let id: String
    let text: String
    let choices: [Choice]
    var drag: (@MainActor () -> Void)?
}

enum WelcomePiece {
    case words(String)
    case word(WelcomeWord, String)
}

struct WelcomeRead: View {
    let sentences: [[WelcomePiece]]
    let canUndo: Bool
    var problem: String?
    let undo: () -> Void
    let done: () -> Void

    static let size = NSSize(width: 720, height: 480)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("That’s your desktop now").font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(problem ?? "Click a word to change it. Everything here is in Settings too.")
                .font(.system(size: 14))
                .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 20) {
                ForEach(sentences.indices, id: \.self) { index in
                    SettingsFlow(spacing: 6, alignment: .leading) { pieces(of: sentences[index]) }
                }
            }
            .padding(.top, 26)
            Spacer(minLength: 14)
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    if canUndo {
                        HStack {
                            Button("Undo Setup Changes", action: undo).buttonStyle(.link)
                            Text("Your macOS permissions stay as they are.").foregroundStyle(.secondary)
                        }
                    }
                    Text("You find the tour again in OmniWM’s menu, under More.").foregroundStyle(.secondary)
                }
                .font(.system(size: 12))
                Spacer(minLength: 12)
                Button("Done", action: done)
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(EdgeInsets(top: 44, leading: 38, bottom: 26, trailing: 38))
        .frame(width: Self.size.width, height: Self.size.height)
    }

    @ViewBuilder private func pieces(of sentence: [WelcomePiece]) -> some View {
        ForEach(Array(sentence.enumerated()), id: \.offset) { _, piece in
            switch piece {
            case let .words(text):
                ForEach(Array(text.split(separator: " ").enumerated()), id: \.offset) { _, word in
                    plain(String(word))
                }
            case let .word(word, mark):
                HStack(spacing: 1) {
                    menu(word)
                    if !mark.isEmpty { plain(mark) }
                }
            }
        }
    }

    private static func dot(_ color: SettingsColor) -> NSImage {
        NSImage(size: NSSize(width: 13, height: 13), flipped: false) { bounds in
            NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1).setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }

    private func plain(_ text: String) -> some View {
        Text(text).font(.system(size: 19, design: .serif)).frame(height: 32)
    }

    private func menu(_ word: WelcomeWord) -> some View {
        Menu {
            ForEach(word.choices) { choice in
                Toggle(isOn: Binding(get: { choice.isOn }, set: { _ in choice.choose() })) {
                    if let swatch = choice.swatch {
                        Label { Text(choice.title) } icon: { Image(nsImage: Self.dot(swatch)) }
                    } else {
                        Text(choice.title)
                    }
                }
            }
            if let drag = word.drag {
                Divider()
                Button("Drag It on the Desktop…", action: drag)
            }
        } label: {
            Text(word.text).font(.system(size: 19, weight: .semibold, design: .serif))
                .foregroundStyle(SettingsTint.blue.color)
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(SettingsTint.blue.color.opacity(0.16), in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
