// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog
import SwiftUI

struct CommunityInside: View {
    let store: CommunityStore
    let listing: CommunityListing

    var body: some View {
        Button { withAnimation(.snappy) { store.isInside = false } } label: {
            Label(listing.title, systemImage: "chevron.left").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .padding(.top, 4).padding(.trailing, 36)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let details = listing.details, details != listing.summary {
                    Text(details).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                }
                section("What it can do", listing.capabilityLines)
                if let programs = listing.programs, !programs.isEmpty {
                    section("Programs it runs", programs + ShellPackagePrograms.warnings)
                }
                section("About", about)
                if !listing.tags.isEmpty { section("Tags", [listing.tags.joined(separator: ", ")]) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 18)
            .textSelection(.enabled)
        }
        .scrollIndicators(.never)
        HStack(spacing: 18) {
            if let url = listing.repositoryURL { Link("View on GitHub", destination: url) }
            if let package = listing.package, let report = CommunityCatalogSource.reportURL(for: package.id) {
                Link("Report…", destination: report)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 14, weight: .semibold))
        .padding(.top, 14)
    }

    @ViewBuilder
    private func section(_ title: String, _ lines: [String]) -> some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                ForEach(lines, id: \.self) { Text($0).font(.system(size: 14)).fixedSize(
                    horizontal: false,
                    vertical: true
                ) }
            }
        }
    }

    private var about: [String] {
        let day = Date.FormatStyle(date: .abbreviated, time: .omitted)
        return [
            [listing.kind.title, listing.category?.rawValue].compactMap(\.self).joined(separator: ", "),
            listing.version.map { "Version \($0)" }, listing.license.map { "License \($0)" },
            listing.stars.flatMap { $0 == 0 ? nil : $0 == 1 ? "1 star on GitHub" : "\($0) stars on GitHub" },
            listing.firstListedAt.map { "Listed \($0.formatted(day))" },
            listing.lastPublishedAt.map { "Updated \($0.formatted(day))" },
            listing.repositoryName.map { "From \($0)" }
        ].compactMap(\.self)
    }
}

extension CatalogKind {
    var shortTitle: String {
        self == .flex ? "Recipe" : title
    }

    var title: String {
        switch self {
        case .style: "Style"
        case .widget: "Widget"
        case .palette: "Palette"
        case .app: "App"
        case .flex: "OmniFlex Recipe"
        }
    }
}
