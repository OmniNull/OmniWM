// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog
import SwiftUI

struct CommunityView: View {
    @State var catalog: CommunityCatalog
    @State private var addingRepository = false
    @State private var showsAllWarnings = false

    var body: some View {
        let results = catalog.results
        VStack(spacing: 0) {
            controls
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            Divider()
            banners
            HStack(spacing: 0) {
                list(results)
                    .frame(minWidth: 280, idealWidth: 340, maxWidth: 420)
                Divider()
                detail(results)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 760, minHeight: 480)
        .task { await catalog.load() }
        .onAppear { catalog.configuration.startObserving(for: .community) }
        .onDisappear { catalog.configuration.stopObserving(for: .community) }
        .onChange(of: catalog.kind) { catalog.category = nil }
        .sheet(isPresented: $addingRepository) { CommunityGitHubForm(catalog: catalog) }
        .sheet(item: $catalog.confirmingInstall) { listing in
            CommunityConfirmation(
                title: "Install \(listing.title)?", listing: listing,
                lines: listing.capabilityLines, intro: "It can:",
                note: nil, programs: catalog.programs(confirming: listing), action: "Install"
            ) { confirmed in
                if confirmed { Task { await catalog.install(listing) } } else { catalog.cancelConfirmation() }
            }
        }
        .sheet(item: $catalog.pendingUpdate) { pending in
            CommunityConfirmation(
                title: "Update \(pending.listing.title)\(pending.listing.version.map { " to \($0)" } ?? "")?",
                listing: pending.listing, lines: pending.addedCapabilities,
                intro: "This version can also:",
                note: pending.editedLocally
                    ? "You changed its files. Your copy is kept as a backup." : nil,
                hosts: pending.addedHosts,
                programs: pending.programs,
                action: "Update"
            ) { confirmed in
                if confirmed {
                    Task { await catalog.update(pending.listing, confirmedEdits: pending.editedLocally) }
                } else {
                    catalog.pendingUpdate = nil
                }
            }
        }
        .sheet(item: $catalog.confirmingRecipe) { confirmation in
            CommunityRecipeConfirmation(confirmation: confirmation) { confirmed in
                if confirmed { Task { await catalog.confirmRecipe(confirmation) } } else { catalog.cancelRecipe() }
            }
        }
        .sheet(item: $catalog.confirmingReplace) { listing in
            CommunityConfirmation(
                title: "Replace your copy of \(listing.title)?", listing: listing,
                lines: listing.capabilityLines, intro: "It can:",
                note: replacementNote(for: listing), programs: catalog.programs(confirming: listing), action: "Replace"
            ) { confirmed in
                if confirmed { Task { await catalog.replace(listing) } } else { catalog.cancelConfirmation() }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            TextField("Search names, descriptions, publishers and tags", text: $catalog.query)
                .textFieldStyle(.roundedBorder)
            Picker("Kind", selection: $catalog.kind) {
                Text("All Kinds").tag(CatalogKind?.none)
                Text("Styles").tag(CatalogKind?.some(.style))
                Text("Widgets").tag(CatalogKind?.some(.widget))
                Text("Palettes").tag(CatalogKind?.some(.palette))
                Text("Apps").tag(CatalogKind?.some(.app))
                Text("OmniFlex").tag(CatalogKind?.some(.flex))
            }
            .labelsHidden()
            .fixedSize()
            if !catalog.categories.isEmpty {
                Picker("Category", selection: $catalog.category) {
                    Text("All Categories").tag(CatalogCategory?.none)
                    ForEach(catalog.categories, id: \.self) { category in
                        Text(category.rawValue).tag(CatalogCategory?.some(category))
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            Toggle("Installed", isOn: $catalog.onlyInstalled).toggleStyle(.button)
            Toggle("Updates", isOn: $catalog.onlyUpdates).toggleStyle(.button)
            Picker("Sort", selection: $catalog.sort) {
                Text("Most Stars").tag(CommunityCatalog.Sort.stars)
                Text("Newest").tag(CommunityCatalog.Sort.newest)
                Text("Oldest").tag(CommunityCatalog.Sort.oldest)
                Text("Recently Updated").tag(CommunityCatalog.Sort.updated)
                Text("Name").tag(CommunityCatalog.Sort.name)
            }
            .labelsHidden()
            .fixedSize()
            Button("Add from GitHub…") { addingRepository = true }
            Button("Check for Updates", systemImage: "arrow.clockwise") { Task { await catalog.reload() } }
                .labelStyle(.iconOnly)
                .help("Check for Updates")
                .disabled(catalog.loading)
        }
    }

    @ViewBuilder
    private var banners: some View {
        let removed = catalog.removedInstalled
        if !removed.isEmpty {
            let critical = removed.contains { $0.critical }
            CommunityBanner(
                symbol: critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill",
                tint: critical ? .red : .orange,
                text: removed.count == 1
                    ? "1 installed package was removed from the catalog."
                    : "\(removed.count) installed packages were removed from the catalog.",
                actionTitle: "Show",
                action: { catalog.showRemoved() }
            )
        }
        if showsListings {
            if let deferred = deferredText {
                CommunityBanner(symbol: "clock", tint: .orange, text: deferred)
            }
            if let problem = catalog.problem {
                CommunityBanner(symbol: "exclamationmark.triangle", tint: .orange, text: problem)
            }
            let warnings = catalog.styleWarnings
            if !warnings.isEmpty {
                CommunityBanner(
                    symbol: "exclamationmark.triangle", tint: .orange,
                    text: Self.warningText(warnings, showingAll: showsAllWarnings),
                    actionTitle: warnings.count > Self
                        .shownWarnings ? (showsAllWarnings ? "Show Less" : "Show All") : nil,
                    action: { showsAllWarnings.toggle() }
                )
            }
        }
        if let notice = catalog.notice {
            CommunityBanner(symbol: "info.circle", tint: .secondary, text: notice, dismiss: { catalog.notice = nil })
        }
    }

    @ViewBuilder
    private func list(_ results: [CommunityListing]) -> some View {
        let removed = catalog.removedResults
        if results.isEmpty, removed.isEmpty {
            if catalog.loading, !showsListings {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !showsListings, let reason = catalog.problem ?? catalog.styleWarnings.first ?? deferredText {
                ContentUnavailableView("Community Unavailable", systemImage: "storefront", description: Text(reason))
            } else {
                ContentUnavailableView.search
            }
        } else {
            List(selection: $catalog.selection) {
                if !removed.isEmpty {
                    Section("Removed from the catalog") {
                        ForEach(removed) { entry in
                            CommunityRemovedRow(catalog: catalog, entry: entry).selectionDisabled()
                        }
                    }
                }
                ForEach(results) { listing in
                    CommunityRow(listing: listing, status: catalog.status(of: listing))
                }
            }
            .listStyle(.inset)
        }
    }

    @ViewBuilder
    private func detail(_ results: [CommunityListing]) -> some View {
        if let selection = catalog.selection, let listing = results.first(where: { $0.id == selection }) {
            CommunityDetail(catalog: catalog, listing: listing)
                .id(listing.id)
        } else {
            ContentUnavailableView("Select a Package", systemImage: "shippingbox")
        }
    }

    private func replacementNote(for listing: CommunityListing) -> String {
        guard case let .otherCopy(from?) = catalog.status(of: listing) else {
            return "Your current copy moves to the .backups folder in your shell folder."
        }
        return "Your current copy, from \(from), moves to the .backups folder in your shell folder."
    }

    private var showsListings: Bool {
        !catalog.sorted.isEmpty || !catalog.removedResults.isEmpty
    }

    private var deferredText: String? {
        let deferred = catalog.deferredSources
        guard let until = deferred.map(\.until).max() else { return nil }
        let sources = deferred.count == 1 ? "\(deferred[0].repository) wasn't" : "\(deferred.count) sources weren't"
        let time = until.formatted(date: .omitted, time: .shortened)
        return "GitHub is limiting requests, so \(sources) checked. Try again after \(time)."
    }

    private static let shownWarnings = 3

    private static func warningText(_ warnings: [String], showingAll: Bool) -> String {
        guard !showingAll, warnings.count > shownWarnings else { return warnings.joined(separator: "\n") }
        let shown = warnings.prefix(shownWarnings).joined(separator: "\n")
        return "\(shown)\nand \(warnings.count - shownWarnings) more"
    }
}

private struct CommunityConfirmation: View {
    let title: String
    let listing: CommunityListing
    let lines: [String]
    let intro: String
    let note: String?
    var hosts: [ShellNetworkHostDelta.Change] = []
    var programs: [String] = []
    let action: String
    let finish: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Text(listing.subtitle).font(.caption).foregroundStyle(.secondary)
            if let repository = listing.repositoryName {
                Text("From \(repository)").font(.caption).foregroundStyle(.secondary)
            }
            if !listing.isOfficial {
                Text("Not reviewed: nobody at OmniWM checked this package.")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(intro).font(.callout)
                    ForEach(lines, id: \.self) { Text("• \($0)").foregroundStyle(.secondary) }
                }
            }
            if !hosts.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("New network access, asked the first time it's used:").font(.callout)
                    ForEach(hosts, id: \.principal) { change in
                        Text("• \(Self.label(change.principal)): \(change.added.joined(separator: ", "))")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if !programs.isEmpty { CommunityProgramNotice(programs: programs) }
            if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { finish(false) }.keyboardShortcut(.cancelAction)
                Button(action) { finish(true) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private static func label(_ principal: ShellWidgetPrincipal) -> String {
        switch principal.role {
        case .root: "\(principal.name) (style)"
        case .bar: "\(principal.name) (bar)"
        case .component: "\(principal.name) (widget)"
        }
    }
}

private struct CommunityGitHubForm: View {
    let catalog: CommunityCatalog
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add from GitHub").font(.headline)
            Text("Paste a public repository’s main page, such as https://github.com/owner/repository.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                TextField("https://github.com/owner/repository", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(load)
                if catalog.browsing { ProgressView().controlSize(.small) }
            }
            if let problem = catalog.browseProblem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Load", action: load)
                    .keyboardShortcut(.defaultAction)
                    .disabled(catalog.browsing || trimmed.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onDisappear { catalog.cancelBrowse() }
    }

    private var trimmed: String {
        address.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func load() {
        guard !catalog.browsing, !trimmed.isEmpty else { return }
        let address = trimmed
        Task { if await catalog.addRepository(address) { dismiss() } }
    }
}

private struct CommunityBanner: View {
    let symbol: String
    let tint: Color
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let actionTitle, let action {
                Button(actionTitle, action: action).controlSize(.small)
            }
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Dismiss")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(tint.opacity(0.12))
    }
}

private struct CommunityRemovedRow: View {
    let catalog: CommunityCatalog
    let entry: CommunityCatalog.RemovedEntry

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: entry.critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle")
                .foregroundStyle(entry.critical ? .red : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).fontWeight(.medium)
                Text(entry.reason).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Remove", role: .destructive) { Task { await catalog.remove(entry) } }
                .controlSize(.small)
                .disabled(catalog.busy.contains(entry.id))
        }
        .padding(.vertical, 3)
    }
}

private struct CommunityRow: View {
    let listing: CommunityListing
    let status: CommunityCatalog.Status

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(listing.title).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 0)
                switch status {
                case .update:
                    Text("Update").font(.caption).foregroundStyle(.tint)
                case .installed:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary)
                case let .otherCopy(from):
                    Text(from == nil ? "Your Copy" : "Other Copy").font(.caption).foregroundStyle(.secondary)
                case .available,
                     .incompatible:
                    EmptyView()
                }
            }
            Text(listing.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            CommunityProgramLabel(programs: listing.programs)
        }
        .padding(.vertical, 3)
    }
}
