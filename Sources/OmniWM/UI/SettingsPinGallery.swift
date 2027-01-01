// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsPinGallery: View {
    enum Shelf: CaseIterable, Identifiable {
        case suggested, windows, look, bar, places, input, apps, tools, app

        var id: Self {
            self
        }

        var topics: [SettingsTopic] {
            switch self {
            case .suggested: []
            case .windows: [.windows]
            case .look: [.border, .movement]
            case .bar: [.bar]
            case .places: [.workspaces]
            case .input: [.input]
            case .apps: [.apps]
            case .tools: [.tools]
            case .app: [.app]
            }
        }

        var title: String {
            self == .suggested ? "Suggested" : topics.map(\.title).formatted(.list(type: .and))
        }

        static func containing(_ topic: SettingsTopic?) -> Self {
            allCases.first { shelf in topic.map(shelf.topics.contains) == true } ?? .suggested
        }
    }

    let context: SettingsControlContext
    let pins: SettingsPins
    let apps: SettingsApps
    let monitors: [Monitor]
    let displays: SettingsBlockDisplays
    @Bindable var navigation: SettingsNavigationModel
    let drag: SettingsPinDrag
    let tracking: GestureState<Bool>
    @State private var shelf = Shelf.suggested
    @State private var search = ""
    @State private var scroll = ScrollPosition()

    var body: some View {
        let blocks = blocks
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Add a Pin").font(.title2.bold())
                Spacer()
                SettingsSearchBox(text: searchText, prompt: "Find a setting", open: {
                    guard drag.lift == nil, !drag.cancelled else { return }
                    if let block = blocks.first(where: { !isPinned($0) }) { add(block) }
                })
                .frame(width: 230, height: 32)
                .background(.primary.opacity(0.08), in: .capsule)
            }
            if query.isEmpty { shelves }
            SettingsPinShelf(blocks: blocks, scroll: $scroll) { card($0) }
                .padding(.horizontal, -SettingsTabPage<EmptyView, EmptyView>.horizontalPadding)
                .overlay {
                    if blocks.isEmpty {
                        Text(query.isEmpty ? "Everything here is pinned." : "Nothing to pin for “\(query)”.")
                            .foregroundStyle(.secondary)
                    }
                }
        }
        .padding(.horizontal, SettingsTabPage<EmptyView, EmptyView>.horizontalPadding)
        .padding(.top, 16)
        .background(.regularMaterial, in: .rect(topLeadingRadius: 24, topTrailingRadius: 24))
        .overlay {
            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                .strokeBorder(.primary.opacity(0.12))
                .allowsHitTesting(false)
        }
        .onChange(of: navigation.galleryTopic, initial: true) { _, topic in shelf = .containing(topic) }
        .onChange(of: shelf) { scroll.scrollTo(edge: .top) }
        .onChange(of: query) { scroll.scrollTo(edge: .top) }
    }

    private var searchText: Binding<String> {
        Binding(get: { search }, set: { text in
            if drag.lift != nil {
                if text.isEmpty { drag.cancel() }
            } else if !drag.cancelled {
                search = text
            }
        })
    }

    private var query: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var shelves: some View {
        ViewThatFits(in: .horizontal) {
            row(Shelf.allCases[...], more: [])
            row(Shelf.allCases.prefix(4), more: Shelf.allCases.dropFirst(4))
        }
    }

    private func row(_ shown: ArraySlice<Shelf>, more: ArraySlice<Shelf>) -> some View {
        HStack(spacing: 4) {
            ForEach(shown) { shelf in
                Button { self.shelf = shelf } label: { chip(shelf.title, isSelected: shelf == self.shelf) }
            }
            if !more.isEmpty {
                let isSelected = more.contains(shelf)
                Menu {
                    ForEach(more) { shelf in Button(shelf.title) { self.shelf = shelf } }
                } label: {
                    chip(isSelected ? shelf.title : "More", isSelected: isSelected, opensMenu: true)
                }
                .menuIndicator(.hidden)
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private func chip(_ title: String, isSelected: Bool, opensMenu: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(title)
            if opensMenu { Image(systemName: "chevron.down").imageScale(.small) }
        }
        .fontWeight(.medium)
        .foregroundStyle(isSelected ? .primary : .secondary)
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(.primary.opacity(isSelected ? 0.13 : 0), in: .capsule)
        .contentShape(.capsule)
    }

    private var blocks: [SettingsBlock] {
        let settings = context.settings
        if query.isEmpty, shelf == .suggested {
            return SettingsBlock.suggested(layout: settings.workspaces.usualLayout)
                .filter { $0.exists(in: settings) && !isPinned($0) }
        }
        let all = SettingsBlock.all(in: settings)
        if !query.isEmpty {
            let words = query.split(separator: " ")
            let shortcuts = Dictionary(
                settings.hotkeyBindings.map { ($0.id, $0.command.displayName) }, uniquingKeysWith: { first, _ in first }
            )
            return all.filter { block in
                let title = if case let .shortcut(id) = block { shortcuts[id] ?? "" }
                else { block.title(in: settings, apps: apps) }
                let text = ([title] + block.words(in: settings)).joined(separator: " ")
                return words.allSatisfy { text.localizedStandardContains($0) }
            }
        }
        let topics = shelf.topics
        return all.filter { topics.contains($0.topic) }
    }

    private func display(for block: SettingsBlock) -> OutputId? {
        guard case let .control(key) = block, key.needsDisplay, monitors.count > 1,
              let monitor = monitors.first(where: \.isMain) else { return nil }
        return MonitorOverrideTarget.connected(monitor).output
    }

    private func isPinned(_ block: SettingsBlock) -> Bool {
        pins.isPinned(block, on: display(for: block))
    }

    private func add(_ block: SettingsBlock) {
        withAnimation(.snappy) { pins.add(block, on: display(for: block)) }
    }

    private func card(_ block: SettingsBlock) -> some View {
        let pin = SettingsPin(block, on: display(for: block), size: block.bestSize)
        let isPinned = pins.isPinned(block, on: pin.display)
        return GeometryReader { geometry in
            Button { add(block) } label: {
                SettingsPinTile(scene: SettingsBlockScene(
                    pin: pin, context: displays.context(context, for: pin), monitors: monitors, displays: displays,
                    apps: apps, open: {}, replace: { _ in }
                ))
                .allowsHitTesting(false)
                .environment(\.settingsIsEditing, true)
                .opacity(isPinned ? 0.5 : 1)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: isPinned ? "checkmark" : "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(isPinned ? AnyShapeStyle(.gray) : AnyShapeStyle(.tint), in: .circle)
                        .offset(x: SettingsPinBadge.overlap, y: -SettingsPinBadge.overlap)
                }
                .padding([.top, .trailing], SettingsPinBadge.overlap)
                .contentShape(SettingsCardWithBadge())
            }
            .buttonStyle(.plain)
            .highPriorityGesture(SettingsPinLift(
                pin: pin, source: geometry, drag: drag, tracking: tracking, pins: pins, settings: context.settings
            ), isEnabled: !isPinned)
            .disabled(isPinned)
            .help(isPinned ? "Already pinned" : "Pin it")
        }
        .padding([.top, .trailing], -SettingsPinBadge.overlap)
    }
}

