// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

struct StatusItemScroll {
    private var preciseMonitor: Monitor.ID?
    private var tracker = NiriScrollTracker(tick: niriWheelScrollTickAmount)

    @MainActor
    static func target(
        for event: NSEvent, over button: NSStatusBarButton
    ) -> (monitor: Monitor.ID, delta: CGFloat)? {
        guard event.phase.isEmpty, event.momentumPhase.isEmpty,
              event.modifierFlags.isDisjoint(with: [.shift, .control, .option, .command]),
              let window = button.window, event.window === window
        else { return nil }
        let dy = event.scrollingDeltaY
        guard abs(dy) > abs(event.scrollingDeltaX),
              button.bounds.contains(button.convert(event.locationInWindow, from: nil)),
              let displayId = window.screen?.displayId
        else { return nil }
        return (Monitor.ID(displayId: displayId), event.isDirectionInvertedFromDevice ? dy : -dy)
    }

    mutating func offset(for delta: CGFloat, precise: Bool, on monitor: Monitor.ID) -> Int? {
        guard precise else {
            preciseMonitor = nil
            return delta > 0 ? 1 : -1
        }
        if preciseMonitor != monitor {
            tracker.reset()
            preciseMonitor = monitor
        }
        let ticks = tracker.accumulate(delta)
        return ticks == 0 ? nil : ticks.signum()
    }
}
