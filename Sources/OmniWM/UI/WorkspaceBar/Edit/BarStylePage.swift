// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BarStylePage: View {
    let editor: BarEditor

    var body: some View {
        let desktop = editor.desktop
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(desktop.cards) { BarStyleCard(editor: editor, card: $0) }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                }
                .scrollIndicators(.never)
                .onAppear { proxy.scrollTo(editor.trial ?? editor.style, anchor: .center) }
            }
            if desktop.problem != nil { BarProblems(desktop: desktop).padding(.horizontal, 18) }
            else {
                Label(note, systemImage: desktop.monitors.count > 1 ? "display.2" : "display")
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
            }
            Spacer(minLength: 0)
            BarEditFooter(editor: editor)
        }
    }

    private var note: String {
        let desktop = editor.desktop
        guard let trial = editor.trial else {
            return desktop.cards.first { $0.name == editor.style }?.summary ?? "Click a style to see it below your bar."
        }
        let reach = switch desktop.monitors.count {
        case 1: "Your bar stays as it is until you use \(desktop.configuration.styleTitle(trial))."
        case 2: "Switching changes both displays."
        default: "Switching changes all displays."
        }
        guard desktop.layout?.customized == true else { return reach }
        return reach + " \(desktop.configuration.styleTitle(editor.style)) keeps the widgets you arranged."
    }
}

struct BarEditFooter: View {
    let editor: BarEditor

    var body: some View {
        let desktop = editor.desktop
        VStack(spacing: 0) {
            Divider().padding(.horizontal, 18)
            HStack(spacing: 10) {
                if editor.page != .styles {
                    link("Widgets Folder", icon: "folder") {
                        NSWorkspace.shared.open(desktop.configuration.shellDirectory)
                    }
                }
                if editor.page != .styles { Spacer() }
                link("Community…", icon: "square.grid.2x2") { desktop.controller.openCommunityWindow() }
                if let trial = editor.trial {
                    Spacer()
                    Button("Cancel") { withAnimation(.snappy) { editor.preview(nil) } }
                        .buttonStyle(BarButtonStyle())
                    Button("Use \(desktop.configuration.styleTitle(trial))") {
                        withAnimation(.snappy) { editor.use(trial) }
                    }
                    .buttonStyle(BarButtonStyle(isProminent: true))
                } else if editor.page == .styles { Spacer() }
            }
            .padding(.horizontal, 20)
            .frame(height: 54)
        }
    }

    private func link(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).fontWeight(.medium).foregroundStyle(SettingsTint.blue.color)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct BarStyleCard: View {
    private static let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    let editor: BarEditor
    let card: ShellDesktopEditor.StyleCard

    var body: some View {
        let isTried = editor.trial == card.name, isUsed = editor.style == card.name
        Button { withAnimation(.snappy) { editor.preview(card.name) } } label: {
            VStack(spacing: 0) {
                BarStylePicture(desktop: editor.desktop, style: card.name)
                HStack(spacing: 6) {
                    Text(card.title).fontWeight(.medium).lineLimit(1)
                    Spacer(minLength: 4)
                    if isTried { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
                    else if isUsed {
                        Text("In use").font(.caption.weight(.medium)).foregroundStyle(SettingsTint.mint.color)
                            .padding(.horizontal, 8).frame(height: 20)
                            .background(SettingsTint.mint.color.opacity(0.18), in: .capsule)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
            }
            .fixedSize(horizontal: true, vertical: false)
            .background(.primary.opacity(0.06))
            .clipShape(Self.shape)
            .overlay {
                Self.shape.strokeBorder(
                    isTried ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.12)), lineWidth: isTried ? 2 : 1
                )
            }
            .contentShape(Self.shape)
        }
        .buttonStyle(.plain)
        .help(card.summary)
    }
}
