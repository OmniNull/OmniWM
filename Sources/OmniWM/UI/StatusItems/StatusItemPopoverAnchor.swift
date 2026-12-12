// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices

enum StatusItemPopoverAnchor {
    static let gap: CGFloat = 6
    static let minimumDimension: CGFloat = 44

    static func appKitFrame(
        popupSize: CGSize,
        anchorFrame: CGRect,
        visibleFrame: CGRect,
        edge: PopupAttachment.Edge
    ) -> CGRect {
        PopupAttachment(sourceFrame: anchorFrame, edge: edge)
            .frame(size: popupSize, visibleFrame: visibleFrame, gap: gap)
    }

    static func targetWindowServerOrigin(
        windowBounds: CGRect,
        anchorFrame: CGRect,
        visibleFrame: CGRect,
        edge: PopupAttachment.Edge
    ) -> CGPoint {
        let appKitBounds = ScreenCoordinateSpace.toAppKit(rect: windowBounds)
        let placed = appKitFrame(
            popupSize: appKitBounds.size,
            anchorFrame: anchorFrame,
            visibleFrame: visibleFrame,
            edge: edge
        )
        return ScreenCoordinateSpace.toWindowServer(rect: placed).origin
    }

    nonisolated static func windowSnapshot(for pid: pid_t) -> [CGWindowID: CGRect] {
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        var windows: [CGWindowID: CGRect] = [:]
        for entry in raw {
            guard entry[kCGWindowOwnerPID as String] as? pid_t == pid,
                  let windowID = entry[kCGWindowNumber as String] as? CGWindowID,
                  let dict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict),
                  bounds.width >= minimumDimension, bounds.height >= minimumDimension
            else { continue }
            windows[windowID] = bounds
        }
        return windows
    }

    struct Placement: Equatable, Sendable {
        let anchorFrame: CGRect
        let visibleFrame: CGRect
        let edge: PopupAttachment.Edge
    }

    @MainActor
    static func reanchorNewlyOpenedPopup(
        pid: pid_t,
        baseline: Set<CGWindowID>,
        placement: Placement
    ) -> Bool {
        let current = windowSnapshot(for: pid)
        let added = current.filter { !baseline.contains($0.key) }
        guard let candidate = added.max(by: { $0.value.width * $0.value.height < $1.value.width * $1.value.height })
        else { return false }
        let targetOrigin = targetWindowServerOrigin(
            windowBounds: candidate.value,
            anchorFrame: placement.anchorFrame,
            visibleFrame: placement.visibleFrame,
            edge: placement.edge
        )
        return moveAXWindow(pid: pid, matchingBounds: candidate.value, to: targetOrigin)
    }

    @MainActor
    private static func moveAXWindow(pid: pid_t, matchingBounds: CGRect, to origin: CGPoint) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var rawWindows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &rawWindows) == .success,
              let elements = rawWindows as? [AXUIElement], !elements.isEmpty
        else { return false }

        let chosen = elements.first { element in
            guard let size = axSize(of: element) else { return false }
            return abs(size.width - matchingBounds.width) <= 12 && abs(size.height - matchingBounds.height) <= 12
        } ?? elements.first

        guard let chosen else { return false }
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(chosen, kAXPositionAttribute as CFString, &settable) == .success,
              settable.boolValue
        else { return false }
        var point = origin
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        return AXUIElementSetAttributeValue(chosen, kAXPositionAttribute as CFString, value) == .success
    }

    @MainActor
    private static func axSize(of element: AXUIElement) -> CGSize? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXValueGetTypeID()
        else { return nil }
        let axValue = unsafeDowncast(raw, to: AXValue.self)
        var size = CGSize.zero
        return AXValueGetValue(axValue, .cgSize, &size) ? size : nil
    }
}
