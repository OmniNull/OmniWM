// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct CommunityStyleArt: View {
    private static let zoom: CGFloat = 1.22

    let store: CommunityStore
    let listing: CommunityListing
    let size: CGSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !listing.isOfficial, !store.catalog.hasCopy(of: listing), let preview = listing.previews.first {
                card(preview)
            } else if listing.isAtTheSide {
                CommunityBarImage(store: store, listing: listing)
            } else {
                let showsEnd = CommunityLook.own(listing)?.showsEnd == true
                CommunityBarImage(store: store, listing: listing)
                    .scaleEffect(Self.zoom, anchor: showsEnd ? .topTrailing : .topLeading)
                    .frame(width: size.width, alignment: showsEnd ? .topTrailing : .topLeading)
                    .offset(x: showsEnd ? 0 : -4, y: size.height * 0.52)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .allowsHitTesting(false)
    }

    private func card(_ preview: URL) -> some View {
        let corner = CGPoint(x: 16, y: listing.isAtTheSide ? 74 : 56)
        return AsyncImage(url: preview) { image in
            image.resizable().scaledToFill()
                .frame(width: size.width - corner.x, height: size.height - corner.y, alignment: .topLeading)
        } placeholder: { Color.white.opacity(0.10) }
            .clipShape(.rect(topLeadingRadius: 14, style: .continuous))
            .offset(x: corner.x, y: corner.y)
    }
}

struct CommunityBarImage: View {
    private static let scale: CGFloat = 3

    let store: CommunityStore
    let listing: CommunityListing
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @State private var picture: CommunityBarPicture?
    @State private var hasNoPicture = false

    private struct Key: Equatable {
        let revision: UInt64
        let place: CommunityStore.Surroundings
        let isDrawn: Bool
    }

    var body: some View {
        let place = CommunityStore.Surroundings(isDark: colorScheme == .dark, scale: displayScale)
        let isDrawn = store.catalog.hasCopy(of: listing) && (hasNoPicture || !listing.isOfficial)
        ZStack(alignment: .topLeading) {
            if isDrawn {
                if let picture { bar(Image(decorative: picture.image, scale: displayScale)) }
            } else if case let .style(offer) = listing, offer.official {
                AsyncImage(url: offer.listing.blockPicture(dark: place.isDark), scale: Self.scale) { phase in
                    if let image = phase.image { bar(image) }
                    else if phase.error != nil { Color.clear.onAppear { hasNoPicture = true } }
                }
            }
        }
        .fixedSize()
        .task(id: Key(revision: store.catalog.configuration.revision, place: place, isDrawn: isDrawn)) {
            guard isDrawn else { return }
            var draft = CommunityDraft()
            draft.toggle(listing)
            picture = try? await store.picture(of: draft, in: place)
        }
    }

    private func bar(_ image: Image) -> some View {
        image.interpolation(.high)
    }
}

struct CommunityDesk: View {
    private static let zoom: CGFloat = 1.35
    private static let gap: CGFloat = 12

    let store: CommunityStore
    let listing: CommunityListing
    let look: CommunityLook
    let size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        let ready = SettingsPictureLibrary.preparation == nil
        let room = listing.isAtTheSide ? CGRect(x: 96, y: 18, width: size.width - 114, height: size.height - 36)
            : CGRect(x: 18, y: 74, width: size.width - 36, height: size.height - 92)
        ZStack(alignment: .topLeading) {
            if look.art != .symbol {
                CommunityArt(look: look, size: size, pulse: !reducesMotion && appearsActive ? 1 : 0)
            }
            Canvas { context, _ in
                for (frame, artwork) in Self.windows(in: room) {
                    context.drawWindow(frame, radius: 12, artwork: artwork, ready: ready)
                }
            }
            CommunityBarImage(store: store, listing: listing)
                .scaleEffect(Self.zoom, anchor: look.showsEnd ? .topTrailing : .topLeading)
                .frame(width: size.width, alignment: look.showsEnd ? .topTrailing : .topLeading)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private static func windows(in room: CGRect) -> [(CGRect, SettingsDisplayPicture.Artwork)] {
        let (left, rest) = room.divided(atDistance: room.width * 0.56, from: .minXEdge)
        let right = rest.divided(atDistance: gap, from: .minXEdge).remainder
        let (top, lower) = right.divided(atDistance: (right.height - gap) / 2, from: .minYEdge)
        return [
            (left, .editor),
            (top, .reader),
            (lower.divided(atDistance: gap, from: .minYEdge).remainder, .landscape)
        ]
    }
}
