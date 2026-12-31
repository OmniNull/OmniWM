// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
struct NewYearGreetingController {
    static let pictureSize = CGSize(width: 1240, height: 800)

    private let presenter: HostedWindowPresenter
    private let now: () -> Date

    init(presenter: HostedWindowPresenter = HostedWindowPresenter(), now: @escaping () -> Date = Date.init) {
        self.presenter = presenter
        self.now = now
    }

    var isVisible: Bool {
        presenter.window != nil
    }

    func showIfDue(
        _ runtimeState: RuntimeStateStore, animates: Bool, then next: @escaping @MainActor () -> Void
    ) {
        guard NewYearGreeting.isDue(greetedYear: runtimeState.greetedYear, now: now()) else {
            next()
            return
        }
        runtimeState.greetedYear = NewYearGreeting.year
        let scale = Self.scale(fitting: NSScreen.main?.visibleFrame.size ?? Self.pictureSize)
        let size = CGSize(width: Self.pictureSize.width * scale, height: Self.pictureSize.height * scale)
        presenter.present(
            title: "Happy New Year",
            styleMask: [.titled, .closable, .fullSizeContentView],
            contentSize: size,
            minSize: size,
            configure: { window in
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                window.isMovableByWindowBackground = true
                window.level = .popUpMenu
                for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                    window.standardWindowButton(button)?.isHidden = true
                }
            },
            onWillClose: next,
            content: {
                NewYearGreetingView(greeting: .shipped, scale: scale, animates: animates) { [presenter] in
                    presenter.close()
                }
            }
        )
    }

    static func scale(fitting room: CGSize) -> CGFloat {
        min(1, room.width / pictureSize.width, room.height / pictureSize.height)
    }
}
