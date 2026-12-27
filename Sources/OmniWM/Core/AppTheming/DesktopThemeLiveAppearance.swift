// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices

enum DesktopThemeLiveAppearance {
    enum Request: Sendable {
        case xcode(name: String, source: URL)
        case chrome(DesktopChromeThemePackage)

        var app: DesktopThemeApp {
            switch self {
            case .xcode: .xcode
            case .chrome: .chrome
            }
        }
    }

    enum Failure: LocalizedError {
        case accessibility, focus, controls, filePicker, developerMode, confirm

        var errorDescription: String? {
            switch self {
            case .accessibility: String(localized: "OmniWM needs Accessibility access to apply live desktop themes.")
            case .focus: String(localized: "The app lost focus during the live theme update.")
            case .controls: String(localized: "OmniWM could not find the app’s live theme controls.")
            case .filePicker: String(localized: "OmniWM could not select the generated theme in the app’s file picker.")
            case .developerMode: String(
                    localized: "Turn on Developer mode in chrome://extensions to use live theme sync."
                )
            case .confirm: String(localized: "The app did not confirm the live theme update.")
            }
        }
    }

    @MainActor private static var applying = false

    @MainActor static func apply(_ request: Request, to target: NSRunningApplication) async throws {
        guard AXIsProcessTrusted() else { throw Failure.accessibility }
        while applying {
            try await Task.sleep(for: .milliseconds(75))
        }
        try Task.checkCancellation()
        guard !target.isTerminated, target.bundleIdentifier == request.app.bundleID else { throw Failure.controls }
        applying = true
        let previous = NSWorkspace.shared.frontmostApplication
        defer {
            if target.isActive, let previous, previous != target, !previous.isTerminated {
                previous.activate(options: [])
            }
            applying = false
        }
        guard target.isActive || target.activate(options: []) else { throw Failure.focus }
        try await run(request, pid: target.processIdentifier)
    }

    @concurrent private static func run(_ request: Request, pid: pid_t) async throws {
        let controls = DesktopThemeLiveControls(pid: pid)
        let deadline = ContinuousClock.now + .seconds(2)
        while !controls.isFrontmost, .now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        try controls.checkFocus()
        switch request {
        case let .xcode(name, source):
            try await applyXcode(name: name, source: source, controls: controls)
        case let .chrome(package):
            try await applyChrome(package, controls: controls)
        }
    }

    private static func applyXcode(name: String, source: URL, controls: DesktopThemeLiveControls) async throws {
        let originalWindows = controls.windows
        let existing = controls.window.flatMap { xcodeAppearanceRow(in: $0, controls: controls) }
        var openedSettings = false
        var resolvedWindow: AXUIElement?
        defer {
            if openedSettings, controls.isFrontmost, let originalWindows, let current = controls.window,
               !originalWindows.contains(where: { CFEqual($0, current) }),
               resolvedWindow.map({ CFEqual($0, current) }) ?? (xcodeAppearanceRow(
                   in: current,
                   controls: controls,
                   restoring: true
               ) != nil),
               let close = AXUIElement.from(controls.attribute(current, kAXCloseButtonAttribute))
            {
                try? controls.press(close, restoring: true)
            }
        }
        if existing == nil {
            try controls.key(43, flags: .maskCommand)
            openedSettings = true
        }
        let settings: AXUIElement = try await controls.wait(.controls) {
            guard let window = controls.window,
                  xcodeAppearanceRow(in: window, controls: controls) != nil else { return nil }
            return window
        }
        resolvedWindow = settings
        guard controls.filePanel(in: settings) == nil else { throw Failure.controls }
        if let row = xcodeAppearanceRow(in: settings, controls: controls), xcodeThemeChooser(
            in: settings,
            controls: controls
        ) == nil {
            guard AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success else {
                throw Failure.controls
            }
        }
        if let themeTab = controls.find(settings, where: { element, role in
            role == "AXRadioButton" && controls.matches(element, "Theme")
        }), (controls.attribute(themeTab, kAXValueAttribute) as? NSNumber)?.boolValue == false {
            try controls.press(themeTab)
        }
        try await importXcodeTheme(name: name, source: source, in: settings, controls: controls)
    }

    private static func importXcodeTheme(
        name: String, source: URL, in settings: AXUIElement, controls: DesktopThemeLiveControls
    ) async throws {
        func selected() -> Bool {
            controls.find(settings) { element, role in
                role == "AXTextField" && controls.matches(element, "Name") &&
                    controls.text(element, kAXValueAttribute) == name
            } != nil
        }
        if selected() { return }
        let picker = try await controls.wait(.controls) { xcodeThemeChooser(in: settings, controls: controls) }
        try controls.press(picker)
        let importButton = try await controls.wait(.controls) {
            controls.button("Import...", in: settings) ?? controls.button("Import…", in: settings)
        }
        if let theme = controls.button(name, in: settings) {
            try controls.press(theme)
        } else {
            try controls.press(importButton)
            try await controls.choose(source, in: settings)
            if !selected() {
                do {
                    _ = try await controls.wait(.confirm, timeout: .milliseconds(650)) { selected() ? true : nil }
                } catch Failure.confirm {
                    let currentPicker = try await controls.wait(.controls) {
                        xcodeThemeChooser(in: settings, controls: controls)
                    }
                    try controls.press(currentPicker)
                    let theme = try await controls.wait(.confirm) { controls.button(name, in: settings) }
                    try controls.press(theme)
                }
            }
        }
        _ = try await controls.wait(.confirm) { selected() ? true : nil }
    }

