// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class CommunityWindowController {
    static let shared = CommunityWindowController()
    static let contentSize = NSSize(width: 1100, height: 720)
    static let minimumSize = NSSize(width: 860, height: 560)

    private let presenter: HostedWindowPresenter
    private var store: CommunityStore?

    init(ownedWindowRegistry: OwnedWindowRegistry = .shared) {
        presenter = HostedWindowPresenter(ownedWindowRegistry: ownedWindowRegistry)
    }

    func finish() async {
        store?.close()
        await CommunityTrial.allEnded()
    }

    func show(
        desktop: ShellDesktopEditor, showingUpdates: Bool = false, openApp: ((String) async -> Bool)? = nil,
        flexRuntime: FlexRecipeRuntime? = nil
    ) {
        let store: CommunityStore
        if let existing = self.store {
            store = existing
            if showingUpdates { Task { await store.catalog.load() } }
        } else {
            store = CommunityStore(
                catalog: CommunityCatalog(configuration: desktop.configuration, flexRecipes: .live), desktop: desktop
            )
            self.store = store
        }
        if showingUpdates { store.showUpdates() }
        if let openApp { store.catalog.openApp = openApp }
        if let flexRuntime { store.catalog.flexRuntime = flexRuntime }
        presenter.present(
            title: "Community",
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            contentSize: Self.contentSize,
            minSize: Self.minimumSize,
            configure: { window in
                store.editor.confirmation.canPresent = { [weak window] in window?.isVisible == true }
                window.titlebarAppearsTransparent = true
            },
            onWillClose: { [weak self] in
                self?.store?.close()
                self?.store = nil
            },
            content: { CommunityView(store: store) }
        )
    }
}
