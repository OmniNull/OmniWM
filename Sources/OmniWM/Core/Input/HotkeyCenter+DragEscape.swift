// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension HotkeyCenter {
    func setDragEscape(
        armed: Bool, holding flags: CGEventFlags = CGEventSource.flagsState(.combinedSessionState)
    ) {
        carbonRegistrations.unregisterDragEscapes()
        guard armed, isRunning, !commandHotkeysSuspended else { return }
        carbonRegistrations.registerDragEscape(modifiers: 0)
        let held = ModifierFlagMask.carbonModifiers(independent: flags.rawValue)
        if held != 0 { carbonRegistrations.registerDragEscape(modifiers: held) }
    }
}
