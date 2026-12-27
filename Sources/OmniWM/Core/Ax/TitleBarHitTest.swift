// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Foundation
import QuartzCore

struct TitleBarHit: Equatable {
    enum BarPlacement: Equatable {
        case otherWindow
        case windowHasNoBar
        case outsideBar
        case insideBar(elementWithinBar: Bool)
    }

    let role: String?
    var subrole: String?
    var placement: BarPlacement = .windowHasNoBar
}

enum TitleBarHitTest {
    static let messagingTimeout: Float = 0.05
    static let budget: CFTimeInterval = 0.12

    static let backgroundRoles: Set<String> = [
        kAXWindowRole,
        kAXToolbarRole,
        kAXTabGroupRole,
        kAXGroupRole,
        kAXStaticTextRole
    ]

    static let controlRoles: Set<String> = [
        kAXButtonRole,
        kAXRadioButtonRole,
        kAXCheckBoxRole,
        kAXTextFieldRole,
        kAXTextAreaRole,
        kAXComboBoxRole,
        kAXPopUpButtonRole,
        kAXMenuButtonRole,
        kAXSliderRole,
        kAXIncrementorRole,
        kAXDisclosureTriangleRole,
        kAXColorWellRole,
        "AXLink"
    ]

    static let tabButtonSubrole = "AXTabButton"

    static func isWindowBackground(role: String?) -> Bool {
        role.map(backgroundRoles.contains) ?? false
    }

    static func isControl(role: String?, subrole: String? = nil) -> Bool {
        subrole != tabButtonSubrole && (role.map(controlRoles.contains) ?? false)
    }

    static func isTitleBar(_ hit: TitleBarHit?) -> Bool {
        guard let hit else { return false }
        switch hit.placement {
        case .windowHasNoBar:
            return isWindowBackground(role: hit.role)
        case .otherWindow,
             .outsideBar:
            return false
        case let .insideBar(elementWithinBar):
            return isWindowBackground(role: hit.role)
                || !(isControl(role: hit.role, subrole: hit.subrole) && elementWithinBar)
        }
    }

    @MainActor
    static func isTitleBar(of window: NSWindow, at location: CGPoint) -> Bool {
        let point = window.convertPoint(fromScreen: location)
        return point.y >= window.contentLayoutRect.maxY
            && window.contentView?.superview?.hitTest(point)?.mouseDownCanMoveWindow == true
    }

    static func hitsTabControl<Element>(
        at point: CGPoint,
        among siblings: [Element],
        role: (Element) -> String?,
        frame: (Element) -> CGRect?,
        children: (Element) -> [Element]
    ) -> Bool {
        for strip in siblings where role(strip) == kAXTabGroupRole && frame(strip)?.contains(point) == true {
            for tab in children(strip) where frame(tab)?.contains(point) == true {
                if children(tab).contains(where: { role($0) == kAXButtonRole && frame($0)?.contains(point) == true }) {
                    return true
                }
            }
        }
        return false
    }

    static func hit(pid: pid_t, at point: CGPoint, expectedWindow: AXUIElement?) -> TitleBarHit? {
        let probe = AccessibilityProbe(deadline: CACurrentMediaTime() + budget)
        let hit = probe.hit(
            pid: pid, at: ScreenCoordinateSpace.toWindowServer(point: point), expectedWindow: expectedWindow
        )
        return probe.ranOutOfTime || probe.readFailed ? nil : hit
    }

    static func isFailedRead(_ error: AXError) -> Bool {
        switch error {
        case .success,
             .noValue,
             .attributeUnsupported:
            false
        default:
            true
        }
    }
}

private final class AccessibilityProbe {
    private let deadline: CFTimeInterval
    private(set) var ranOutOfTime = false
    private(set) var readFailed = false

    init(deadline: CFTimeInterval) {
        self.deadline = deadline
    }

    func hit(pid: pid_t, at location: CGPoint, expectedWindow: AXUIElement?) -> TitleBarHit? {
        let app = AXUIElementCreateApplication(pid)
        guard limit(app) else { return nil }
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(location.x), Float(location.y), &found) == .success,
              let element = found
        else { return nil }
        let owner = window(of: element)
        if let expectedWindow, let owner, !CFEqual(owner, expectedWindow) {
            return TitleBarHit(role: nil, placement: .otherWindow)
        }
        let role = string(element, kAXRoleAttribute)
        guard let bar = owner.flatMap(barFrame(of:)) else {
            return TitleBarHit(role: role)
        }
        guard bar.contains(location) else {
            return TitleBarHit(role: role, placement: .outsideBar)
        }
        let withinBar = frame(of: element).map { $0.maxY <= bar.maxY + 1 } ?? true
        if withinBar, role == kAXGroupRole, let parent = elementAttribute(element, kAXParentAttribute),
           TitleBarHitTest.hitsTabControl(
               at: location, among: children(of: parent),
               role: { self.string($0, kAXRoleAttribute) }, frame: frame(of:), children: children(of:)
           )
        {
            return nil
        }
        return TitleBarHit(
            role: role,
            subrole: string(element, kAXSubroleAttribute),
            placement: .insideBar(elementWithinBar: withinBar)
        )
    }

    private func limit(_ element: AXUIElement) -> Bool {
        let remaining = deadline - CACurrentMediaTime()
        guard remaining > 0 else {
            ranOutOfTime = true
            return false
        }
        AXUIElementSetMessagingTimeout(element, min(TitleBarHitTest.messagingTimeout, Float(remaining)))
        return true
    }

    private func window(of element: AXUIElement) -> AXUIElement? {
        if let window = elementAttribute(element, kAXWindowAttribute) { return window }
        var current = element
        for _ in 0 ..< 16 {
            if string(current, kAXRoleAttribute) == kAXWindowRole { return current }
            guard let parent = elementAttribute(current, kAXParentAttribute) else { return nil }
            current = parent
        }
        return nil
    }

    private func barFrame(of window: AXUIElement) -> CGRect? {
        guard let windowFrame = frame(of: window) else { return nil }
        var bar: CGRect?
        if let close = elementAttribute(window, kAXCloseButtonAttribute).flatMap(frame(of:)) {
            let depth = 2 * (close.minY - windowFrame.minY) + close.height
            bar = CGRect(x: windowFrame.minX, y: windowFrame.minY, width: windowFrame.width, height: depth)
        }
        if let toolbar = toolbarFrame(of: window) {
            bar = bar.map { $0.union(toolbar) } ?? toolbar
        }
        return bar
    }

    private func toolbarFrame(of window: AXUIElement) -> CGRect? {
        guard let toolbar = children(of: window).first(where: { string($0, kAXRoleAttribute) == kAXToolbarRole })
        else { return nil }
        return frame(of: toolbar)
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        guard limit(element) else { return nil }
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        guard error == .success else {
            if TitleBarHitTest.isFailedRead(error) { readFailed = true }
            return nil
        }
        return value
    }

    private func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        AXUIElement.from(attribute(element, name))
    }

    private func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    private func frame(of element: AXUIElement) -> CGRect? {
        guard let value = attribute(element, "AXFrame"), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(unsafeDowncast(value as AnyObject, to: AXValue.self), .cgRect, &rect) else { return nil }
        return rect
    }
}
