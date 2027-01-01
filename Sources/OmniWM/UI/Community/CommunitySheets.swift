// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct CommunitySheets: ViewModifier {
    @Bindable var store: CommunityStore

    func body(content: Content) -> some View {
        @Bindable var catalog = store.catalog
        content
            .sheet(isPresented: $store.isAddingRepository) { CommunityRepositorySheet(store: store) }
            .sheet(item: Binding { store.question } set: { if $0 == nil { store.cancelReview() } }) { review in
                CommunityReviewSheet(store: store, review: review)
            }
            .sheet(item: $catalog.pendingUpdate) { pending in
                CommunityQuestion(update: pending, in: catalog) { isConfirmed in
                    if isConfirmed {
                        Task { await catalog.update(pending.listing, confirmedEdits: pending.editedLocally) }
                    } else {
                        catalog.pendingUpdate = nil
                    }
                }
            }
            .sheet(item: $catalog.confirmingReplace) { listing in
                CommunityQuestion(replacing: listing, in: catalog) { isConfirmed in
                    if isConfirmed { Task { await catalog.replace(listing) } } else { catalog.cancelConfirmation() }
                }
            }
            .sheet(item: $catalog.confirmingRecipe) { confirmation in
                CommunityQuestion(recipe: confirmation, in: catalog) { isConfirmed in
                    if isConfirmed { Task { await catalog.confirmRecipe(confirmation) } }
                    else { catalog.cancelRecipe() }
                }
            }
    }
}

struct CommunityQuestion: View {
    struct Part: Identifiable {
        let title: String
        let lines: [String]

        var id: String {
            title
        }
    }

    let title: String
    let look: CommunityLook
    let facts: [CommunityFact]
    let parts: [Part]
    var note: String?
    let action: String
    let finish: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                CommunityTile(look: look)
                Text(title).font(.system(size: 24, weight: .bold, design: .rounded)).lineLimit(2)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 11) { ForEach(facts) { CommunityFactRow(fact: $0) } }
                    ForEach(parts.filter { !$0.lines.isEmpty }) { part in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(part.title).font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                            ForEach(part.lines, id: \.self) { Text($0).font(.system(size: 14)) }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if let note { Text(note).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 380)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 20)
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { finish(false) }.buttonStyle(CommunityButtonStyle(height: 38))
                    .keyboardShortcut(.cancelAction)
                Button(action) { finish(true) }.buttonStyle(CommunityButtonStyle(isProminent: true, height: 38))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 24)
        }
        .padding(28)
        .frame(width: 520)
    }
}

extension CommunityQuestion {
    init(
        update pending: CommunityCatalog.PendingUpdate, in catalog: CommunityCatalog, finish: @escaping (Bool) -> Void
    ) {
        let listing = pending.listing
        self.init(
            title: "Update \(listing.title)\(listing.version.map { " to \($0)" } ?? "")?", look: CommunityLook(
                for: listing,
                in: catalog
            ),
            facts: [listing.maker], parts: [
                Part(title: "This version can also", lines: pending.addedCapabilities),
                Part(title: "New places it asks to connect to", lines: pending.addedHosts.map { change in
                    "\(change.principal.title): \(change.added.joined(separator: ", "))"
                }),
                Part(title: "Programs it runs", lines: pending.programs + Self.warnings(for: pending.programs))
            ], note: pending.editedLocally ? "You changed its files. Your copy is kept as a backup." : nil,
            action: "Update", finish: finish
        )
    }

    init(replacing listing: CommunityListing, in catalog: CommunityCatalog, finish: @escaping (Bool) -> Void) {
        let programs = catalog.programs(confirming: listing)
        var origin = ""
        if case let .otherCopy(from?) = catalog.status(of: listing) { origin = ", from \(from)," }
        self.init(
            title: "Replace your copy of \(listing.title)?", look: CommunityLook(for: listing, in: catalog),
            facts: [listing.maker],
            parts: [
                Part(title: "What it can do", lines: listing.capabilityLines),
                Part(title: "Programs it runs", lines: programs + Self.warnings(for: programs))
            ], note: "Your current copy\(origin) moves to the .backups folder in your shell folder.",
            action: "Replace", finish: finish
        )
    }

