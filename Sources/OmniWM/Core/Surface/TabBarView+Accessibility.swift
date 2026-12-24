// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension TabBarView {
    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .group
    }

    override func accessibilityChildren() -> [Any]? {
        accessibilityTabElements
    }

    override func accessibilitySelectedChildren() -> [Any]? {
        accessibilityTabElements.filter(\.isSelected)
    }

    override func accessibilityLabel() -> String? {
        "Window tabs"
    }

    override func accessibilityValue() -> Any? {
        guard !tabs.isEmpty else { return "No tabs" }
        let clampedActiveVisualIndex = min(max(0, activeVisualIndex), tabs.count - 1)
        return "Tab \(clampedActiveVisualIndex + 1) of \(tabs.count) selected"
    }

    override func accessibilityHelp() -> String? {
        "Click a tab to select its window."
    }

    private var accessibleTabIndices: some Collection<Int> {
        tabs.indices.lazy.filter { self.tabs[$0].token != nil }
    }

    func refreshAccessibilityFrames() {
        guard accessibilityTabElements.lazy.map(\.visualIndex).elementsEqual(accessibleTabIndices) else {
            refreshAccessibilityElements()
            NSAccessibility.post(element: self, notification: .layoutChanged)
            return
        }
        var framesChanged = false
        for element in accessibilityTabElements {
            framesChanged = element.updateScreenFrame(screenFrame(forTab: element.visualIndex)) || framesChanged
        }
        if framesChanged {
            NSAccessibility.post(element: self, notification: .layoutChanged)
        }
    }

    func refreshAccessibilityElements() {
        let existingElements = Dictionary(
            accessibilityTabElements.map { ($0.visualIndex, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        accessibilityTabElements = accessibleTabIndices.map { visualIndex in
            let tab = tabs[visualIndex]
            let screenFrame = screenFrame(forTab: visualIndex)
            if let element = existingElements[visualIndex] {
                element.update(tab: tab, screenFrame: screenFrame)
                return element
            }
            return TabRailAccessibilityElement(
                parent: self,
                tab: tab,
                screenFrame: screenFrame,
                pressAction: { [weak self] visualIndex in
                    self?.performAccessibilitySelection(visualIndex)
                }
            )
        }
        updateAccessibilitySelection(postNotification: false)
    }

    func updateAccessibilitySelection(postNotification: Bool) {
        for element in accessibilityTabElements {
            element.updateSelected(element.visualIndex == activeVisualIndex, postNotification: postNotification)
        }
    }

    private func performAccessibilitySelection(_ visualIndex: Int) {
        guard tab(atVisualIndex: visualIndex) != nil else { return }
        onSelect?(visualIndex)
    }

    private func screenFrame(forTab visualIndex: Int) -> CGRect {
        guard let window, let tabRect = tabRect(for: visualIndex) else { return .zero }
        var rect = tabRect.intersection(bounds)
        if rect.isEmpty {
            let edgeX = tabRect.maxX <= bounds.minX ? bounds.minX : bounds.maxX
            rect = CGRect(x: edgeX, y: bounds.minY, width: 0, height: bounds.height)
        }
        return window.convertToScreen(convert(rect, to: nil))
    }
}
