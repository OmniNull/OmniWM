// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension InputTapThread {
    nonisolated func captureWindowFrames() -> [WindowToken: CGRect] {
        Self.windowFrames { SkyLight.visitOnScreenWindows(on: windowConnection, $0) }
    }

    nonisolated static func windowFrames(
        visiting visitWindows: ((OnScreenWindow) -> Bool) -> Bool
    ) -> [WindowToken: CGRect] {
        var frames = [WindowToken: CGRect](minimumCapacity: 32)
        _ = visitWindows { window in
            if !window.isDesktopElement {
                frames[WindowToken(pid: window.pid, windowId: Int(window.id))] = window.frame
            }
            return true
        }
        return frames
    }
}
