// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices

final class DesktopThemeLiveControls {
    private let pid: pid_t
    private let app: AXUIElement

    init(pid: pid_t) {
        self.pid = pid
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
    }

    var isFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    var window: AXUIElement? {
        AXUIElement.from(attribute(app, kAXFocusedWindowAttribute))
    }

    var windows: [AXUIElement]? {
        attribute(app, kAXWindowsAttribute) as? [AXUIElement]
    }

    var focusedElement: AXUIElement? {
        AXUIElement.from(attribute(app, kAXFocusedUIElementAttribute))
    }

    func browserTabs(in window: AXUIElement, restoring: Bool = false) -> [AXUIElement]? {
        guard let strip = find(window, restoring: restoring, where: { _, role in role == "AXTabGroup" })
        else { return nil }
        if let tabs = attribute(strip, kAXTabsAttribute) as? [AXUIElement], !tabs.isEmpty { return tabs }
        return (attribute(strip, kAXChildrenAttribute) as? [AXUIElement])?.filter {
            text($0, kAXRoleAttribute) == "AXRadioButton"
        }
    }

    func isSelectedTab(_ tab: AXUIElement) -> Bool {
        let selected = attribute(tab, kAXSelectedAttribute) as? NSNumber
            ?? (attribute(tab, kAXValueAttribute) as? NSNumber)
        return selected?.boolValue == true
    }

    func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    func text(_ element: AXUIElement, _ key: String) -> String? {
        attribute(element, key) as? String
    }

