// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog
import SwiftUI

struct CommunityView: View {
    @State var catalog: CommunityCatalog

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
        .sheet(item: $catalog.confirmingInstall) { package in
            CommunityConfirmation(
                title: String(localized: "Install \(package.title)?"), package: package,
                lines: package.capabilityLines, intro: String(localized: "It can:"),
                note: nil, action: String(localized: "Install")
            ) { confirmed in
                if confirmed { Task { await catalog.install(package) } } else { catalog.confirmingInstall = nil }
            }
        }
        .sheet(item: $catalog.pendingUpdate) { pending in
            CommunityConfirmation(
                title: String(localized: "Update \(pending.package.title) to \(pending.package.version)?"),
                package: pending.package, lines: pending.addedCapabilities,
                intro: String(localized: "This version can also:"),
                note: pending.editedLocally
                    ? String(localized: "You changed its files. Your copy is kept as a backup.") : nil,
                action: String(localized: "Update")
            ) { confirmed in
                if confirmed {
                    Task { await catalog.update(pending.package, confirmedEdits: pending.editedLocally) }
                } else {
                    catalog.pendingUpdate = nil
                }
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
                    ? String(localized: "1 installed package was removed from the catalog.")
                    : String(localized: "\(removed.count) installed packages were removed from the catalog."),
                actionTitle: String(localized: "Show"),
                action: { catalog.showRemoved() }
            )
        }
        if let problem = catalog.problem, catalog.index != nil {
            CommunityBanner(symbol: "exclamationmark.triangle", tint: .orange, text: problem)
        }
        if let notice = catalog.notice {
            CommunityBanner(symbol: "info.circle", tint: .secondary, text: notice, dismiss: { catalog.notice = nil })
        }
    }

    @ViewBuilder
    private func list(_ results: [CatalogPackage]) -> some View {
        let removed = catalog.removedResults
        if let problem = catalog.problem, catalog.index == nil {
            ContentUnavailableView("Community Unavailable", systemImage: "storefront", description: Text(problem))
        } else if catalog.loading, catalog.index == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if results.isEmpty, removed.isEmpty {
            ContentUnavailableView.search
        } else {
            List(selection: $catalog.selection) {
                if !removed.isEmpty {
                    Section("Removed from the catalog") {
                        ForEach(removed) { entry in
                            CommunityRemovedRow(catalog: catalog, entry: entry).selectionDisabled()
                        }
                    }
                }
                ForEach(results, id: \.id) { package in
                    CommunityRow(package: package, status: catalog.status(of: package))
                }
            }
            .listStyle(.inset)
        }
    }

    @ViewBuilder
    private func detail(_ results: [CatalogPackage]) -> some View {
        if let selection = catalog.selection, let package = results.first(where: { $0.id == selection }) {
            CommunityDetail(catalog: catalog, package: package)
                .id(package.id)
        } else {
            ContentUnavailableView("Select a Package", systemImage: "shippingbox")
        }
    }
}

private struct CommunityConfirmation: View {
    let title: String
    let package: CatalogPackage
    let lines: [String]
    let intro: String
    let note: String?
    let action: String
    let finish: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Text(package.subtitle).font(.caption).foregroundStyle(.secondary)
            Text("From \(package.repository.fullName)").font(.caption).foregroundStyle(.secondary)
            Text("Not reviewed: nobody at OmniWM checked this package.")
                .font(.callout)
                .foregroundStyle(.orange)
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(intro).font(.callout)
                    ForEach(lines, id: \.self) { Text("• \($0)").foregroundStyle(.secondary) }
                }
            }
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
    let package: CatalogPackage
    let status: CommunityCatalog.Status

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(package.title).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 0)
                if case .update = status {
                    Text("Update").font(.caption).foregroundStyle(.tint)
                } else if status == .installed {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary)
                }
            }
            Text(package.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.vertical, 3)
    }
}

private struct CommunityDetail: View {
    let catalog: CommunityCatalog
    let package: CatalogPackage

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                preview
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(package.title).font(.title2.weight(.semibold))
                        Text("Not reviewed")
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.orange.opacity(0.18), in: .rect(cornerRadius: 4))
                            .foregroundStyle(.orange)
                    }
                    Text(package.subtitle).foregroundStyle(.secondary)
                    Text(package.versionLine).font(.caption).foregroundStyle(.secondary)
                }
                Text(package.description ?? package.summary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("What it can do").font(.headline)
                    ForEach(package.capabilityLines, id: \.self) { line in
                        Text("• \(line)").foregroundStyle(.secondary)
                    }
                }
                actions
                if let reason = catalog.blockedUpdate(of: package) {
                    Text("Can't update to \(package.version): \(reason)").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let url = package.previews.first {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
            }
            .frame(maxHeight: 160)
            .clipShape(.rect(cornerRadius: 8))
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            switch catalog.status(of: package) {
            case .available:
                Button("Install") { catalog.requestInstall(package) }
                    .buttonStyle(.borderedProminent)
            case let .update(installed):
                Button("Update from \(installed) to \(package.version)") {
                    Task { await catalog.requestUpdate(package) }
                }
                .buttonStyle(.borderedProminent)
                removeButton
            case .installed:
                if package.kind != .widget {
                    if catalog.isActive(package) {
                        Text("In Use").foregroundStyle(.secondary)
                    } else {
                        Button(package.kind == .style ? "Use Style" : "Use Palette") {
                            Task { await catalog.use(package) }
                        }
                    }
                }
                removeButton
            case .otherCopy:
                Text("A copy with this name is already installed from elsewhere.").foregroundStyle(.secondary)
            case let .incompatible(reason):
                Text(reason).foregroundStyle(.secondary)
            }
            if let url = package.repositoryURL {
                Link("View on GitHub", destination: url)
            }
            if catalog.busy.contains(package.id) {
                ProgressView().controlSize(.small)
            }
        }
        .disabled(catalog.busy.contains(package.id))
    }

    private var removeButton: some View {
        Button("Remove", role: .destructive) { Task { await catalog.remove(package) } }
    }
}

extension CatalogPackage {
    var subtitle: String {
        [kind.title, category.rawValue, author, String(localized: "\(stars) stars")]
            .compactMap(\.self)
            .joined(separator: " · ")
    }

    var versionLine: String {
        let listed = firstListedAt.formatted(date: .abbreviated, time: .omitted)
        let updated = lastPublishedAt.formatted(date: .abbreviated, time: .omitted)
        return String(localized: "Version \(version) · \(license) · listed \(listed) · updated \(updated)")
    }

    var repositoryURL: URL? {
        guard repository.id != 0 else { return nil }
        let tree = path.isEmpty ? "" : "/tree/\(commit)/\(path)"
        return URL(string: "https://github.com/\(repository.fullName)\(tree)")
    }
}

extension CatalogKind {
    var title: String {
        switch self {
        case .style: String(localized: "Style")
        case .widget: String(localized: "Widget")
        case .palette: String(localized: "Palette")
        }
    }
}