private struct SettingsPinShelf<Card: View>: View {
    private static var margin: CGFloat {
        SettingsTabPage<EmptyView, EmptyView>.horizontalPadding
    }

    let blocks: [SettingsBlock]
    @Binding var scroll: ScrollPosition
    @ViewBuilder let card: (SettingsBlock) -> Card

    var body: some View {
        GeometryReader { geometry in
            let columns = SettingsGrid.columnCount(in: geometry.size.width - 2 * Self.margin)
            let slots = SettingsGrid.slots(spans: blocks.map(\.bestSize.span), columns: columns)
            SettingsPinShelfRows(
                places: zip(blocks, slots).map { .init(block: $0, slot: $1) }, height: geometry.size.height,
                margin: Self.margin, scroll: $scroll, card: card
            )
        }
    }
}

private struct SettingsPinShelfRows<Card: View>: View {
    struct Place: Identifiable {
        let block: SettingsBlock
        let slot: SettingsGrid.Slot

        var id: SettingsBlock {
            block
        }
    }

    let places: [Place]
    let height: CGFloat
    let margin: CGFloat
    @Binding var scroll: ScrollPosition
    @ViewBuilder let card: (SettingsBlock) -> Card
    @State private var firstRow = 0

    var body: some View {
        let row = SettingsPinnedView.rowHeight + SettingsGrid.spacing
        let visible = firstRow ..< firstRow + Int(height / row) + 2
        ScrollView {
            SettingsGrid(rowHeight: SettingsPinnedView.rowHeight) {
                ForEach(places) { place in
                    ZStack {
                        if visible.overlaps(place.slot.rows) { card(place.block) }
                    }
                    .settingsGridSpan(place.slot.span)
                }
            }
            .padding(.horizontal, margin)
            .padding(.vertical, SettingsPinBadge.overlap + 2)
        }
        .scrollIndicators(.never)
        .scrollPosition($scroll)
        .onScrollGeometryChange(for: Int.self) { max(0, Int($0.visibleRect.minY / row)) } action: { firstRow = $1 }
    }
}

struct SettingsCardWithBadge: Shape {
    private static let badge: CGFloat = 24

    static func card(in rect: CGRect) -> CGRect {
        var card = rect
        card.origin.y += SettingsPinBadge.overlap
        card.size.width -= SettingsPinBadge.overlap
        card.size.height -= SettingsPinBadge.overlap
        return card
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: Self.card(in: rect), cornerRadius: SettingsPanel.cornerRadius)
        path.addEllipse(in: CGRect(
            x: rect.maxX - Self.badge, y: rect.minY, width: Self.badge, height: Self.badge
        ))
        return path
    }
}
