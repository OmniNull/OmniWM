// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct ExploreView: View {
    static let size = NSSize(width: 980, height: 652)
    private static let margin: CGFloat = 32
    private static let spacing: CGFloat = 16

    let groups: () -> [ExploreGroup]
    let open: (ExploreTarget) -> Void
    let done: () -> Void

    static func cardWidth(columns: Int) -> CGFloat {
        (size.width - margin * 2 - spacing * CGFloat(columns - 1)) / CGFloat(columns)
    }

    var body: some View {
        ScaledPage(natural: Self.size) { page(groups()) }
    }

    func page(_ groups: [ExploreGroup]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("See what OmniWM can do").font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text("You don’t need any of this to start. Try what looks useful.")
                .font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 4)
            HStack(alignment: .top, spacing: Self.spacing) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(group.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                        ForEach(group.cards) {
                            ExploreCardView(card: $0, open: open).frame(height: ExploreCardView.height)
                        }
                    }
                    .frame(width: Self.cardWidth(columns: groups.count), alignment: .topLeading)
                }
            }
            .padding(.top, 20)
            Spacer(minLength: 12)
            HStack {
                Text("You find this page again in OmniWM’s menu, under More.").font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 12)
                WelcomeMainButton(title: "Done", action: done)
            }
        }
        .padding(EdgeInsets(top: 40, leading: Self.margin, bottom: 24, trailing: Self.margin))
    }
}

struct ExploreCardView: View {
    static let height: CGFloat = 104

    let card: ExploreCard
    let open: (ExploreTarget) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: card.icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(card.tint.badge, in: .rect(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(card.title).font(.system(size: 14, weight: .semibold))
                Text(card.text).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    if let keys = card.keys {
                        Text(keys).font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.primary.opacity(0.09), in: .rect(cornerRadius: 6))
                    }
                    Spacer(minLength: 0)
                    if let button = card.button {
                        Button(button.title) { open(button.target) }.buttonBorderShape(.capsule).controlSize(.small)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .topLeading)
        .settingsPanel(cornerRadius: 14)
    }
}
