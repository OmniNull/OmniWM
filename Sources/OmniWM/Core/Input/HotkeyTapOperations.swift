// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct HotkeyTapOperations {
    var create: (CGEventMask, CGEventTapCallBack, UnsafeMutableRawPointer?) -> CFMachPort?
    var isEnabled: (CFMachPort) -> Bool
    var setEnabled: (CFMachPort, Bool) -> Void

    var teardown: EventTapTeardownOperations {
        var operations = EventTapTeardownOperations.live
        operations.disableTap = { setEnabled($0, false) }
        return operations
    }
}

extension HotkeyCenter {
    func isTapEnabled(_ tap: CFMachPort) -> Bool {
        guard let tapOverride else { return CGEvent.tapIsEnabled(tap: tap) }
        return tapOverride.isEnabled(tap)
    }

    func setTap(_ tap: CFMachPort, enabled: Bool) {
        guard let tapOverride else { return CGEvent.tapEnable(tap: tap, enable: enabled) }
        tapOverride.setEnabled(tap, enabled)
    }
}
