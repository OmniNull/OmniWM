// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension Color {
    static let tourAccent = Color(red: 0.25, green: 0.88, blue: 1)
    static let tourMoon = Color(red: 1, green: 0.94, blue: 0.56)
    static let tourNight = Color(red: 0.06, green: 0.06, blue: 0.17)
}

struct TourPalette: View {
    private static let windows: [(TourScene.Window, String)] = [
        (.mail, "Workspace 2"), (.calendar, "Workspace 2"), (.notes, "Workspace 3"), (.music, "Workspace 3")
    ]
    private static let commands = [
        ("Make Window Larger", "plus.rectangle"), ("Make Window Smaller", "minus.rectangle"),
        ("Switch Between Stack and Tabs", "rectangle.split.1x2")
    ]

    let query: String
    let findsCommands: Bool
    let listsAll: Bool
    let searchesAll: Bool
    var here: Set<TourScene.Window> = []

    private func matches(_ text: String) -> Bool {
        query.isEmpty ? listsAll : text.localizedCaseInsensitiveContains(query)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").opacity(0.7)
                if query.isEmpty {
                    Text(searchesAll ? "Search everything" : findsCommands ? "Find a command" : "Find a window")
                        .opacity(0.4)
                } else {
                    HStack(spacing: 1) {
                        Text(query)
                        Rectangle().fill(Color.tourAccent).frame(width: 2, height: 19)
                    }
                }
                Spacer(minLength: 0)
                ForEach(searchesAll ? [] : ["Windows", "Commands"], id: \.self) { mode in
                    Text(mode).font(.system(size: 10, weight: .semibold)).padding(.horizontal, 7).frame(height: 18)
                        .background(
                            .white.opacity((mode == "Commands") == findsCommands ? 0.22 : 0),
                            in: .rect(cornerRadius: 5)
                        )
                }
            }
            .font(.system(size: 16))
            .padding(.horizontal, 6)
            .frame(height: 38)
            if findsCommands {
                let hits = Self.commands.filter { matches($0.0) }
                ForEach(hits.indices, id: \.self) { index in
                    row(hits[index].0, detail: "", isChosen: index == 0) {
                        Image(systemName: hits[index].1).frame(width: 22)
                    }
                }
            } else {
                let hits = Self.windows.filter { matches($0.0.app) }
                ForEach(hits, id: \.0) { window, place in
                    row(
                        "\(window.app) · \(window.title)",
                        detail: here.contains(window) ? "Workspace 1" : place,
                        isChosen: window == hits[0].0
                    ) {
                        TourAppIcon(window: window, size: 22)
                    }
                }
            }
        }
        .padding(8)
        .frame(width: 380)
        .tourPanel(cornerRadius: 14)
    }

    private func row(
        _ title: String, detail: String, isChosen: Bool, @ViewBuilder icon: () -> some View
    ) -> some View {
        HStack(spacing: 9) {
            icon()
            Text(title)
            Spacer(minLength: 0)
            Text(detail).font(.system(size: 11)).opacity(0.65)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(isChosen ? Color.blue : .clear, in: .rect(cornerRadius: 8))
    }
}

struct TourSwitcher: View {
    private static let windows: [TourScene.Window] = [.story, .notes, .list, .photo]

    let look: WindowSwitcherLook
    let chosen: TourScene.Window
    let ready: Bool

    var body: some View {
        switch look {
        case .picture:
            HStack(spacing: 8) {
                ForEach(Self.windows, id: \.self) { window in
                    VStack(alignment: .leading, spacing: 7) {
                        TourSample(window: window, size: CGSize(width: 118, height: 84), ready: ready)
                        name(of: window, size: 11, icon: 16)
                    }
                    .padding(7)
                    .background(window == chosen ? Color.tourAccent.opacity(0.14) : .clear, in: .rect(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12).strokeBorder(Color.tourAccent, lineWidth: 2.5)
                            .opacity(window == chosen ? 1 : 0)
                    }
                }
            }
            .padding(12)
            .tourPanel(cornerRadius: 18)
        case .name:
            VStack(spacing: 2) {
                ForEach(Self.windows, id: \.self) { window in
                    HStack {
                        name(of: window, size: 13, icon: 20)
                        Spacer(minLength: 0)
                        Text(window.app).font(.system(size: 11)).opacity(0.65)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(window == chosen ? Color.blue : .clear, in: .rect(cornerRadius: 8))
                }
            }
            .padding(8)
            .frame(width: 320)
            .tourPanel(cornerRadius: 14)
        case .place:
            EmptyView()
        }
    }

    private func name(of window: TourScene.Window, size: CGFloat, icon: CGFloat) -> some View {
        HStack(spacing: 6) {
            TourAppIcon(window: window, size: icon)
            Text(window.title).font(.system(size: size, weight: .semibold)).lineLimit(1)
        }
    }
}

struct TourTerminal: View {
    let text: String
    let staysOnTop: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        Text(text).font(.system(size: 12.5, design: .monospaced)).lineSpacing(6)
            .foregroundStyle(Color(red: 0.85, green: 0.95, blue: 0.9))
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(red: 0.05, green: 0.05, blue: 0.07), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(staysOnTop ? 0.5 : 0.2)) }
            .overlay(alignment: .topTrailing) {
                if staysOnTop {
                    Label("Always on top", systemImage: "square.2.layers.3d.top.filled")
                        .font(.system(size: 12.5, weight: .bold)).foregroundStyle(.black)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Color.tourAccent, in: .capsule)
                        .padding(11)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .shadow(color: .black.opacity(staysOnTop ? 0.65 : 0.45), radius: staysOnTop ? 24 : 14, y: 10)
    }
}

extension View {
    func tourPanel(cornerRadius: CGFloat) -> some View {
        background(Color(red: 0.13, green: 0.13, blue: 0.17), in: .rect(cornerRadius: cornerRadius))
            .overlay { RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.white.opacity(0.16)) }
            .shadow(color: .black.opacity(0.5), radius: 18, y: 9)
    }
}
