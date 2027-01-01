// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog
import SwiftUI

struct CommunityBlock: View {
    static let header: CGFloat = 56
    private static let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)

    let store: CommunityStore
    let listing: CommunityListing
    let size: CGSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.appearsActive) private var appearsActive
    @State private var isHovered = false
    @State private var visits = 1
    @State private var picture: CommunityPicture?
    @State private var hasNoPicture = false

    static var pointer: CGPoint? {
        guard let event = NSApp.currentEvent, let room = event.window?.contentView?.bounds else { return nil }
        return CGPoint(x: event.locationInWindow.x, y: room.height - event.locationInWindow.y)
    }

    private var isWide: Bool {
        size.width > size.height * 1.5 || listing.blockPicture?.size == .large
    }

    private var isTall: Bool {
        listing.isAtTheSide && listing.blockPicture == nil
    }

    var body: some View {
        let look = CommunityLook(for: listing, in: store.catalog)
        let swatch = picture?.header ?? look.swatch(colorScheme)
        let isPicked = store.draft.contains(listing.id)
        Button { store.open(listing, from: Self.pointer) } label: {
            ZStack(alignment: .topLeading) {
                swatch.gradient
                art(look)
                caption
            }
            .foregroundStyle(Color(rgb: swatch.ink))
            .frame(width: size.width, height: size.height)
            .clipShape(Self.shape)
            .overlay {
                Self.shape.strokeBorder(
                    isPicked ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.08)), lineWidth: isPicked ? 4 : 1
                )
            }
            .contentShape(Self.shape)
        }
        .buttonStyle(CommunityBlockStyle(isHovered: isHovered))
        .overlay(alignment: isTall ? .bottomTrailing : .topTrailing) { mark(isPicked, ink: swatch.ink) }
        .onHover { isInside in
            isHovered = isInside
            if isInside { visits += 1 }
        }
        .help(listing.summary)
        .contextMenu { CommunityMenu(store: store, listing: listing) }
        .task(id: listing.blockPicture?.url) { await load() }
    }

    private func load() async {
        picture = nil
        hasNoPicture = false
        guard let url = listing.blockPicture?.url else { return }
        do {
            let loaded = try await store.pictures.picture(at: url)
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { picture = loaded }
        } catch {
            guard !Task.isCancelled else { return }
            hasNoPicture = true
        }
    }

    @ViewBuilder
    private func art(_ look: CommunityLook) -> some View {
        let pulse = !reducesMotion && appearsActive ? visits : 0
        if listing.blockPicture != nil, !hasNoPicture {
            if let picture {
                Image(decorative: picture.image, scale: displayScale).resizable().scaledToFill()
                    .frame(width: size.width, height: size.height - Self.header)
                    .scaleEffect(isHovered && !reducesMotion ? 1.03 : 1)
                    .animation(.snappy(duration: 0.4), value: isHovered)
                    .clipped().offset(y: Self.header)
                    .transition(.opacity)
            }
        } else if listing.kind == .style {
            if look.art != .symbol { CommunityArt(look: look, size: size, pulse: pulse) }
            CommunityStyleArt(store: store, listing: listing, size: size)
        } else {
            CommunityArt(look: look, size: size, pulse: pulse)
        }
    }

    @ViewBuilder
    private var caption: some View {
        let isBesideItsBar = isTall && listing.isOfficial
        Group {
            if isWide || isTall || listing.blockPicture != nil { heading(isWide ? 21 : 18, squeezes: true) }
            else {
                ViewThatFits(in: .horizontal) {
                    heading(18)
                    heading(15.5)
                    heading(14)
                    heading(16.5, lines: 2)
                }
            }
        }
        .padding(.leading, isBesideItsBar ? 72 : 16).padding(.trailing, 10).padding(.top, isTall ? 15 : 13)
    }

    private func heading(_ fontSize: CGFloat, lines: Int = 1, squeezes: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(listing.title).font(.system(size: fontSize, weight: .bold, design: .rounded)).lineLimit(lines)
                .minimumScaleFactor(squeezes ? 0.75 : 1).padding(.trailing, hasMark && !isTall ? 38 : 0)
            Group {
                if let state { Label(state, systemImage: "checkmark.circle.fill").labelStyle(CommunityStateLabel()) }
                else if isTall { Text("At the side") }
                else if listing.kind != .style, lines == 1 {
                    Text(listing.summary).lineLimit(isWide || listing.blockPicture != nil ? 1 : 2)
                }
            }
            .font(.system(size: 12.5, weight: .medium)).opacity(state == nil ? 0.78 : 1)
            .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
    }

    private var hasMark: Bool {
        if case .update = store.catalog.status(of: listing) { return true }
        return store.draft.contains(listing.id) || store.catalog.canTry(listing)
    }

    @ViewBuilder
    private func mark(_ isPicked: Bool, ink: Int) -> some View {
        let catalog = store.catalog
        if case .update = catalog.status(of: listing), !isPicked {
            circle("arrow.down", isFilled: true, ink: ink, help: "Update") {
                Task { await catalog.requestUpdate(listing) }
            }
            .disabled(catalog.busy.contains(listing.id))
        } else if isPicked || catalog.canTry(listing) {
            circle(
                isPicked ? "checkmark" : "plus", isFilled: isPicked, ink: ink,
                help: isPicked ? "Take it out of the draft" : "See it in your bar first"
            ) { withAnimation(.snappy) { store.toggle(listing) } }
        }
    }

    private func circle(
        _ symbol: String, isFilled: Bool, ink: Int, help: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .heavy))
                .foregroundStyle(isFilled ? .white : Color(rgb: ink))
                .frame(width: 28, height: 28)
                .background(isFilled ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(rgb: ink).opacity(0.18)), in: .circle)
                .overlay { if isFilled { Circle().strokeBorder(.white, lineWidth: 2.5) } }
                .padding(13)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var state: String? {
        let catalog = store.catalog
        if catalog.isActive(listing) { return listing.kind == .flex ? "On" : "In use" }
        if catalog.isOnBar(listing) { return "On your bar" }
        switch catalog.status(of: listing) {
        case .installed,
             .update: return listing.kind == .flex ? "Added, turned off" : "Added"
        case .available,
             .otherCopy,
             .incompatible: return nil
        }
    }
}

private struct CommunityStateLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 11.5, weight: .bold))
            configuration.title
        }
        .lineLimit(1)
    }
}

private struct CommunityBlockStyle: ButtonStyle {
    let isHovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : isHovered ? 1.012 : 1)
            .shadow(color: .black.opacity(isHovered ? 0.18 : 0), radius: 14, y: 6)
            .animation(.snappy(duration: 0.18), value: isHovered)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}
