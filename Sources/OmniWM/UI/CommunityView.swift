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
        .alert(
            "Update \(catalog.confirming?.title ?? "")?",
            isPresented: Binding(get: { catalog.confirming != nil }, set: { if !$0 { catalog.confirming = nil } }),
            presenting: catalog.confirming
        ) { package in
            Button("Back Up and Update") { Task { await catalog.update(package, confirmedEdits: true) } }
            Button("Cancel", role: .cancel) { catalog.confirming = nil }
        } message: { _ in
            Text("You changed its files. The current copy is kept as a backup.")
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
    private func list(_ results: [CatalogPackage]) -> some View {
        if let problem = catalog.problem, catalog.index == nil {
            ContentUnavailableView("Community Unavailable", systemImage: "storefront", description: Text(problem))
        } else if catalog.loading, catalog.index == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if results.isEmpty {
            ContentUnavailableView.search
        } else {
            List(results, id: \.id, selection: $catalog.selection) { package in
                CommunityRow(package: package, status: catalog.status(of: package))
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
                if let notice = catalog.notice {
                    Text(notice).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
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
                Button("Install") { Task { await catalog.install(package) } }
                    .buttonStyle(.borderedProminent)
            case let .update(installed):
                Button("Update from \(installed) to \(package.version)") {
                    Task { await catalog.requestUpdate(package) }
                }
                .buttonStyle(.borderedProminent)
                removeButton
            case .installed:
                if package.kind == .style {
                    if catalog.isActive(package) {
                        Text("In Use").foregroundStyle(.secondary)
                    } else {
                        Button("Use Style") { Task { await catalog.use(package) } }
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

    var capabilityLines: [String] {
        var lines: [String] = switch kind {
        case .style: [
                String(localized: "Window and workspace actions"),
                String(localized: "Clipboard and files you pick or drop"),
                String(localized: "Opens links")
            ]
        case .widget: [String(localized: "Window and workspace actions")]
        }
        if kind == .widget, capabilities.files {
            lines.append(String(localized: "Files you pick or drop"))
            lines.append(String(localized: "Opens links"))
        }
        if kind == .widget, capabilities.clipboard { lines.append(String(localized: "Clipboard")) }
        for host in capabilities.network {
            lines.append(String(localized: "Network: \(host), after you allow it"))
        }
        return lines
    }
}

extension CatalogKind {
    var title: String {
        switch self {
        case .style: String(localized: "Style")
        case .widget: String(localized: "Widget")
        }
    }
}
