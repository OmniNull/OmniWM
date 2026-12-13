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
    var readWindows: () -> [[String: Any]] = {
        CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    // One inventory per monitor sample, only when AppKit disagrees with the preference.
    private lazy var menuBars: [CGRect] = {
        let level = CGWindowLevelForKey(.mainMenuWindow)
        return readWindows().compactMap { window in
            guard window[kCGWindowLayer as String] as? Int32 == level,
                  window[kCGWindowOwnerName as String] as? String == "Window Server",
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
    }()

    mutating func visibleFrame(
        _ visible: CGRect,
        screen: CGRect,
        safeAreaTop: CGFloat,
        displayBounds: @autoclosure () -> CGRect
    ) -> CGRect {
        // visibleFrame can retain the old inset even after the menu bar change notification.
        let inset = screen.maxY - visible.maxY
        guard safeAreaTop == 0, !visible.isEmpty, screen.contains(visible),
              autoHides ? inset > 0 : inset == 0 else { return visible }

        // Quartz uses a top-left origin. A hidden bar can sit immediately above the display.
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
