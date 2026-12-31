// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BarWidgetGallery: View {
    enum Shelf: String, CaseIterable, Identifiable {
        case available = "Available"
        case mine = "My Widgets"
        case menuBar = "Menu Bar Items"
        case placed = "On the Bar"

        var id: Self {
            self
        }
    }

    let editor: BarEditor
    @State private var shelf = Shelf.available
    @State private var search = ""
    @State private var items: [DiscoveredStatusItem] = []
    @State private var icons: [String: NSImage] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("Insert").fontWeight(.medium)
                BarPlaceMenu(editor: editor)
                Spacer(minLength: 12)
                SettingsSearchBox(text: $search, prompt: "Find a widget", open: addFirst)
                    .frame(width: 210, height: 32)
                    .background(.primary.opacity(0.08), in: .capsule)
            }
            BarProblems(desktop: editor.desktop)
            if query.isEmpty { shelves }
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .task {
            items = await StatusItemDiscovery.discover()
            icons = StatusItemDiscovery.icons(for: items)
        }
    }

    private var query: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var shelves: some View {
        HStack(spacing: 4) {
            ForEach(Shelf.allCases) { shelf in
                let isSelected = shelf == self.shelf
                Button { self.shelf = shelf } label: {
                    Text(shelf.rawValue)
                        .fontWeight(.medium)
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(.primary.opacity(isSelected ? 0.13 : 0), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if query.isEmpty, shelf == .placed {
            BarPlacedList(editor: editor)
        } else {
            let widgets = widgets, items = shownItems
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
                    ForEach(widgets, id: \.self) { BarWidgetCard(editor: editor, widget: $0) }
                    ForEach(items) { BarItemCard(editor: editor, item: $0, icon: icons[$0.key.bundleID]) }
                }
                .padding(.vertical, SettingsPinBadge.overlap + 2)
                .padding(.trailing, SettingsPinBadge.overlap)
            }
            .scrollIndicators(.never)
            .overlay { if widgets.isEmpty, items.isEmpty { empty } }
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Text(
                !query.isEmpty ? "Nothing found for “\(query)”."
                    : shelf == .mine ? "Widgets you write or copy yourself appear here."
                    : "No menu bar items found."
            )
            .foregroundStyle(.secondary)
            if query.isEmpty, shelf == .mine {
                Button("Widgets Folder") {
                    NSWorkspace.shared.open(editor.desktop.configuration.shellDirectory)
                }
            }
        }
        .multilineTextAlignment(.center)
    }

    private var widgets: [String] {
        let placed = editor.order
        let all = (editor.desktop.layout?.widgets ?? []).filter { placed.place(of: $0.name) == nil }
            + (editor.desktop.layout?.widgets ?? []).filter { placed.place(of: $0.name) != nil }
        if !query.isEmpty {
            return all.map(\.name).filter { name in
                [editor.desktop.displayTitle(for: name), ShellWidgetSettingsModel.description(name)]
                    .contains { $0.localizedStandardContains(query) }
            }
        }
        return switch shelf {
        case .available: all.filter { $0.source != .yours && $0.name != BarEditor.itemWidget }.map(\.name)
        case .mine: all.filter { $0.source == .yours }.map(\.name)
        case .menuBar,
             .placed: []
        }
    }

    private var shownItems: [DiscoveredStatusItem] {
        guard query.isEmpty else {
            return items
                .filter { $0.appName.localizedStandardContains(query) || $0.title.localizedStandardContains(query) }
        }
        return shelf == .menuBar ? items : []
    }

    private func addFirst() {
        guard let name = widgets.first(where: { editor.order.place(of: $0) == nil }) else { return }
        withAnimation(.snappy) { editor.add(name) }
    }
}

struct BarPlaceMenu: View {
    let editor: BarEditor

    var body: some View {
        Menu {
            ForEach(ShellLane.allCases, id: \.self) { lane in
                let names = editor.order[lane]
                Section(editor.side(lane)) {
                    ForEach(names.indices, id: \.self) { index in
                        Button("Before \(editor.desktop.displayTitle(for: names[index]))") {
                            editor.place = BarPlace(lane: lane, index: index)
                        }
                    }
                    Button(names.isEmpty ? "Here" : "At the End") {
                        editor.place = BarPlace(lane: lane, index: names.count)
                    }
                }
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "arrow.left.to.line")
                Text(editor.placeTitle).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .fontWeight(.medium)
            .foregroundStyle(SettingsTint.blue.color)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(.tint.opacity(0.24), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
