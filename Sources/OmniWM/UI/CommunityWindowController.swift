// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class CommunityWindowController {
    static let shared = CommunityWindowController()

    private let presenter: HostedWindowPresenter
    private var catalog: CommunityCatalog?

    init(ownedWindowRegistry: OwnedWindowRegistry = .shared) {
        presenter = HostedWindowPresenter(ownedWindowRegistry: ownedWindowRegistry)
    }

    func cancelRecipeConfirmation() {
        catalog?.cancelRecipe()
    }

    func show(
        configuration: ShellConfigurationCoordinator, showingUpdates: Bool = false,
        openApp: ((String) async -> Bool)? = nil, flexRuntime: FlexRecipeRuntime? = nil
    ) {
        let catalog: CommunityCatalog
        if let existing = self.catalog {
            catalog = existing
            if showingUpdates {
                catalog.onlyUpdates = true
                Task { await catalog.load() }
            }
        } else {
            catalog = CommunityCatalog(configuration: configuration, flexRecipes: .live)
            catalog.onlyUpdates = showingUpdates
            self.catalog = catalog
        }
        if let openApp { catalog.openApp = openApp }
        if let flexRuntime { catalog.flexRuntime = flexRuntime }
        presenter.present(
            title: "Community",
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            contentSize: NSSize(width: 980, height: 640),
            minSize: NSSize(width: 760, height: 480),
            onWillClose: { [weak self] in
                self?.cancelRecipeConfirmation()
                self?.catalog = nil
            },
            content: { CommunityView(catalog: catalog) }
        )
    }
}
