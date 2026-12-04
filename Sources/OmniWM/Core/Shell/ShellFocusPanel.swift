// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
class ShellFocusPanel: NSPanel {
    private var mousePassThroughCount = 0
    private var ignoresMouseEventsWhenInteractive = false
    var acceptsDeclaredFocus = false
    private(set) var isResigningKey = false
    var onBlur: (() -> Void)?
    var hasOwnedChildPresentation: (() -> Bool)?

    override var ignoresMouseEvents: Bool {
        get { super.ignoresMouseEvents }
        set {
            ignoresMouseEventsWhenInteractive = newValue
            super.ignoresMouseEvents = newValue || mousePassThroughCount > 0
        }
    }

    override var canBecomeKey: Bool {
        acceptsDeclaredFocus
    }

    override var canBecomeMain: Bool {
        false
    }

    static func beginMousePassThrough(at quartzPoint: CGPoint) -> [ShellFocusPanel] {
        let point = ScreenCoordinateSpace.toAppKit(point: quartzPoint)
        let panels = (NSApp?.windows ?? []).compactMap { $0 as? ShellFocusPanel }.filter {
            $0.isVisible && $0.frame.contains(point)
        }
        panels.forEach { $0.beginMousePassThrough() }
        return panels
    }

    func beginMousePassThrough() {
        mousePassThroughCount += 1
        updateMousePassThrough()
    }

    func endMousePassThrough() {
        mousePassThroughCount -= 1
        updateMousePassThrough()
    }

    private func updateMousePassThrough() {
        super.ignoresMouseEvents = ignoresMouseEventsWhenInteractive || mousePassThroughCount > 0
    }

    override func resignKey() {
        isResigningKey = true
        super.resignKey()
        onBlur?()
        isResigningKey = false
    }
}
