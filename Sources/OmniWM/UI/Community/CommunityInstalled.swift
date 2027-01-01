// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog
import SwiftUI

struct CommunityInstalled: View {
    let store: CommunityStore

    var body: some View {
        let things = store.listings
        VStack(alignment: .leading, spacing: 22) {
            group("In use", things.filter(store.catalog.isInUse))
            group("Not in use", things.filter { !store.catalog.isInUse($0) })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func group(_ title: String, _ things: [CommunityListing]) -> some View {
        if !things.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text(title).font(.system(size: 15, weight: .bold, design: .rounded)).padding(.leading, 4)
                VStack(spacing: 0) {
                    ForEach(things) { listing in
                        if listing.id != things.first?.id { Divider().padding(.leading, 68) }
                        CommunityInstalledRow(store: store, listing: listing).transition(.opacity)
                    }
                }
                .background(.primary.opacity(0.055))
                .clipShape(.rect(cornerRadius: 22, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.primary.opacity(0.07))
                }
            }
        }
    }
}

private struct CommunityInstalledRow: View {
    let store: CommunityStore
    let listing: CommunityListing
    @State private var isHovered = false

    private var catalog: CommunityCatalog {
        store.catalog
    }

    var body: some View {
        HStack(spacing: 14) {
            CommunityTile(look: CommunityLook(for: listing, in: catalog), side: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(listing.title).font(.system(size: 15, weight: .semibold))
                Text(origin).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: 270, alignment: .leading)
            state.font(.system(size: 13.5, weight: .semibold)).frame(minWidth: 150, alignment: .leading)
            Spacer(minLength: 0)
            if catalog.busy.contains(listing.id) { ProgressView().controlSize(.small) }
            action
            if let sponsor = catalog.sponsor(of: listing) {
                CommunitySponsorButton(store: store, sponsor: sponsor, isSmall: true)
            }
            Button("Remove") { Task { await store.remove(listing) } }.buttonStyle(CommunityRemoveStyle())
                .padding(.leading, 10)
        }
        .disabled(store.isWorking || catalog.busy.contains(listing.id))
        .padding(.leading, 14).padding(.trailing, 10).frame(height: 62)
        .background { background }
        .onHover { isHovered = $0 }
        .contextMenu { CommunityMenu(store: store, listing: listing) }
    }

    private var background: some View {
        Color.primary.opacity(isHovered ? 0.05 : 0).contentShape(.rect)
            .onTapGesture { store.open(listing, from: CommunityBlock.pointer) }
    }

    private var origin: String {
        let maker = listing.isOfficial ? listing.author.flatMap {
            $0 == ShellGitHubStyleSource.officialOwner ? "OmniWM" : $0
        } : listing.owner
        return [listing.kind.shortTitle, maker.map { "by \($0)" }].compactMap(\.self).joined(separator: " ")
    }

    @ViewBuilder
    private var state: some View {
        if listing.kind == .flex {
            let isOn = catalog.isActive(listing)
            HStack(spacing: 9) {
                Toggle("", isOn: Binding { isOn } set: { wanted in
                    Task { wanted ? await catalog.requestTurnOn(listing) : await catalog.turnOff(listing) }
                })
                .labelsHidden().toggleStyle(.switch)
                Text(isOn ? "Turned on" : "Turned off")
            }
        } else if catalog.isInUse(listing) {
            Label(
                listing.kind == .style ? "Your style" : listing.kind == .palette ? "Your colors"
                    : catalog.isOnBar(listing) ? "On your bar" : "In a drawer or island",
                systemImage: "checkmark.circle.fill"
            )
            .foregroundStyle(SettingsTint.mint.color)
        }
    }

    @ViewBuilder
    private var action: some View {
        if catalog.awaitsRecipeReview(listing) {
            button("Review…", isProminent: true) { await catalog.requestTurnOn(listing) }
        } else if case .update = catalog.status(of: listing) {
            button(listing.updateTitle, isProminent: true) { await catalog.requestUpdate(listing) }
        } else if !catalog.isInUse(listing) {
            switch listing.kind {
            case .widget: button("Add to My Bar") { await store.use(listing) }
            case .style: button("Use") { await store.use(listing) }
            case .palette: button("Use") { await catalog.use(listing) }
            case .app: button("Open") { await store.open(app: listing) }
            case .flex: EmptyView()
            }
        }
    }

    private func button(
        _ title: String, isProminent: Bool = false, _ action: @escaping () async -> Void
    ) -> some View {
        Button(title) { Task { await action() } }
            .buttonStyle(CommunityButtonStyle(isProminent: isProminent, height: 30)).fixedSize()
    }
}

struct CommunityRemoveStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(isHovered ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 10).frame(height: 30)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.rect)
            .onHover { isHovered = $0 }
    }
}

struct CommunitySponsorButton: View {
    private static let pink = Color(rgb: 0xED4D8C)

    let store: CommunityStore
    let sponsor: CommunitySponsor
    var isSmall = false
    @State private var isAsking = false

    var body: some View {
        Button {
            isAsking = true
            Task {
                await store.sponsor(sponsor)
                isAsking = false
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "heart.fill").font(.system(size: isSmall ? 11.5 : 13, weight: .bold))
                    .foregroundStyle(Self.pink)
                Text(isSmall ? "Sponsor" : "Sponsor \(sponsor.name) on GitHub")
                    .font(.system(size: isSmall ? 13 : 14, weight: .semibold))
            }
            .padding(.horizontal, isSmall ? 12 : 15).frame(height: isSmall ? 30 : 36)
            .background(
                isSmall ? AnyShapeStyle(.primary.opacity(0.07)) : AnyShapeStyle(Self.pink.opacity(0.14)), in: .capsule
            )
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(isAsking)
        .help("Opens \(sponsor.name)’s page on GitHub Sponsors")
    }
}