    init(
        recipe confirmation: CommunityCatalog.RecipeConfirmation, in catalog: CommunityCatalog,
        finish: @escaping (Bool) -> Void
    ) {
        let listing = confirmation.listing, preview = confirmation.prepared.preview
        let isUpdate = if case .update = confirmation.action { true } else { false }
        let bundles = preview.ruleBundles.isEmpty ? "" : " for \(preview.ruleBundles.formatted(.list(type: .and)))"
        let counts = [
            preview
                .ruleCount > 0 ? "\(preview.ruleCount) window rule\(preview.ruleCount == 1 ? "" : "s")\(bundles)" : nil,
            preview
                .placementCount > 0 ? "\(preview.placementCount) placement\(preview.placementCount == 1 ? "" : "s")" :
                nil,
            preview.focusPolicyCount > 0 ? "\(preview.focusPolicyCount) focus " +
                (preview.focusPolicyCount == 1 ? "policy" : "policies") : nil,
            preview.timerCount > 0 ? "\(preview.timerCount) timer\(preview.timerCount == 1 ? "" : "s")" : nil
        ]
        self.init(
            title: isUpdate ? "Update \(listing.title) to \(confirmation.prepared.recipe.version)?"
                : "Turn on \(listing.title)?",
            look: CommunityLook(for: listing, in: catalog), facts: [listing.maker, CommunityFact(
                symbol: "bolt.fill", text: "While it’s on, it can change windows and start programs.", tone: .warning
            )], parts: [
                Part(title: "Shortcuts", lines: preview.shortcuts),
                Part(title: "Modes", lines: preview.modes.map { "\($0.name): \($0.keys.joined(separator: ", "))" }),
                Part(title: "What it sets up", lines: counts.compactMap(\.self)),
                Part(title: "Commands", lines: preview.commands),
                Part(title: "What it reacts to", lines: preview.events.map(\.rawValue))
            ], action: isUpdate ? "Update" : "Turn On", finish: finish
        )
    }

    private static func warnings(for programs: [String]) -> [String] {
        programs.isEmpty ? [] : ShellPackagePrograms.warnings
    }
}

private struct CommunityRepositorySheet: View {
    let store: CommunityStore
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""

    var body: some View {
        let catalog = store.catalog
        VStack(alignment: .leading, spacing: 0) {
            Text("Add from GitHub").font(.system(size: 24, weight: .bold, design: .rounded))
            Text("Paste the address of a public repository. The styles in it then show up here, just for you.")
                .font(.system(size: 14.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            HStack(spacing: 10) {
                TextField("https://github.com/owner/repository", text: $address).textFieldStyle(.plain)
                    .font(.system(size: 15)).onSubmit(load)
                if catalog.browsing { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 16).frame(height: 42)
            .background(.primary.opacity(0.07), in: .capsule)
            .padding(.top, 20)
            if let problem = catalog.browseProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.system(size: 13.5))
                    .foregroundStyle(.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(CommunityButtonStyle(height: 38))
                    .keyboardShortcut(.cancelAction)
                Button("Show Them", action: load).buttonStyle(CommunityButtonStyle(isProminent: true, height: 38))
                    .keyboardShortcut(.defaultAction)
                    .disabled(catalog.browsing || trimmed.isEmpty)
            }
            .padding(.top, 24)
        }
        .padding(28)
        .frame(width: 520)
        .onDisappear { catalog.cancelBrowse() }
    }

    private var trimmed: String {
        address.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func load() {
        guard !store.catalog.browsing, !trimmed.isEmpty else { return }
        let address = trimmed
        Task { if await store.addRepository(address) { dismiss() } }
    }
}

extension ShellWidgetPrincipal {
    fileprivate var title: String {
        switch role {
        case .root: "\(name) (style)"
        case .bar: "\(name) (bar)"
        case .component: "\(name) (widget)"
        }
    }
}