    func matches(_ element: AXUIElement, _ label: String) -> Bool {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute].contains {
            text(element, $0) == label
        }
    }

    func enableWebAccessibility() -> () -> Void {
        let key = "AXEnhancedUserInterface"
        let prior = attribute(app, key) as? NSNumber
        guard prior?.boolValue == false,
              AXUIElementSetAttributeValue(app, key as CFString, kCFBooleanTrue) == .success else { return {} }
        return {
            AXUIElementSetAttributeValue(self.app, key as CFString, kCFBooleanFalse)
        }
    }

    func find(
        _ root: AXUIElement, restoring: Bool = false, where matches: (AXUIElement, String) -> Bool
    ) -> AXUIElement? {
        var queue = [root]
        var seen: Set<AXUIElement> = [root]
        let deadline = ContinuousClock.now + .milliseconds(500)
        var index = 0
        while index < queue.count, .now < deadline, restoring || !Task.isCancelled {
            let element = queue[index]
            index += 1
            guard let role = text(element, kAXRoleAttribute) else { continue }
            if matches(element, role) { return element }
            if ["AXTextArea", "AXTextField", "AXStaticText", "AXImage", "AXSecureTextField"].contains(role) { continue }
            for child in attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
                where queue.count < 1000 && seen.insert(child).inserted
            {
                queue.append(child)
            }
        }
        return nil
    }

    func button(_ label: String, in root: AXUIElement, restoring: Bool = false) -> AXUIElement? {
        find(root, restoring: restoring) { element, role in
            ["AXButton", "AXPopUpButton", "AXMenuItem", "AXRadioButton"].contains(role) && self.matches(element, label)
        }
    }

    func press(_ control: AXUIElement, restoring: Bool = false) throws {
        try checkFocus(restoring: restoring)
        var owner: pid_t = 0
        guard AXUIElementGetPid(control, &owner) == .success, owner == pid,
              (attribute(control, kAXEnabledAttribute) as? NSNumber)?.boolValue != false,
              AXUIElementPerformAction(control, kAXPressAction as CFString) == .success
        else {
            throw DesktopThemeLiveAppearance.Failure.controls
        }
    }

    func checkFocus(restoring: Bool = false) throws {
        if !restoring { try Task.checkCancellation() }
        guard isFrontmost else { throw DesktopThemeLiveAppearance.Failure.focus }
    }

    func key(_ code: CGKeyCode, flags: CGEventFlags = [], unicode: String? = nil, restoring: Bool = false) throws {
        try checkFocus(restoring: restoring)
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
        else {
            throw DesktopThemeLiveAppearance.Failure.controls
        }
        down.flags = flags
        up.flags = flags
        if let unicode {
            let characters = Array(unicode.utf16)
            down.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: characters)
            up.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: characters)
        }
        down.postToPid(pid)
        up.postToPid(pid)
    }

    func fill(_ field: AXUIElement, with value: String) throws {
        try checkFocus()
        guard let focusedElement, CFEqual(focusedElement, field),
              text(field, kAXRoleAttribute) == "AXTextField" || text(field, kAXRoleAttribute) == "AXComboBox"
        else {
            throw DesktopThemeLiveAppearance.Failure.controls
        }
        if AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, value as CFString) == .success,
           text(field, kAXValueAttribute) == value { return }
        try key(0, flags: .maskCommand)
        var pending = value[...]
        while !pending.isEmpty {
            let part = pending.prefix(12)
            try key(0, unicode: String(part))
            pending = pending.dropFirst(part.count)
        }
    }

    func filePanel(in original: AXUIElement, restoring: Bool = false) -> AXUIElement? {
        guard let window else { return nil }
        for root in [window, original] {
            if let panel = find(root, restoring: restoring, where: { element, _ in
                self.text(element, kAXIdentifierAttribute) == "open-panel"
            }) { return panel }
        }
        return nil
    }

    func choose(
        _ url: URL, in original: AXUIElement, beforeSubmit: () throws -> Void = {}
    ) async throws {
        let panel = try await wait(.filePicker) { self.filePanel(in: original) }
        var pathSheet: AXUIElement?
        var submitted = false
        defer {
            if !submitted, isFrontmost {
                if let pathSheet, let active = window, CFEqual(active, pathSheet),
                   let close = button("CloseButton", in: pathSheet, restoring: true)
                {
                    try? press(close, restoring: true)
                }
                if let active = filePanel(in: original, restoring: true), CFEqual(active, panel),
                   let cancel = button("Cancel", in: active, restoring: true)
                {
                    try? press(cancel, restoring: true)
                }
            }
        }
        try key(5, flags: [.maskCommand, .maskShift])
        let field: AXUIElement = try await wait(.filePicker) {
            guard let focus = self.focusedElement, self.matches(focus, "PathTextField"), let window = self.window else {
                return nil
            }
            let goTo = self.find(window) { element, _ in self.matches(element, "GoToWindow") }
                ?? self.find(panel) { element, _ in self.matches(element, "GoToWindow") }
            guard let goTo, self.find(goTo, where: { element, _ in CFEqual(element, focus) }) != nil else {
                return nil
            }
            pathSheet = goTo
            return focus
        }
        try fill(field, with: url.path)
        _ = try await wait(.filePicker) {
            guard let focus = self.focusedElement, CFEqual(field, focus) else { return nil as Bool? }
            return self.text(field, kAXValueAttribute) == url.path ? true : nil
        }
        try key(36)
        let confirmation: AXUIElement = try await wait(.filePicker) {
            guard let current = self.filePanel(in: original), CFEqual(current, panel) else { return nil }
            return self.confirmationButton(for: url, in: current)
        }
        try beforeSubmit()
        try press(confirmation)
        submitted = true
        _ = try await wait(.filePicker) { self.filePanel(in: original) == nil ? true : nil }
    }

    private func confirmationButton(for url: URL, in current: AXUIElement) -> AXUIElement? {
        let item = self.find(current) { element, role in
            if let actual = self.attribute(element, kAXURLAttribute) as? URL,
               actual.isFileURL, actual.resolvingSymlinksInPath().path == url.path
            {
                var candidate: AXUIElement? = element
                for _ in 0 ..< 5 {
                    guard let node = candidate, !CFEqual(node, current) else { break }
                    if (self.attribute(node, kAXSelectedAttribute) as? NSNumber)?.boolValue == true { return true }
                    candidate = AXUIElement.from(self.attribute(node, kAXParentAttribute))
                }
            }
            return url.hasDirectoryPath && role == "AXPopUpButton" &&
                (self.matches(element, url.lastPathComponent) || self.text(element, kAXValueAttribute) == url
                    .lastPathComponent)
        }
        guard item != nil else { return nil }
        return self.button("Open", in: current) ?? self.button("Select", in: current)
            ?? self.button("Choose", in: current)
    }

    func wait<T>(
        _ failure: DesktopThemeLiveAppearance.Failure,
        timeout: Duration = .seconds(3),
        read: () throws -> T?
    ) async throws -> T {
        let deadline = ContinuousClock.now + timeout
        repeat {
            try checkFocus()
            if let value = try read() { return value }
            try await Task.sleep(for: .milliseconds(75))
        } while .now < deadline
        throw failure
    }
}
