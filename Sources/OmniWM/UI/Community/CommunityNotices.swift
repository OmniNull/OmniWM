// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct CommunityNotices: View {
    private static let shownWarnings = 3

    let store: CommunityStore
    @State private var showsAllWarnings = false

    var body: some View {
        let catalog = store.catalog
        VStack(spacing: 0) {
            ForEach(catalog.removedInstalled) { entry in
                CommunityNotice(
                    symbol: entry.critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill",
                    tint: entry.critical ? .red : .orange,
                    text: "\(entry.name) was taken out of the community. \(entry.reason)", action: "Remove"
                ) { Task { await store.remove(entry) } }
                    .disabled(store.isWorking || catalog.busy.contains(entry.id))
            }
            if let limited { CommunityNotice(symbol: "clock", tint: .orange, text: limited) }
            if let problem = catalog.problem, !catalog.sorted.isEmpty {
                CommunityNotice(symbol: "exclamationmark.triangle.fill", tint: .orange, text: problem)
            }
            if !catalog.styleWarnings.isEmpty { warnings(catalog.styleWarnings) }
            if store.shelf == .installed, catalog.updateCount > 0 {
                CommunityNotice(
                    symbol: "arrow.down.circle.fill", tint: .accentColor,
                    text: catalog.updateCount == 1 ? "One has an update." : "\(catalog.updateCount) have updates.",
                    action: catalog.onlyUpdates ? "Show All" : "Show Only Those"
                ) { withAnimation(.snappy) { catalog.onlyUpdates.toggle() } }
            }
            ForEach(
                (store.done?.recipes ?? []).compactMap(catalog.listing)
                    .filter { !catalog.isActive($0) }
            ) { recipe in
                CommunityNotice(
                    symbol: "bolt.fill", tint: .orange,
                    text: "The recipe for \(recipe.title) is still turned off. Its widget may stay empty until you turn it on.",
                    action: "Turn On…"
                ) { Task { await catalog.requestTurnOn(recipe) } }
            }
            if let notice = catalog.notice {
                CommunityNotice(symbol: "info.circle.fill", tint: .accentColor, text: notice, dismiss: {
                    catalog.notice = nil
                })
            }
        }
        .animation(.snappy, value: catalog.notice)
    }

    private func warnings(_ all: [String]) -> some View {
        let isLong = all.count > Self.shownWarnings
        let shown = isLong && !showsAllWarnings ? Array(all.prefix(Self.shownWarnings)) : all
        return CommunityNotice(
            symbol: "exclamationmark.triangle.fill", tint: .orange, text: shown.joined(separator: "\n"),
            action: isLong ? showsAllWarnings ? "Show Less" : "Show All" : nil
        ) { showsAllWarnings.toggle() }
    }

    private var limited: String? {
        let deferred = store.catalog.deferredSources
        guard let until = deferred.map(\.until).max() else { return nil }
        let sources = deferred.count == 1 ? "\(deferred[0].repository) wasn’t" : "\(deferred.count) sources weren’t"
        let time = until.formatted(date: .omitted, time: .shortened)
        return "GitHub is limiting requests, so \(sources) checked. Try again after \(time)."
    }
}

struct CommunityNotice: View {
    let symbol: String
    let tint: Color
    let text: String
    var action: String?
    var perform: () -> Void = {}
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let action {
                Button(action, action: perform).buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(.tint)
            }
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark").fontWeight(.bold).foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help("Dismiss")
            }
        }
        .font(.system(size: 13.5, weight: .medium))
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(tint.opacity(0.12), in: .rect(cornerRadius: 16, style: .continuous))
        .padding(.bottom, 12)
    }
}
