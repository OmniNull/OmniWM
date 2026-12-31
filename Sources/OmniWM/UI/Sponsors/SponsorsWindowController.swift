// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class SponsorsWindowController {
    static let contentSize = NSSize(width: 1368, height: 792)
    static let minimumSize = NSSize(width: 1040, height: 620)

    private let presenter: HostedWindowPresenter
    private let motionPolicy: MotionPolicy
    private let source: SponsorSource

    init(motionPolicy: MotionPolicy, presenter: HostedWindowPresenter, source: SponsorSource = .live) {
        self.presenter = presenter
        self.motionPolicy = motionPolicy
        self.source = source
    }

    func show() {
        let room = NSScreen.main?.visibleFrame.size ?? Self.contentSize
        presenter.present(
            title: "Omni Sponsors",
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            contentSize: NSSize(
                width: min(Self.contentSize.width, room.width), height: min(Self.contentSize.height, room.height)
            ),
            minSize: Self.minimumSize,
            configure: { window in
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
            },
            content: { SponsorsView(motionPolicy: motionPolicy, model: SponsorsModel(source: source)) }
        )
    }
}
