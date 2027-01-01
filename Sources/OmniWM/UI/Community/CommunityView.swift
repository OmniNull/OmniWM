// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog
import SwiftUI

struct CommunityView: View {
    private static let margin: CGFloat = 24
    private static let top: CGFloat = 52

    let store: CommunityStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @State private var picture: CommunityBarPicture?
    @State private var isDrawing = false

    private struct DraftKey: Equatable {
        let draft: CommunityDraft
        let revision: UInt64
        let place: CommunityStore.Surroundings
        let trial: ObjectIdentifier
    }

    var body: some View {
        let isAtTheSide = picture?.isVertical == true
        GeometryReader { proxy in
            HStack(alignment: .top, spacing: 14) {
                if isAtTheSide {
                    draftBar.frame(width: 52).padding(.bottom, Self.margin)
                }
                VStack(spacing: 0) {
                    if !isAtTheSide { draftBar.frame(height: CommunityDraftBar.thickness) }
                    CommunityDraftCaption(store: store, takesWidgets: picture?.takesWidgets != false).frame(height: 50)
                    board(width: proxy.size.width - Self.margin * 2 - (isAtTheSide ? 66 : 0))
                }
            }
            .padding(.horizontal, Self.margin)
            .padding(.top, Self.top)
        }
        .overlay(alignment: .bottom) { CommunityStrip(store: store).padding(.bottom, 20) }
        .overlay { CommunityOpenOverlay(store: store) }
        .background(Color(nsColor: Self.paper))
        .ignoresSafeArea()
        .frame(
            minWidth: CommunityWindowController.minimumSize.width,
            minHeight: CommunityWindowController.minimumSize.height
        )
        .task { await store.catalog.load() }
        .task(id: draftKey) { await draw() }
        .onAppear { store.catalog.configuration.startObserving(for: .community) }
        .onDisappear { store.catalog.configuration.stopObserving(for: .community) }
        .onChange(of: store.catalog.sorted) { store.tidy() }
        .onChange(of: store.catalog.updateCount) { if $1 == 0 { store.catalog.onlyUpdates = false } }
        .modifier(CommunitySheets(store: store))
        .modifier(SettingsFormulaSheet(settings: store.desktop.settings, confirmation: store.editor.confirmation))
    }

    private var draftBar: some View {
        CommunityDraftBar(store: store, picture: picture, isLoading: isDrawing && picture == nil)
    }

    private var draftKey: DraftKey {
        DraftKey(
            draft: store.draft, revision: store.catalog.configuration.revision,
            place: .init(isDark: colorScheme == .dark, scale: displayScale), trial: ObjectIdentifier(store.trial)
        )
    }

    private func draw() async {
        isDrawing = true
        do {
            let drawn = try await store.picture(
                of: store.draft, in: .init(isDark: colorScheme == .dark, scale: displayScale)
            )
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { picture = drawn }
        } catch {
            guard !Task.isCancelled else { return }
            picture = nil
            store.catalog.notice = "This draft can’t be shown. \(CommunityCatalog.message(for: error))"
        }
        isDrawing = false
    }

    @ViewBuilder
    private func board(width: CGFloat) -> some View {
        CommunityShelf(store: store, plan: .init(store.listings, in: width))
            .mask(alignment: .top) {
                Rectangle().padding(.horizontal, -Self.margin).padding(.top, -2).padding(.bottom, -200)
            }
    }

    private static let paper = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.105, green: 0.105, blue: 0.122, alpha: 1)
            : NSColor(srgbRed: 0.93, green: 0.93, blue: 0.945, alpha: 1)
    }
}

struct CommunityDraftCaption: View {
    let store: CommunityStore
    let takesWidgets: Bool

    private var hasDraft: Bool {
        !store.draft.isEmpty
    }

    private var isPreparing: Bool {
        store.catalog.reviewTask != nil
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(hasDraft ? "A draft of your bar" : "Your bar now")
                .font(.system(size: 15, weight: .bold, design: .rounded))
            if store.fetching != nil || isPreparing { ProgressView().controlSize(.small) }
            Text(line).font(.system(size: 14)).foregroundStyle(.secondary)
            if store.done != nil, store.editor.undo.name != nil {
                Group {
                    if let leftover = store.done?.leftover.flatMap(store.catalog.listing) {
                        Button("Remove It Too") { Task { await store.remove(leftover) } }
                    }
                    Button(undoTitle) { Task { await store.undo() } }.keyboardShortcut("z")
                }
                .buttonStyle(.plain).font(.system(size: 14, weight: .semibold)).foregroundStyle(.tint)
                .disabled(store.isWorking)
            }
            Spacer()
            if hasDraft { buttons } else if !store.desktop.settings.workspaceBar.enabled { switchOn }
        }
        .lineLimit(1)
        .padding(.horizontal, 4)
    }

    private var undoTitle: String {
        guard store.done?.isUndo == true, let name = store.editor.undo.name else { return "Undo" }
        return "Undo \(name)"
    }

    private var line: String {
        if let fetching = store.fetching { return "Getting \(fetching)…" }
        if isPreparing { return "Getting the files…" }
        if let done = store.done {
            let leftover = done.leftover.flatMap(store.catalog.listing)
            let text = leftover.map { "\(done.text) Its \($0.kind == .flex ? "recipe" : "widget") is still installed." }
                ?? done.text
            return hasDraft ? text + " The rest is still a draft." : text
        }
        guard hasDraft else {
            return store.shelf == .installed ? "" : "Click + on anything to see it here first."
        }
        guard takesWidgets || store.draft.widgets.isEmpty else { return "This style has no place for widgets." }
        return "Samples only. Nothing has changed yet."
    }

    private var switchOn: some View {
        HStack(spacing: 10) {
            Text("Your bar is turned off.").font(.system(size: 14)).foregroundStyle(.secondary)
            Button("Turn It On") {
                store.desktop.controller.setWorkspaceBarEnabled(true)
            }
            .buttonStyle(CommunityButtonStyle())
        }
    }

    @ViewBuilder
    private var buttons: some View {
        let count = store.draft.picks.count
        Button(isPreparing ? "Cancel" : "Clear") {
            withAnimation(.snappy) { isPreparing ? store.cancelReview() : store.clear() }
        }
        .buttonStyle(CommunityButtonStyle())
        .disabled(store.isWorking && !isPreparing)
        Button((count == 1 ? "Use It" : "Use These \(count)") + (store.asksFirst ? "…" : "")) {
            Task { await store.use() }
        }
        .buttonStyle(CommunityButtonStyle(isProminent: true))
        .disabled(store.isWorking)
    }
}

struct CommunityButtonStyle: ButtonStyle {
    var isProminent = false
    var height: CGFloat = 32
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isProminent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 17)
            .frame(height: height)
            .background(isProminent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.09)), in: .capsule)
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
            .contentShape(.capsule)
    }
}
