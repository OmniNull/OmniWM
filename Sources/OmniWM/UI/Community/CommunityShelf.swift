// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct CommunityShelf: View {
    let store: CommunityStore
    let plan: CommunityBoard.Plan
    @State private var visible: ClosedRange<CGFloat> = 0 ... 1200
    @State private var noticesHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                CommunityNotices(store: store)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { noticesHeight = $0 }
                if store.shelf == .installed, !plan.blocks.isEmpty { CommunityInstalled(store: store) }
                else if plan.blocks.isEmpty { empty.frame(height: 320) }
                else {
                    CommunityBoard(
                        store: store, plan: plan,
                        visible: visible.lowerBound - noticesHeight ... visible.upperBound - noticesHeight
                    )
                }
            }
            .padding(.top, 2)
            .padding(.bottom, 90)
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
        .onScrollGeometryChange(for: ClosedRange<CGFloat>.self) { geometry in
            let top = geometry.visibleRect.minY, height = max(1, geometry.visibleRect.height)
            let step = CommunityBoard.rowHeight * 2
            return (top / step).rounded(.down) * step - height ... ((top + height) / step).rounded(.up) * step + height
        } action: { visible = $1 }
    }

    @ViewBuilder
    private var empty: some View {
        let catalog = store.catalog
        if catalog.loading, catalog.sorted.isEmpty {
            ProgressView("Getting the community’s things…")
        } else if catalog.sorted.isEmpty {
            ContentUnavailableView(
                "Nothing to Show", systemImage: "wifi.slash",
                description: Text(
                    catalog
                        .problem ?? "Check your connection, then choose Check Again under the three dots."
                )
            )
        } else if catalog.onlyUpdates {
            ContentUnavailableView {
                Label("Everything Is Up to Date", systemImage: "checkmark.circle")
            } actions: {
                Button("Show All") { withAnimation(.snappy) { catalog.onlyUpdates = false } }
                    .buttonStyle(CommunityButtonStyle())
            }
        } else if store.shelf == .installed {
            ContentUnavailableView(
                "Nothing Installed Yet", systemImage: "square.grid.2x2",
                description: Text("What you add shows up here, with its updates.")
            )
        } else {
            ContentUnavailableView.search
        }
    }
}
