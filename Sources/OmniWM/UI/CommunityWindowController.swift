// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class CommunityWindowController {
    static let shared = CommunityWindowController()

    private let presenter: HostedWindowPresenter

    init(ownedWindowRegistry: OwnedWindowRegistry = .shared) {
        presenter = HostedWindowPresenter(ownedWindowRegistry: ownedWindowRegistry)
    }

    func show(configuration: ShellConfigurationCoordinator) {
        presenter.present(
            title: String(localized: "Community"),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            contentSize: NSSize(width: 980, height: 640),
            minSize: NSSize(width: 760, height: 480),
            content: { CommunityView(catalog: CommunityCatalog(configuration: configuration)) }
        )
    }
}
