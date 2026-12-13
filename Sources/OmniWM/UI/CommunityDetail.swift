// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog
import SwiftUI

struct CommunityDetail: View {
    let catalog: CommunityCatalog
    let listing: CommunityListing

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !listing.previews.isEmpty {
                    CommunityPreviews(urls: listing.previews)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(listing.title).font(.title2.weight(.semibold))
                        reviewTag
                    }
                    Text(listing.subtitle).foregroundStyle(.secondary)
                    Text(listing.versionLine).font(.caption).foregroundStyle(.secondary)
                }
                Text(listing.details ?? listing.summary)
                    .fixedSize(horizontal: false, vertical: true)
                if !listing.capabilityLines.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("What it can do").font(.headline)
                        ForEach(listing.capabilityLines, id: \.self) { line in
                            Text("• \(line)").foregroundStyle(.secondary)
                        }
                    }
                }
                if let programs = listing.programs {
                    if !programs.isEmpty { CommunityProgramNotice(programs: programs) }
                } else {
                    CommunityProgramLabel(programs: nil)
                }
                actions
                if let problem = catalog.recipeProblem(listing) {
                    Text(problem).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                }
                if let reason = catalog.blockedUpdate(of: listing) {
                    Text("Can't update: \(reason)").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var reviewTag: some View {
        let tint: Color = listing.isOfficial ? .green : .orange
        return Text(listing.isOfficial ? "Official" : "Not reviewed")
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.18), in: .rect(cornerRadius: 4))
            .foregroundStyle(tint)
    }

    @ViewBuilder
    private var recipeActions: some View {
        if catalog.isActive(listing) {
            Button("Turn Off") { Task { await catalog.turnOff(listing) } }
        } else {
            Button("Turn On") { Task { await catalog.requestTurnOn(listing) } }
                .buttonStyle(.borderedProminent)
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if catalog.awaitsRecipeReview(listing) {
                Button("Review…") { Task { await catalog.requestTurnOn(listing) } }
                    .buttonStyle(.borderedProminent)
                Button("Keep Off") { Task { await catalog.turnOff(listing) } }
            } else {
                statusActions
            }
            if let url = listing.repositoryURL {
                Link("View on GitHub", destination: url)
            }
            if let package = listing.package, let report = CommunityCatalogSource.reportURL(for: package.id) {
                Link("Report…", destination: report)
            }
            if catalog.busy.contains(listing.id) {
                ProgressView().controlSize(.small)
            }
        }
        .disabled(catalog.busy.contains(listing.id))
    }

    @ViewBuilder
    private var statusActions: some View {
        switch catalog.status(of: listing) {
        case .available:
            availableActions
        case let .update(installed):
            updateActions(from: installed)
        case .installed:
            installedActions
        case let .otherCopy(from):
            Text(from.map { "A copy from \($0) is installed." } ?? "Your own copy with this name is installed.")
                .foregroundStyle(.secondary)
            if catalog.canReplace(listing) {
                Button("Replace…") { Task { await catalog.requestReplace(listing) } }
            }
            removeButton
        case let .incompatible(reason):
            Text(reason).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var availableActions: some View {
        if listing.package != nil || listing.kind != .flex {
            Button("Install") { Task { await catalog.requestInstall(listing) } }
                .buttonStyle(.borderedProminent)
        }
        if catalog.recipeRow(for: listing) != nil {
            Button("Remove from Config") { Task { await catalog.removeMissingRecipe(listing) } }
        }
    }

    private func updateActions(from installed: String) -> some View {
        HStack(spacing: 8) {
            Button(listing.version.map { "Update from \(installed) to \($0)" } ?? "Update") {
                Task { await catalog.requestUpdate(listing) }
            }
            .buttonStyle(.borderedProminent)
            removeButton
        }
    }

    @ViewBuilder
    private var installedActions: some View {
        if listing.kind == .flex {
            recipeActions
        } else if listing.kind == .app {
            Button("Open") { Task { await open(listing) } }
        } else if listing.kind != .widget {
            if catalog.isActive(listing) {
                Text("In Use").foregroundStyle(.secondary)
            } else {
                Button(listing.kind == .style ? "Use Style" : "Use Palette") {
                    Task { await catalog.use(listing) }
                }
            }
        }
        removeButton
    }

    private func open(_ listing: CommunityListing) async {
        guard await catalog.openApp?(listing.name) == true else {
            catalog.notice = "\(listing.name) couldn't open. Check that its files load."
            return
        }
    }

    @ViewBuilder
    private var removeButton: some View {
        if catalog.canRemove(listing) {
            Button("Remove", role: .destructive) { Task { await catalog.remove(listing) } }
        }
    }
}

private struct CommunityPreviews: View {
    let urls: [URL]
    @State private var page = 0

    var body: some View {
        VStack(spacing: 8) {
            AsyncImage(url: urls[min(page, urls.count - 1)]) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
            }
            .frame(maxHeight: 160)
            .clipShape(.rect(cornerRadius: 8))
            if urls.count > 1 {
                HStack(spacing: 6) {
                    ForEach(urls.indices, id: \.self) { index in
                        Button { page = index } label: {
                            Circle()
                                .fill(index == page ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                                .frame(width: 7, height: 7)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

extension CommunityListing {
    var subtitle: String {
        [kind.title, category?.rawValue, author, stars.map { "\($0) stars" }, origin]
            .compactMap(\.self)
            .joined(separator: " · ")
    }

    var versionLine: String {
        [
            version.map { "Version \($0)" },
            license,
            firstListedAt.map { "listed \($0.formatted(date: .abbreviated, time: .omitted))" },
            lastPublishedAt.map { "updated \($0.formatted(date: .abbreviated, time: .omitted))" }
        ]
        .compactMap(\.self)
        .joined(separator: " · ")
    }

    private var origin: String? {
        switch self {
        case .catalog: nil
        default: isOfficial ? "Official" : repositoryName
        }
    }
}

extension CatalogKind {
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
