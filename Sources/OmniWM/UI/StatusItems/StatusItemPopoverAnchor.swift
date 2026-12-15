// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices

enum StatusItemPopoverAnchor {
    static let gap: CGFloat = 6

    struct Placement: Equatable, Sendable {
        let anchorFrame: CGRect
        let visibleFrame: CGRect
        let edge: PopupAttachment.Edge

        init(windowServerAnchor anchorFrame: CGRect, visibleFrame: CGRect, edge: PopupAttachment.Edge) {
            self.anchorFrame = anchorFrame
            self.visibleFrame = visibleFrame
            self.edge = edge
        }

        init(appKitAnchor anchorFrame: CGRect, visibleFrame: CGRect, edge: PopupAttachment.Edge) {
            self.init(
                windowServerAnchor: ScreenCoordinateSpace.toWindowServer(rect: anchorFrame),
                visibleFrame: ScreenCoordinateSpace.toWindowServer(rect: visibleFrame),
                edge: edge
            )
        }
    }

    static func origin(of size: CGSize, at placement: Placement) -> CGPoint {
        flipped(
            PopupAttachment(sourceFrame: flipped(placement.anchorFrame), edge: placement.edge)
                .frame(size: size, visibleFrame: flipped(placement.visibleFrame), gap: gap)
        ).origin
    }

    private static func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: -rect.maxY, width: rect.width, height: rect.height)
    }

    static func move(_ move: StatusItemPopupWatch.Move) {
        guard move.token.isCurrent else { return }
        let app = MenuBarItemLocator.bounded(AXUIElementCreateApplication(move.pid))
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement]
        else { return }
        for window in windows {
            var id = CGWindowID(0)
            guard _AXUIElementGetWindow(window, &id) == .success, id == move.window else { continue }
            self.move(window, to: move.placement) { move.isWritable }
            return
        }
    }

    static func isShown(_ window: UInt32, of pid: pid_t) -> Bool {
        guard let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], window) as? [[String: Any]])?.first
        else { return false }
        return info[kCGWindowOwnerPID as String] as? pid_t == pid && info[kCGWindowIsOnscreen as String] as? Bool ==
            true
    }

    @discardableResult
    static func move(_ window: AXUIElement, to placement: Placement, while current: () -> Bool) -> Bool {
        let window = MenuBarItemLocator.bounded(window)
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &settable) == .success,
              settable.boolValue, let frame = MenuBarItemLocator.frame(of: window), !frame.isEmpty
        else { return false }
        var point = origin(of: frame.size, at: placement)
        guard let value = AXValueCreate(.cgPoint, &point), current() else { return false }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
    }
}
