// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog
import SwiftUI

struct CommunityOpenOverlay: View {
    private static let largest = CGSize(width: 940, height: 500)
    private static let margins = EdgeInsets(top: 64, leading: 60, bottom: 40, trailing: 60)

    let store: CommunityStore
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        GeometryReader { proxy in
            let listing = store.openedListing, card = Self.frame(in: proxy.size)
            ZStack(alignment: .topLeading) {
                if listing != nil {
                    Color.black.opacity(0.28).contentShape(.rect).onTapGesture { close() }.transition(.opacity)
                }
                if let listing {
                    CommunityOpenBlock(store: store, listing: listing, close: close)
                        .id(listing.id)
                        .frame(width: card.width, height: card.height)
                        .transition(growth(into: card))
                        .offset(x: card.minX, y: card.minY)
                }
            }
        }
        .animation(.snappy(duration: 0.34), value: store.opened)
    }

    private func growth(into card: CGRect) -> AnyTransition {
        guard let origin = store.origin, !reducesMotion else { return .opacity }
        let anchor = UnitPoint(x: (origin.x - card.minX) / card.width, y: (origin.y - card.minY) / card.height)
        return .scale(scale: 0.25, anchor: anchor).combined(with: .opacity)
    }

    private static func frame(in window: CGSize) -> CGRect {
        let room = CGRect(origin: .zero, size: window)
        let free = CGSize(
            width: room.width - margins.leading - margins.trailing, height: room.height - margins.top - margins.bottom
        )
        let size = CGSize(width: min(largest.width, free.width), height: min(largest.height, free.height))
        return CGRect(
            x: margins.leading + (free.width - size.width) / 2, y: margins.top + (free.height - size.height) / 2,
            width: max(1, size.width), height: max(1, size.height)
        )
    }

    private func close() {
        store.opened = nil
    }
}

struct CommunityOpenBlock: View {
    private static let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)

    let store: CommunityStore
    let listing: CommunityListing
    let close: () -> Void

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                CommunityGallery(store: store, listing: listing).frame(width: proxy.size.width * 0.58)
                VStack(alignment: .leading, spacing: 0) {
                    if store.isInside { CommunityInside(store: store, listing: listing) }
                    else { summary }
                }
                .padding(26)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(Self.shape)
        .overlay { Self.shape.strokeBorder(.primary.opacity(0.10)) }
        .overlay(alignment: .topTrailing) { closeButton }
        .shadow(color: .black.opacity(0.32), radius: 40, y: 18)
        .onExitCommand(perform: close)
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                .frame(width: 32, height: 32).background(.primary.opacity(0.08), in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .help("Close")
        .padding(18)
    }

    @ViewBuilder
    private var summary: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(listing.title).font(.system(size: 32, weight: .bold, design: .rounded)).lineLimit(2)
                    .minimumScaleFactor(0.7).padding(.trailing, 36)
                Text(listing.summary).font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.top, 3)
                VStack(alignment: .leading, spacing: 13) {
                    ForEach(listing.facts(with: store.catalog.partner(of: listing))) { CommunityFactRow(fact: $0) }
                }
                .padding(.top, 20)
                Button("More Info") { withAnimation(.snappy) { store.isInside = true } }
                    .buttonStyle(.plain).font(.system(size: 14, weight: .semibold)).foregroundStyle(.tint)
                    .padding(.top, 12).padding(.leading, 30)
                if let sponsor = store.catalog.sponsor(of: listing) {
                    CommunitySponsorButton(store: store, sponsor: sponsor).padding(.top, 18)
                }
                siblings
                CommunityState(store: store, listing: listing).padding(.top, 18)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        if let notice = store.catalog.notice {
            CommunityNotice(symbol: "info.circle.fill", tint: .accentColor, text: notice, dismiss: {
                store.catalog.notice = nil
            })
        }
        HStack(spacing: 10) {
            if store.catalog.canRemove(listing) {
                Button("Remove") { Task { await store.remove(listing) } }
                    .buttonStyle(CommunityButtonStyle(height: 38)).fixedSize()
                    .disabled(store.isWorking || store.catalog.busy.contains(listing.id))
            }
            Spacer(minLength: 8)
            CommunityActions(store: store, listing: listing)
        }
        .padding(.top, 14)
    }

    @ViewBuilder
    private var siblings: some View {
        let others = store.catalog.siblings(of: listing)
        if !others.isEmpty {
            Text("From the same maker").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                .padding(.top, 20)
            SettingsFlow(spacing: 8, alignment: .leading) {
                ForEach(others.prefix(6)) { other in
                    let symbol = CommunityLook(for: other, in: store.catalog).symbol
                    Button { store.open(other, from: nil) } label: {
                        Label(other.title, systemImage: symbol).lineLimit(1)
                            .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 13).frame(height: 32)
                            .background(.primary.opacity(0.07), in: .capsule).contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 8)
        }
    }
}

struct CommunityFactRow: View {
    let fact: CommunityFact

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: fact.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 20)
            Text(fact.text).font(.system(size: 14, weight: .medium)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var tint: Color {
        switch fact.tone {
        case .warning: SettingsTint.orange.color
        case .notice: SettingsTint.blue.color
        case .quiet: .secondary
        }
    }
}

struct CommunityGallery: View {
    let store: CommunityStore
    let listing: CommunityListing
    @Environment(\.colorScheme) private var colorScheme
    @State private var page = 0

    var body: some View {
        let look = CommunityLook(for: listing, in: store.catalog)
        let swatch = look.swatch(colorScheme)
        GeometryReader { proxy in
            ZStack {
                swatch.gradient
                if listing.isOfficial {
                    CommunityDesk(store: store, listing: listing, look: look, size: proxy.size)
                } else if listing.previews.isEmpty {
                    CommunitySymbol(name: look.symbol, pulse: 0).scaleEffect(2.6)
                        .foregroundStyle(Color(rgb: swatch.ink))
                } else {
                    let preview = listing.previews[min(page, listing.previews.count - 1)]
                    if listing.kind == .style { scene(preview, in: proxy.size) } else { photo(preview) }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .overlay(alignment: .bottom) { if listing.previews.count > 1, !listing.isOfficial { dots } }
    }

    private func scene(_ preview: URL, in size: CGSize) -> some View {
        AsyncImage(url: preview, scale: 2) { image in
            ViewThatFits(in: .vertical) {
                image.fixedSize().frame(width: size.width, alignment: .leading)
                image.resizable().scaledToFill().frame(width: size.width, height: size.height, alignment: .topLeading)
            }
        } placeholder: { ProgressView() }
            .id(preview)
    }

    private func photo(_ preview: URL) -> some View {
        AsyncImage(url: preview) { image in
            ViewThatFits {
                image.clipShape(.rect(cornerRadius: 14, style: .continuous))
                image.resizable().scaledToFit().clipShape(.rect(cornerRadius: 14, style: .continuous))
            }
        } placeholder: { ProgressView() }
            .padding(18)
            .id(preview)
    }

    private var dots: some View {
        HStack(spacing: 4) {
            ForEach(listing.previews.indices, id: \.self) { index in
                Button { withAnimation(.snappy) { page = index } } label: {
                    Circle().fill(.white.opacity(index == page ? 1 : 0.45)).frame(width: 8, height: 8)
                        .frame(width: 18, height: 22).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Picture \(index + 1) of \(listing.previews.count)")
            }
        }
        .padding(.horizontal, 8).background(.black.opacity(0.4), in: .capsule).padding(.bottom, 16)
    }
}