    private static func xcodeAppearanceRow(
        in window: AXUIElement, controls: DesktopThemeLiveControls, restoring: Bool = false
    ) -> AXUIElement? {
        controls.find(window, restoring: restoring) { element, role in
            role == "AXRow" && (controls.matches(element, "Appearance") ||
                controls.find(element, restoring: restoring, where: { item, childRole in
                    childRole == "AXStaticText" && (controls.matches(item, "Appearance") ||
                        controls.text(item, kAXValueAttribute) == "Appearance")
                }) != nil)
        }
    }

    private static func xcodeThemeChooser(
        in settings: AXUIElement,
        controls: DesktopThemeLiveControls
    ) -> AXUIElement? {
        controls.find(settings) { element, role in
            role == "AXButton" && controls.matches(element, "Theme") &&
                (controls.matches(element, "Choose…") || controls.matches(element, "Choose..."))
        }
    }

    private static func applyChrome(
        _ package: DesktopChromeThemePackage, controls: DesktopThemeLiveControls
    ) async throws {
        let restoreWebAccessibility = controls.enableWebAccessibility()
        defer { restoreWebAccessibility() }
        let page = "chrome://extensions/"
        guard let window = controls.window, controls.filePanel(in: window) == nil else { throw Failure.controls }
        func extensionsPage() -> AXUIElement? {
            guard let current = controls.window, CFEqual(window, current),
                  let web = activeChromePage(in: window, controls: controls), web.url == page
            else { return nil }
            return web.element
        }
        let originalTabs = controls.browserTabs(in: window).flatMap { tabs in
            tabs.filter(controls.isSelectedTab).count == 1 ? Set(tabs) : nil
        }
        var sentNewTab = false
        var openedTab: AXUIElement?
        var openedPage: AXUIElement?
        defer {
            if sentNewTab, controls.isFrontmost, let current = controls.window, CFEqual(window, current),
               controls.filePanel(in: window, restoring: true) == nil
            {
                let sameTab = openedTab.map(controls.isSelectedTab) ?? (
                    Self.newChromeTab(in: window, original: originalTabs, controls: controls, restoring: true) != nil
                )
                if let web = Self.activeChromePage(in: window, controls: controls, restoring: true),
                   Self.canCloseChromeTab(
                       sameTab: sameTab, tracksTabs: originalTabs != nil,
                       openedPage: openedPage, active: web, extensionsURL: page
                   )
                {
                    try? controls.key(13, flags: .maskCommand, restoring: true)
                }
            }
        }
        try controls.key(17, flags: .maskCommand)
        sentNewTab = true
        try await navigateChromeAddress(to: page, in: window, controls: controls) {
            guard originalTabs != nil else { return true }
            openedTab = newChromeTab(in: window, original: originalTabs, controls: controls)
            return openedTab != nil
        }
        let webArea = try await controls.wait(.controls) { extensionsPage() }
        openedPage = webArea
        try await importChromeTheme(package, in: webArea, window: window, controls: controls)
    }

    private static func navigateChromeAddress(
        to page: String, in window: AXUIElement, controls: DesktopThemeLiveControls, identifyTab: () -> Bool
    ) async throws {
        let address: AXUIElement = try await controls.wait(.controls) {
            guard let field = controls.focusedElement, controls.matches(field, "Address and search bar"),
                  let current = controls.window, CFEqual(window, current), identifyTab() else { return nil }
            return field
        }
        try controls.fill(address, with: page)
        _ = try await controls.wait(.controls) {
            guard let current = controls.focusedElement, CFEqual(current, address),
                  controls.text(address, kAXValueAttribute) == page else { return nil as Bool? }
            return true
        }
        try controls.key(36)
    }

    private static func activeChromePage(
        in window: AXUIElement, controls: DesktopThemeLiveControls, restoring: Bool = false
    ) -> (element: AXUIElement, url: String)? {
        guard let web = controls.find(window, restoring: restoring, where: { _, role in role == "AXWebArea" }),
              let url = controls.attribute(web, kAXURLAttribute) as? URL
        else { return nil }
        return (web, url.absoluteString)
    }

    private static func canCloseChromeTab(
        sameTab: Bool, tracksTabs: Bool, openedPage: AXUIElement?,
        active: (element: AXUIElement, url: String), extensionsURL: String
    ) -> Bool {
        if let openedPage {
            return (!tracksTabs || sameTab) && active.url == extensionsURL && CFEqual(openedPage, active.element)
        }
        return sameTab && [extensionsURL, "chrome://newtab/", "chrome://new-tab-page/"].contains(active.url)
    }

    private static func newChromeTab(
        in window: AXUIElement, original: Set<AXUIElement>?, controls: DesktopThemeLiveControls,
        restoring: Bool = false
    ) -> AXUIElement? {
        guard let original, !original.isEmpty,
              let tabs = controls.browserTabs(in: window, restoring: restoring), original.isSubset(of: Set(tabs))
        else { return nil }
        let added = tabs.filter { !original.contains($0) }
        guard added.count == 1, let tab = added.first, controls.isSelectedTab(tab) else { return nil }
        return tab
    }

    private static func importChromeTheme(
        _ package: DesktopChromeThemePackage, in webArea: AXUIElement, window: AXUIElement,
        controls: DesktopThemeLiveControls
    ) async throws {
        let load = try await controls.wait(.developerMode) { controls.button("Load unpacked", in: webArea) }
        let cache = package.cache
        let previous = try? cache.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        try controls.press(load)
        try await controls.choose(package.directory, in: window) { try package.verify() }
        _ = try await controls.wait(.confirm, timeout: .seconds(5)) {
            let freshURL = URL(fileURLWithPath: cache.path)
            let current = try? freshURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            guard let current, current != previous else { return nil as Bool? }
            return true
        }
    }
}
