// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Dispatch
import Foundation

extension AXWindowService {
    static let finderBundleId = "com.apple.finder"
    static let finderQuickLookSubrole = "Quick Look"

    static func isFinderQuickLook(bundleId: String?, role: String?, subrole: String?) -> Bool {
        bundleId == finderBundleId && role == kAXWindowRole as String && subrole == finderQuickLookSubrole
    }

    static func isSystemModalSurface(role: String?, subrole: String?) -> Bool {
        role == kAXSheetRole as String
            || subrole == kAXDialogSubrole as String
            || subrole == kAXSystemDialogSubrole as String
    }

    static func isSystemModalSurface(_ window: AXWindowRef) -> Bool {
        let attributes = roleAndSubrole(window)
        return isSystemModalSurface(role: attributes.role, subrole: attributes.subrole)
    }

    static func isFullscreen(_ window: AXWindowRef) -> Bool {
        isFullscreen(window, subrole: subrole(window))
    }

    static func isFullscreen(
        _ window: AXWindowRef,
        subrole: String?,
        fullscreenAttribute: Bool? = nil,
        fullscreenAttributeWasRead: Bool = false
    ) -> Bool {
        MainThreadAXSpanTrace.measure(.readFullscreen, windowId: window.windowId) {
            if subrole == "AXFullScreenWindow" {
                return true
            }

            var resolvedFullscreenAttribute = fullscreenAttribute
            if !fullscreenAttributeWasRead {
                var value: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(window.element, "AXFullScreen" as CFString, &value)
                resolvedFullscreenAttribute = result == .success ? value as? Bool : nil
            }
            if let resolvedFullscreenAttribute {
                return resolvedFullscreenAttribute
            }

            if let frame = try? frame(window) {
                return isFullscreenFrame(frame)
            }

            return false
        }
    }

    static func isFullscreenAttributeSet(_ window: AXWindowRef) -> Bool {
        MainThreadAXSpanTrace.measure(.readFullscreenAttribute, windowId: window.windowId) {
            if let subrole = subrole(window), subrole == "AXFullScreenWindow" {
                return true
            }

            var value: CFTypeRef?
            let fullScreenAttribute = "AXFullScreen" as CFString
            let result = AXUIElementCopyAttributeValue(
                window.element,
                fullScreenAttribute,
                &value
            )
            if result == .success, let boolValue = value as? Bool {
                return boolValue
            }

            return false
        }
    }

    static func setNativeFullscreen(_ window: AXWindowRef, fullscreen: Bool) -> Bool {
        guard !ExternalClaimGate.shared.claims(window: window) else { return false }
        return MainThreadAXSpanTrace.measure(.setNativeFullscreen, windowId: window.windowId) {
            let fullScreenAttribute = "AXFullScreen" as CFString
            let result = AXUIElementSetAttributeValue(
                window.element,
                fullScreenAttribute,
                fullscreen as CFBoolean
            )
            return result == .success
        } succeeded: { $0 }
    }

    private static func isFullscreenFrame(_ frame: CGRect) -> Bool {
        let center = frame.center
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) else {
            return false
        }
        return frame.approximatelyEqual(to: screen.frame, tolerance: FrameTolerance.screenMatch)
    }
}
