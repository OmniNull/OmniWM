// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct MenuBarInsetSample {
    static let preferenceKey = "_HIHideMenuBar"

    static var autohidePreference: Bool? {
        CFPreferencesCopyValue(
            preferenceKey as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) as? Bool
    }

    let autoHides: Bool
    var readWindows: () -> NSArray? = {
        CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as NSArray?
    }

    private lazy var menuBars = loadMenuBars()

    private func loadMenuBars() -> [CGRect] {
        guard let windows = readWindows() else { return [] }
        defer { withExtendedLifetime(windows) {} }
        let level = CGWindowLevelForKey(.mainMenuWindow) as NSNumber
        let layerKey = Unmanaged.passUnretained(kCGWindowLayer).toOpaque()
        var bars: [CGRect] = []
        for index in 0 ..< windows.count {
            guard let rawWindow = CFArrayGetValueAtIndex(windows, index),
                  let window = Unmanaged<AnyObject>.fromOpaque(rawWindow).takeUnretainedValue() as? NSDictionary,
                  let rawLayer = CFDictionaryGetValue(window, layerKey),
                  CFEqual(Unmanaged<AnyObject>.fromOpaque(rawLayer).takeUnretainedValue(), level),
                  window[kCGWindowOwnerName] as? String == "Window Server",
                  let bounds = window[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { continue }
            bars.append(frame)
        }
        return bars
    }

    mutating func visibleFrame(
        _ visible: CGRect,
        screen: CGRect,
        safeAreaTop: CGFloat,
        displayBounds: @autoclosure () -> CGRect
    ) -> CGRect {
        let inset = screen.maxY - visible.maxY
        guard safeAreaTop == 0, !visible.isEmpty, screen.contains(visible),
              autoHides ? inset > 0 : inset == 0 else { return visible }

        let bounds = displayBounds()
        guard bounds.size == screen.size,
              let bar = menuBars.first(where: {
                  $0.minX == bounds.minX && $0.width == bounds.width &&
                      $0.height > 0 && $0.height < visible.height &&
                      $0.minY <= bounds.minY && $0.maxY >= bounds.minY
              }),
              autoHides ? inset == bar.height : bar.minY == bounds.minY else { return visible }

        var result = visible
        result.size.height += autoHides ? inset : -bar.height
        return result
    }
}
