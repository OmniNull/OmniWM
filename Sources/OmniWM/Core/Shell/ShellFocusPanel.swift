// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
class ShellFocusPanel: NSPanel {
    private var mousePassThroughCount = 0
    private var ignoresMouseEventsWhenInteractive = false
    private var alphaBeforeMousePassThrough: CGFloat?
    var usesAlphaForMousePassThrough: Bool {
        false
    }

    var acceptsDeclaredFocus = false
    private(set) var isResigningKey = false
    var onBlur: (() -> Void)?
    var hasOwnedChildPresentation: (() -> Bool)?

    override var ignoresMouseEvents: Bool {
        get { super.ignoresMouseEvents }
        set {
            ignoresMouseEventsWhenInteractive = newValue
            super.ignoresMouseEvents = newValue || (mousePassThroughCount > 0 && !usesAlphaForMousePassThrough)
        }
    }

    override var canBecomeKey: Bool {
        acceptsDeclaredFocus
    }

    override var canBecomeMain: Bool {
        false
    }

    func paintsContent(at _: CGPoint) -> Bool {
        true
    }

    static func beginMousePassThrough(
        at quartzPoint: CGPoint,
        includingTransparentContent: Bool = false,
        excluding held: [ShellFocusPanel] = []
    ) -> [ShellFocusPanel] {
        let point = ScreenCoordinateSpace.toAppKit(point: quartzPoint)
        var panels: [ShellFocusPanel] = []
        for case let panel as ShellFocusPanel in NSApp?.windows ?? [] {
            guard panel.isVisible, panel.frame.contains(point), !held.contains(where: { $0 === panel }),
                  includingTransparentContent || panel.paintsContent(at: point) else { continue }
            panels.append(panel)
        }
        panels.forEach { $0.beginMousePassThrough() }
        return panels
    }

    func beginMousePassThrough() {
        mousePassThroughCount += 1
        MouseTrace.record(
            "pass.begin method=\(usesAlphaForMousePassThrough ? "alpha" : "ignore") depth=\(mousePassThroughCount) win=\(windowNumber)"
        )
        guard mousePassThroughCount == 1 else { return }
        if usesAlphaForMousePassThrough {
            alphaBeforeMousePassThrough = alphaValue
            alphaValue = 0
        } else {
            super.ignoresMouseEvents = true
        }
    }

    func endMousePassThrough() {
        mousePassThroughCount -= 1
        defer {
            MouseTrace.record(
                "pass.end method=\(usesAlphaForMousePassThrough ? "alpha" : "ignore") depth=\(mousePassThroughCount) "
                    + "restored=\(mousePassThroughCount == 0) win=\(windowNumber)"
            )
        }
        guard mousePassThroughCount == 0 else { return }
        if let alpha = alphaBeforeMousePassThrough {
            alphaValue = alpha
            alphaBeforeMousePassThrough = nil
        } else {
            super.ignoresMouseEvents = ignoresMouseEventsWhenInteractive
        }
    }

    override func resignKey() {
        isResigningKey = true
        super.resignKey()
        onBlur?()
        isResigningKey = false
    }
}
