// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreGraphics
import Foundation

struct ScreenWindow {
    let number: Int
    let pid: pid_t
    let layer: Int
}

enum Screen {
    static let parkedCursorFraction: CGFloat = 0.85

    static func windowsFrontToBack() -> [ScreenWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]
        else { return [] }
        return list.compactMap { info in
            guard let number = info[kCGWindowNumber as String] as? Int,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = info[kCGWindowLayer as String] as? Int
            else { return nil }
            return ScreenWindow(number: number, pid: pid, layer: layer)
        }
    }

    static func isAbove(_ upper: Int, _ lower: Int, in windows: [ScreenWindow]) -> Bool {
        guard let upperIndex = windows.firstIndex(where: { $0.number == upper }),
              let lowerIndex = windows.firstIndex(where: { $0.number == lower })
        else { return false }
        return upperIndex < lowerIndex
    }

    static func mainBounds() -> CGRect {
        CGDisplayBounds(CGMainDisplayID())
    }

    static func mainVisibleFrame() -> CGRect? {
        NSScreen.screens.first?.visibleFrame
    }

    static func parkCursor() {
        let bounds = mainBounds()
        CGWarpMouseCursorPosition(CGPoint(
            x: bounds.minX + bounds.width * parkedCursorFraction,
            y: bounds.minY + bounds.height * parkedCursorFraction
        ))
    }

    static func windowServerFrame(_ number: Int) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]],
              let bounds = list.first?[kCGWindowBounds as String] as? NSDictionary,
              let quartz = CGRect(dictionaryRepresentation: bounds as CFDictionary)
        else { return nil }
        return CGRect(x: quartz.minX, y: mainBounds().height - quartz.maxY, width: quartz.width, height: quartz.height)
    }

    static func displays() -> [[String: Any]] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        return ids.map { id in
            let mode = CGDisplayCopyDisplayMode(id)
            let bounds = CGDisplayBounds(id)
            return [
                "id": Int(id),
                "main": CGDisplayIsMain(id) != 0,
                "bounds": [bounds.minX, bounds.minY, bounds.width, bounds.height],
                "pixels": [mode?.pixelWidth ?? 0, mode?.pixelHeight ?? 0],
                "refresh_hz": mode?.refreshRate ?? 0
            ]
        }
    }
}
