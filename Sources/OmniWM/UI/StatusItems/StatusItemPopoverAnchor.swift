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

    static func mover(to placement: Placement?) -> (@Sendable (AXUIElement) -> Void)? {
        guard let placement else { return nil }
        return { window in move(window, to: placement) }
    }

    @discardableResult
    static func move(_ window: AXUIElement, to placement: Placement) -> Bool {
        let window = MenuBarItemLocator.bounded(window)
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &settable) == .success,
              settable.boolValue, let frame = MenuBarItemLocator.frame(of: window), !frame.isEmpty
        else { return false }
        var point = origin(of: frame.size, at: placement)
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
    }
}
