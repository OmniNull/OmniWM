// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog
import SwiftUI

struct CommunityStrip: View {
    let store: CommunityStore
    @State private var isSearching = false
    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var catalog = store.catalog
        HStack(spacing: 4) {
            if !isSearching {
                ForEach(store.shelves, id: \.self) { shelf in
                    button(shelf.title, isOn: store.shelf == shelf) { store.show(shelf) }
                }
                Divider().frame(height: 22).padding(.horizontal, 6)
            }
            search($catalog.query)
            button("Installed", isOn: store.shelf == .installed, count: catalog.updateCount) { store.show(.installed) }
            menu
        }
        .padding(7)
        .omniGlassEffect(in: Capsule())
        .shadow(color: .black.opacity(0.16), radius: 20, y: 8)
        .onChange(of: isFocused) {
            guard !isFocused, catalog.query.isEmpty else { return }
            withAnimation(.snappy) { isSearching = false }
        }
        .onChange(of: catalog.query.isEmpty, initial: true) { if !catalog.query.isEmpty { isSearching = true } }
    }

    private func button(
        _ title: String, isOn: Bool, count: Int = 0, action: @escaping () -> Void
    ) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            HStack(spacing: 7) {
                Text(title)
                if count > 0 {
                    Text("\(count)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(minWidth: 18, minHeight: 18).background(.tint, in: .capsule)
                        .help(count == 1 ? "1 update" : "\(count) updates")
                }
            }
            .padding(.horizontal, 15).frame(height: 36)
            .background(isOn ? AnyShapeStyle(.primary.opacity(0.12)) : AnyShapeStyle(.clear), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .font(.system(size: 14, weight: .semibold))
        .fixedSize()
    }

    private func search(_ query: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.snappy) {
                    isSearching = true
                    store.show(.everything)
                }
                isFocused = true
            } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold))
                    .frame(width: isSearching ? 20 : 36, height: 36).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("f")
            .help("Search")
            if isSearching {
                TextField("Search, for example “stocks”", text: query).textFieldStyle(.plain)
                    .font(.system(size: 14)).frame(width: 300).focused($isFocused)
                    .onExitCommand { endSearch(query) }
                Button { endSearch(query) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("End Search")
            }
        }
        .padding(.horizontal, isSearching ? 14 : 0)
        .frame(height: 36)
        .background(isSearching ? AnyShapeStyle(.primary.opacity(0.08)) : AnyShapeStyle(.clear), in: .capsule)
    }

    private func endSearch(_ query: Binding<String>) {
        query.wrappedValue = ""
        isFocused = false
        withAnimation(.snappy) { isSearching = false }
    }

    private var menu: some View {
        @Bindable var catalog = store.catalog
        return Menu {
            Button("Add from GitHub…") { store.isAddingRepository = true }
            Button("Check Again") { Task { await catalog.reload() } }.disabled(catalog.loading)
            let backups = catalog.backups
            if !backups.isEmpty {
                Button("Show Backups in Finder") { NSWorkspace.shared.activateFileViewerSelecting(backups) }
            }
            Divider()
            Picker("Sort By", selection: Binding { store.isMixed ? nil : catalog.sort } set: { store.sort(by: $0) }) {
                Text("Mixed").tag(CommunityCatalog.Sort?.none)
                Text("Most Stars").tag(CommunityCatalog.Sort?.some(.stars))
                Text("Newest").tag(CommunityCatalog.Sort?.some(.newest))
                Text("Oldest").tag(CommunityCatalog.Sort?.some(.oldest))
                Text("Recently Updated").tag(CommunityCatalog.Sort?.some(.updated))
                Text("Name").tag(CommunityCatalog.Sort?.some(.name))
            }
            if !catalog.categories.isEmpty {
                Picker("Category", selection: $catalog.category) {
                    Text("All").tag(CatalogCategory?.none)
                    ForEach(catalog.categories, id: \.self) { Text($0.rawValue).tag(CatalogCategory?.some($0)) }
                }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold))
                .frame(width: 36, height: 36).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
    }
}

extension CommunityStore.Shelf {
    fileprivate var title: String {
        switch self {
        case .everything: "Everything"
        case .kind(.style): "Styles"
        case .kind(.widget): "Widgets"
        case .kind(.flex): "Recipes"
        case .kind(.palette): "Palettes"
        case .kind(.app): "Apps"
        case .installed: "Installed"
        }
    }
}
