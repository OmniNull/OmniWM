// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BarPlacedList: View {
    let editor: BarEditor

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 14) {
                ForEach(ShellLane.allCases, id: \.self) { lane in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(editor.side(lane)).font(.headline).padding(.bottom, 4)
                        ForEach(editor.order[lane], id: \.self) { row($0, in: lane) }
                        if editor.order[lane].isEmpty { Text("Nothing here").foregroundStyle(.secondary) }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .settingsPanel(cornerRadius: 16)
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.never)
    }

    private func row(_ name: String, in lane: ShellLane) -> some View {
        let desktop = editor.desktop
        return HStack(spacing: 7) {
            Button { withAnimation(.snappy) { editor.show(.widget(name)) } } label: {
                HStack(spacing: 7) {
                    Image(systemName: editor.icon(of: name))
                        .foregroundStyle(SettingsTint(for: name).color).frame(width: 18)
                    Text(desktop.displayTitle(for: name)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Menu {
                BarMoveButtons(editor: editor, widget: name)
                Divider()
                Button("Remove from Bar", role: .destructive) { withAnimation(.snappy) { editor.remove(name) } }
            } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
        }
        .frame(height: 28)
    }
}

struct BarMoveButtons: View {
    let editor: BarEditor
    let widget: String

    var body: some View {
        if let place = editor.order.place(of: widget) {
            let names = editor.order[place.lane]
            let isVertical = ShellBarLayout.vertical(editor.desktop.barSettings, on: editor.desktop.monitors) == true
            Button(isVertical ? "Move Up" : "Move Left") { move(place.lane, place.index - 1) }
                .disabled(place.index == 0)
            Button(isVertical ? "Move Down" : "Move Right") { move(place.lane, place.index + 1) }
                .disabled(place.index == names.count - 1)
            Divider()
            ForEach(ShellLane.allCases.filter { $0 != place.lane }, id: \.self) { lane in
                Button("Move to \(editor.side(lane))") { move(lane, editor.order[lane].count) }
            }
        }
    }

    private func move(_ lane: ShellLane, _ index: Int) {
        withAnimation(.snappy) { editor.move(widget, to: BarPlace(lane: lane, index: index)) }
    }
}
