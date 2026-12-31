// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct CommunityReviewSheet: View {
    let store: CommunityStore
    let review: CommunityCatalog.Review
    @State private var approved: Set<CommunityListing.ID> = []

    private var items: [CommunityCatalog.PreparedPackage] {
        review.items.filter(\.needsApproval)
    }

    var body: some View {
        let isSingle = items.count == 1
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 26, weight: .bold, design: .rounded))
            if items.count > 1 {
                Text("Say yes to each one you want.").font(.system(size: 14.5)).foregroundStyle(.secondary).padding(
                    .top,
                    4
                )
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items, id: \.listing.id) { item in
                        CommunityReviewRow(
                            item: item, look: CommunityLook(for: item.listing, in: store.catalog),
                            isApproved: isSingle ? nil : approved.contains(item.listing.id)
                        ) {
                            withAnimation(.snappy) { approved.formSymmetricDifference([item.listing.id]) }
                        }
                        .padding(.bottom, 12)
                    }
                    ForEach(review.failures) { failure in
                        CommunityNotice(
                            symbol: "exclamationmark.triangle.fill", tint: .orange,
                            text: "\(failure.listing.title) can’t be added now. \(failure.message)"
                        )
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 440)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 20)
            HStack(spacing: 10) {
                Text(footnote).font(.system(size: 13)).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { store.cancelReview() }.buttonStyle(CommunityButtonStyle(height: 38))
                    .keyboardShortcut(.cancelAction)
                Button(action(isSingle: isSingle)) {
                    let yes = isSingle ? Set(items.map(\.listing.id)) : approved
                    Task { await store.finish(review, approved: yes) }
                }
                .buttonStyle(CommunityButtonStyle(isProminent: true, height: 38))
                .disabled(!isSingle && approved.isEmpty && !hasOther)
            }
            .padding(.top, 10)
        }
        .padding(28)
        .frame(width: 600)
    }

    private var hasOther: Bool {
        review.items.contains { !$0.needsApproval }
    }

    private var title: String {
        guard items.count != 1 else { return "Add \(items[0].listing.title)?" }
        return items.isEmpty ? "Something is missing" : "Add these \(items.count) things?"
    }

    private var footnote: String {
        let left = items.count - approved.count
        guard items.count > 1, !approved.isEmpty, left > 0 else { return "" }
        return left == 1 ? "One stays out." : "\(left) stay out."
    }

    private func action(isSingle: Bool) -> String {
        if store.pending != nil { return isSingle ? "Add to My Bar" : "Use This Bar" }
        return approved.isEmpty ? "Add" : "Add \(approved.count)"
    }
}

private struct CommunityReviewRow: View {
    let item: CommunityCatalog.PreparedPackage
    let look: CommunityLook
    let isApproved: Bool?
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 14) {
                CommunityTile(look: look)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.listing.title).font(.system(size: 16, weight: .bold))
                    Text([item.listing.kind.title, item.listing.version].compactMap(\.self).joined(separator: ", "))
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let isApproved {
                    Button(action: toggle) {
                        if isApproved { Label("Yes", systemImage: "checkmark") }
                        else { Text("Yes, Add It") }
                    }
                    .buttonStyle(CommunityButtonStyle(isProminent: isApproved))
                    .fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 9) {
                ForEach(item.facts) { CommunityFactRow(fact: $0) }
                if !item.programs.isEmpty {
                    Text(item.programs.joined(separator: "\n")).font(.system(.body, design: .monospaced))
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, 13)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.055), in: .rect(cornerRadius: 20, style: .continuous))
    }
}
