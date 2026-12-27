// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Foundation

final class ChatGPTSettingsControls {
    enum Failure: LocalizedError {
        case unavailable

        var errorDescription: String? {
            String(localized: "ChatGPT’s Settings control was unavailable. The theme is saved.")
        }
    }

    private let application: AXUIElement
    private let pid: pid_t
    private var enteredSettings = false
    private var restoreManualAccessibility = false

    init(pid: pid_t) {
        self.pid = pid
        application = AXUIElementCreateApplication(pid)
    }

    // Electron exposes this flag so third-party assistive apps can request its web accessibility tree.
    func prepareAccessibility() {
        let key = "AXManualAccessibility"
        let previous = (attribute(application, key) as? NSNumber)?.boolValue
        guard previous != true else { return }
        if AXUIElementSetAttributeValue(application, key as CFString, kCFBooleanTrue) == .success, previous == false {
            restoreManualAccessibility = true
        }
    }

    deinit {
        if restoreManualAccessibility {
            AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanFalse)
        }
    }

    func isFocused(_ window: AXUIElement) -> Bool {
        guard let focused = AXUIElement.from(attribute(application, kAXFocusedWindowAttribute)) else { return false }
        return CFEqual(focused, window)
    }

    func settingsWindow(restoring: Bool = false) -> AXUIElement? {
        let windows = attribute(application, kAXWindowsAttribute) as? [AXUIElement] ?? []
        if let dedicated = windows.first(where: isDedicated) { return dedicated }
        guard let focused = AXUIElement.from(attribute(application, kAXFocusedWindowAttribute)) else { return nil }
        if isDedicated(focused) { return focused }
        // Older versions present Settings inside the chat window.
        let landmark = search(
            focused, attributes: ["AXRole", "AXSubrole", "AXChildren"], restoring: restoring
        ) { element, role, values in
            guard role == "AXGroup", (values[1] as? String) == "AXLandmarkNavigation" else { return false }
            return (attribute(element, kAXTitleAttribute) as? String) == "Settings" ||
                (attribute(element, kAXDescriptionAttribute) as? String) == "Settings"
        }
        return landmark == nil ? nil : focused
    }

    func openSettings() throws {
        let wasInSettings = settingsWindow() != nil
        guard let item = commandMenuItem(key: ",") else { throw Failure.unavailable }
        try press(item)
        enteredSettings = !wasInSettings
    }

    private func commandMenuItem(key: String, title: String? = nil, restoring: Bool = false) -> AXUIElement? {
        guard let menu = AXUIElement.from(attribute(application, kAXMenuBarAttribute)) else { return nil }
        return search(
            menu,
            attributes: ["AXRole", "AXMenuItemCmdChar", "AXMenuItemCmdModifiers", "AXTitle", "AXChildren"],
            restoring: restoring
        ) {
            _, role, fields in
            role == "AXMenuItem" && (fields[1] as? String) == key &&
                (fields[2] as? NSNumber)?.intValue == 0 && (title == nil || (fields[3] as? String) == title)
        }
    }

    func find(_ label: String, roles: Set<String>, in window: AXUIElement, restoring: Bool = false) -> AXUIElement? {
        let root = settingsWebArea(in: window) ?? window
        return search(
            root, attributes: ["AXRole", "AXTitle", "AXDescription", "AXPlaceholderValue", "AXChildren"],
            restoring: restoring
        ) {
            element, role, values in
            guard roles.contains(role) else { return false }
            return (values[1] as? String) == label || (values[2] as? String) == label ||
                (values[3] as? String) == label || (role == "AXStaticText" && value(element) == label)
        }
    }

    func activateFocusedAppearance(in window: AXUIElement) async throws {
        try await activateFocusedControl(label: "Appearance", roles: ["AXButton"], in: window)
    }

    func activateFocusedImport(dark: Bool, in window: AXUIElement) async throws {
        let label = dark ? "Import Dark theme" : "Import Light theme"
        try await activateFocusedControl(label: label, roles: ["AXButton", "AXPopUpButton"], in: window)
    }

    func submitFocusedImport(_ field: AXUIElement, text: String, dark: Bool, in window: AXUIElement) async throws {
        let label = dark ? "Dark theme share string" : "Light theme share string"
        guard let current = find(label, roles: ["AXTextArea", "AXTextField"], in: window), CFEqual(current, field),
              value(field) == text else { throw Failure.unavailable }
        try await activateFocusedControl(
            label: "Import theme",
            roles: ["AXButton"],
            in: window,
            dialogIsCurrent: { self.value(field) == text }
        )
    }

    private func activateFocusedControl(
        label: String, roles: Set<String>, in window: AXUIElement, dialogIsCurrent: (() -> Bool)? = nil
    ) async throws {
        try Task.checkCancellation()
        guard let webArea = settingsWebArea(in: window), isFrontmost(), isFocused(window),
              dialogIsCurrent?() ?? !containsDialog(in: webArea),
              let button = find(label, roles: roles, in: window), belongsToApp(button), enabled(button),
              AXUIElementSetAttributeValue(button, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
        else { throw Failure.unavailable }

        // The renderer receives DOM focus after the native AX focus has already changed.
        try await Task.sleep(for: .milliseconds(150))
        let deadline = ContinuousClock.now + .milliseconds(350)
        repeat {
            try Task.checkCancellation()
            guard isFrontmost(), isFocused(window), dialogIsCurrent?() != false else { throw Failure.unavailable }
            if let focused = AXUIElement.from(attribute(application, kAXFocusedUIElementAttribute)), CFEqual(
                focused,
                button
            ) {
                let returnKey: CGKeyCode = 36
                guard let down = CGEvent(keyboardEventSource: nil, virtualKey: returnKey, keyDown: true),
                      let up = CGEvent(keyboardEventSource: nil, virtualKey: returnKey, keyDown: false)
                else { throw Failure.unavailable }
                down.flags = []
                up.flags = []
                down.postToPid(pid)
                up.postToPid(pid)
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        throw Failure.unavailable
    }

    private func containsDialog(in webArea: AXUIElement) -> Bool {
        search(webArea, attributes: ["AXRole", "AXSubrole", "AXModal", "AXChildren"]) { _, role, attributes in
            role == "AXSheet" || role == "AXDialog" || (attributes[2] as? NSNumber)?.boolValue == true ||
                (attributes[1] as? String) == "AXApplicationDialog" ||
                (attributes[1] as? String) == "AXApplicationAlertDialog"
        } != nil
    }

    func enabled(_ element: AXUIElement) -> Bool {
        (attribute(element, kAXEnabledAttribute) as? NSNumber)?.boolValue == true
    }

    func isSelected(_ element: AXUIElement) -> Bool? {
        if let checked = attribute(element, kAXValueAttribute) as? NSNumber { return checked.boolValue }
        if (attribute(element, kAXSelectedAttribute) as? NSNumber)?.boolValue == true { return true }
        return nil
    }

    func showsColors(accent: String, background: String, ink: String, dark: Bool, in window: AXUIElement) -> Bool {
        func hex(_ value: String) -> String? {
            let digits = value.hasPrefix("#") ? value.dropFirst() : value[...]
            guard digits.utf8.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
            return digits.lowercased()
        }
        guard let accent = hex(accent), let background = hex(background), let ink = hex(ink) else { return false }
        let variant = dark ? "Dark" : "Light"
        var remaining = [
            variant + " custom accent color": accent, variant + " background color": background,
            variant + " ink color": ink
        ]
        let root = settingsWebArea(in: window) ?? window
        return search(root, attributes: ["AXRole", "AXTitle", "AXDescription", "AXChildren"]) { element, role, fields in
            guard role == "AXTextField" else { return false }
            for case let label as String in fields[1 ... 2] {
                guard let expected = remaining[label], let value = value(element),
                      hex(value) == expected else { continue }
                remaining.removeValue(forKey: label)
                break
            }
            return remaining.isEmpty
        } != nil
    }

    func value(_ element: AXUIElement) -> String? {
        attribute(element, kAXValueAttribute) as? String
    }

    func press(_ element: AXUIElement) throws {
        guard belongsToApp(element), enabled(element),
              AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
        else { throw Failure.unavailable }
    }

    func fillImportField(_ element: AXUIElement, text: String, dark: Bool, in window: AXUIElement) async throws {
        let label = dark ? "Dark theme share string" : "Light theme share string"
        let keys = ["AXRole", "AXTitle", "AXDescription", "AXPlaceholderValue"]
        guard belongsToApp(element), isFrontmost(), isFocused(window),
              let fields = attributes(element, keys: keys as CFArray),
              fields.count == keys.count, let role = fields[0] as? String,
              role == "AXTextField" || role == "AXTextArea",
              fields.dropFirst().contains(where: { ($0 as? String) == label }),
              enabled(element), let current = value(element), current.isEmpty || current == text
        else { throw Failure.unavailable }
        if current == text { return }

        func checkTarget() throws {
            try Task.checkCancellation()
            guard isFrontmost(), isFocused(window),
                  let focused = AXUIElement.from(attribute(application, kAXFocusedUIElementAttribute)),
                  CFEqual(focused, element)
            else { throw Failure.unavailable }
        }
        func waitForValue(_ expected: String, previous: String) async throws -> Bool {
            let until = ContinuousClock.now + .milliseconds(220)
            repeat {
                try checkTarget()
                let actual = value(element)
                if actual == expected { return true }
                guard actual == previous else { throw Failure.unavailable }
                try await Task.sleep(for: .milliseconds(15))
            } while ContinuousClock.now < until
            return false
        }

        try checkTarget()
        for key in [kAXValueAttribute, kAXSelectedTextAttribute] {
            guard value(element)?.isEmpty == true else { throw Failure.unavailable }
            if AXUIElementSetAttributeValue(element, key as CFString, text as CFString) == .success,
               try await waitForValue(text, previous: "") { return }
            try checkTarget()
        }

        throw Failure.unavailable
    }

    func cancelImport(_ input: AXUIElement, text: String, in window: AXUIElement) -> Bool {
        guard isFrontmost(), isFocused(window), belongsToApp(input), let current = value(input),
              current.isEmpty || current == text else { return false }
        var ancestor = input
        for _ in 0 ..< 12 {
            guard let parent = AXUIElement.from(attribute(ancestor, kAXParentAttribute)), belongsToApp(parent)
            else { return false }
            ancestor = parent
            let role = attribute(parent, kAXRoleAttribute) as? String
            let subrole = attribute(parent, kAXSubroleAttribute) as? String
            guard role == "AXDialog" || role == "AXSheet" || subrole == "AXApplicationDialog" else { continue }
            let cancel = search(parent, attributes: ["AXRole", "AXTitle", "AXChildren"], restoring: true) {
                _, role, fields in role == "AXButton" && (fields[1] as? String) == "Cancel"
            }
            guard let cancel, isFrontmost(), isFocused(window) else { return false }
            do {
                try press(cancel)
                return true
            } catch { return false }
        }
        return false
    }

    func closeSettings(_ window: AXUIElement) {
        guard enteredSettings, isFrontmost(), isFocused(window),
              let current = settingsWindow(restoring: true), CFEqual(current, window) else { return }
        enteredSettings = false
        // The window titled “Settings” can be the original chat; navigate back inside it.
        if let back = commandMenuItem(key: "[", title: "Back", restoring: true), enabled(back) {
            try? press(back)
        } else if let back = find("Back to app", roles: ["AXButton", "AXLink"], in: window, restoring: true) {
            try? press(back)
        }
    }

    func isDedicated(_ element: AXUIElement) -> Bool {
        let keys = ["AXRole", "AXTitle"]
        guard let fields = attributes(element, keys: keys as CFArray), fields.count == keys.count else { return false }
        return (fields[0] as? String) == "AXWindow" && (fields[1] as? String) == "Settings"
    }
}

extension ChatGPTSettingsControls {
    private func settingsWebArea(in window: AXUIElement) -> AXUIElement? {
        guard isDedicated(window), isFocused(window),
              let position = attribute(window, kAXPositionAttribute),
              let size = attribute(window, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var bounds = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &bounds),
              bounds.width > 0, bounds.height > 0
        else { return nil }
        let system = AXUIElementCreateSystemWide()
        for (x, y) in [(0.55, 0.48), (0.22, 0.62), (0.45, 0.35)] {
            let point = CGPoint(x: origin.x + x * bounds.width, y: origin.y + y * bounds.height)
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success else {
                continue
            }
            var current = hit
            for _ in 0 ..< 40 {
                guard let node = current, belongsToApp(node) else { break }
                if attribute(node, kAXRoleAttribute) as? String == "AXWebArea",
                   attribute(node, kAXTitleAttribute) as? String == "Settings" ||
                   attribute(node, kAXDescriptionAttribute) as? String == "Settings"
                {
                    // Electron may return a separate native wrapper from AXWindow. The system-wide
                    // hit-test, ancestor ownership, focused Settings window and web-area name
                    // identify the web tree independently of AXWindow wrapper equality.
                    return node
                }
                current = AXUIElement.from(attribute(node, kAXParentAttribute))
            }
        }
        return nil
    }

    private func isFrontmost() -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    private func belongsToApp(_ element: AXUIElement) -> Bool {
        var owner: pid_t = 0
        return AXUIElementGetPid(element, &owner) == .success && owner == pid
    }

    private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementSetMessagingTimeout(element, 0.2) == .success,
              AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success
        else { return nil }
        return result
    }

    private func attributes(_ element: AXUIElement, keys: CFArray) -> [Any]? {
        var result: CFArray?
        guard AXUIElementSetMessagingTimeout(element, 0.2) == .success,
              AXUIElementCopyMultipleAttributeValues(element, keys, [], &result) == .success
        else { return nil }
        return result as? [Any]
    }

    private func search(
        _ root: AXUIElement, attributes keys: [String], restoring: Bool = false,
        matches: (AXUIElement, String, [Any]) -> Bool
    ) -> AXUIElement? {
        let deadline = ContinuousClock.now + .milliseconds(650)
        let names = keys as CFArray
        var queue = [root]
        var seen: Set<AXUIElement> = [root]
        var index = 0
        while index < queue.count, ContinuousClock.now < deadline, restoring || !Task.isCancelled {
            let element = queue[index]
            index += 1
            guard let values = attributes(element, keys: names), values.count == keys.count,
                  let role = values[0] as? String
            else { continue }
            if matches(element, role, values) { return element }
            switch role {
            case "AXTextField",
                 "AXTextArea",
                 "AXStaticText",
                 "AXImage",
                 "AXSecureTextField": continue
            default: break
            }
            guard let children = values.last as? [AXUIElement] else { continue }
            for child in children where queue.count < 1200 && seen.insert(child).inserted {
                queue.append(child)
            }
        }
        return nil
    }
}
