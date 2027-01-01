// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

final class TabRailAccessibilityElement: NSAccessibilityElement {
    private weak var parentElement: AnyObject?
    private var tab: TabRailTabInfo
    private var screenFrame: CGRect
    private let pressAction: (Int) -> Void
    private let revealAction: (Int) -> Void
    private(set) var isSelected: Bool

    var visualIndex: Int {
        tab.visualIndex
    }

    init(
        parent: AnyObject,
        tab: TabRailTabInfo,
        screenFrame: CGRect,
        pressAction: @escaping (Int) -> Void,
        revealAction: @escaping (Int) -> Void = { _ in }
    ) {
        parentElement = parent
        self.tab = tab
        self.screenFrame = screenFrame
        self.pressAction = pressAction
        self.revealAction = revealAction
        isSelected = tab.isActive
        super.init()
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .radioButton
    }

    override func accessibilityLabel() -> String? {
        tab.accessibilityLabel
    }

    override func accessibilityValue() -> Any? {
        NSNumber(value: isSelected)
    }

    override func accessibilityParent() -> Any? {
        parentElement
    }

    override func accessibilityFrame() -> NSRect {
        screenFrame
    }

    override func isAccessibilityEnabled() -> Bool {
        true
    }

    override func accessibilityPerformPress() -> Bool {
        pressAction(tab.visualIndex)
        return true
    }

    override func setAccessibilityFocused(_ focused: Bool) {
        if focused { revealAction(tab.visualIndex) }
        super.setAccessibilityFocused(focused)
    }

    func update(tab: TabRailTabInfo, screenFrame: CGRect) {
        self.tab = tab
        self.screenFrame = screenFrame
    }

    @discardableResult
    func updateScreenFrame(_ screenFrame: CGRect) -> Bool {
        guard self.screenFrame != screenFrame else { return false }
        self.screenFrame = screenFrame
        return true
    }

    func updateSelected(_ selected: Bool, postNotification: Bool) {
        guard isSelected != selected else { return }
        isSelected = selected
        if postNotification {
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
    }
}

extension TabRailTabInfo {
    static func haveSameAccessibilityMetadata(_ lhs: [TabRailTabInfo], _ rhs: [TabRailTabInfo]) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { left, right in
            left.visualIndex == right.visualIndex
                && left.windowId == right.windowId
                && left.appName == right.appName
                && left.title == right.title
        }
    }
}
