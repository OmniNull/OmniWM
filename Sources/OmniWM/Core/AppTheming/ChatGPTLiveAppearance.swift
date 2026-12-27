// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

enum ChatGPTLiveAppearance {
    enum Failure: LocalizedError {
        case accessibility, focus, settings, openImport, enterTheme, confirm

        var errorDescription: String? {
            switch self {
            case .accessibility: String(localized: "OmniWM needs Accessibility access to update ChatGPT.")
            case .focus: String(localized: "ChatGPT lost focus during the theme change.")
            case .settings: String(localized: "Could not open ChatGPT’s Appearance settings.")
            case .openImport: String(localized: "Could not find the matching Import control in ChatGPT.")
            case .enterTheme: String(localized: "Could not enter the theme in ChatGPT’s Import dialog.")
            case .confirm: String(localized: "ChatGPT did not confirm the theme import.")
            }
        }
    }

    @MainActor static func apply(to target: NSRunningApplication, dark: Bool, importText: String) async throws {
        try Task.checkCancellation()
        guard AXIsProcessTrusted() else { throw Failure.accessibility }
        let previous = NSWorkspace.shared.frontmostApplication
        guard !target.isTerminated, target.bundleIdentifier == DesktopThemeApp.chatGPT.bundleID,
              target.isActive || target.activate(options: []) else { throw Failure.focus }
        var restoreFocus = true
        defer {
            if restoreFocus, let previous, previous != target, previous != NSRunningApplication.current,
               !previous.isTerminated, target.isActive
            {
                previous.activate(options: [])
            }
        }
        do {
            try await run(pid: target.processIdentifier, dark: dark, text: importText)
        } catch Failure.focus {
            restoreFocus = false
            throw Failure.focus
        }
    }

    @concurrent private static func run(pid: pid_t, dark: Bool, text: String) async throws {
        let controls = ChatGPTSettingsControls(pid: pid)
        controls.prepareAccessibility()
        _ = try await wait(.focus) { isFrontmost(pid) ? true : nil }
        var opened: AXUIElement?
        defer {
            if let window = opened ?? controls.settingsWindow(restoring: true) { controls.closeSettings(window) }
        }
        let window = try await settingsWindow(controls, pid: pid)
        opened = window
        let session = ImportSession(controls: controls, pid: pid, window: window, dark: dark)
        try session.checkFocus()
        let colors = try expectedColors(in: text)
        guard session.field() == nil, session.button("Import theme") == nil else { throw Failure.openImport }
        var priorMode: String?
        var importField: AXUIElement?
        do {
            try await session.selectSystemAppearance { priorMode = $0 }
            let input = try await session.submit(text) { importField = $0 }
            try await session.confirmImport(input, text: text, colors: colors)
        } catch {
            if let priorMode { await session.restoreAppearance(priorMode, input: importField, text: text) }
            throw error
        }
    }

    private static func settingsWindow(_ controls: ChatGPTSettingsControls, pid: pid_t) async throws -> AXUIElement {
        let existing = controls.settingsWindow()
        if let existing, controls.isFocused(existing) {
            return existing
        } else {
            do { try controls.openSettings() } catch { throw Failure.settings }
            return try await wait(.settings) {
                guard isFrontmost(pid) else { throw Failure.focus }
                guard let found = controls.settingsWindow(), controls.isFocused(found) else { return nil }
                return found
            }
        }
    }

    private struct ImportSession {
        let controls: ChatGPTSettingsControls
        let pid: pid_t
        let window: AXUIElement
        let dark: Bool

        private var variant: String {
            dark ? "Dark" : "Light"
        }

        private var trigger: String {
            "Import " + variant + " theme"
        }

        func checkFocus() throws {
            try Task.checkCancellation()
            guard ChatGPTLiveAppearance.isFrontmost(pid), controls.isFocused(window) else { throw Failure.focus }
        }

        func button(_ label: String) -> AXUIElement? {
            controls.find(label, roles: ["AXButton", "AXPopUpButton", "AXLink"], in: window)
        }

        func field(restoring: Bool = false) -> AXUIElement? {
            controls.find(
                variant + " theme share string", roles: ["AXTextArea", "AXTextField"], in: window, restoring: restoring
            )
        }

        private func radio(_ label: String, restoring: Bool = false) -> AXUIElement? {
            controls.find(label, roles: ["AXRadioButton"], in: window, restoring: restoring)
        }

        func selectSystemAppearance(recordingPriorMode: (String) -> Void) async throws {
            if radio("System") == nil && button(trigger) == nil {
                let appearance = try await ChatGPTLiveAppearance.wait(.settings) {
                    try checkFocus()
                    return button("Appearance")
                }
                try checkFocus()
                try controls.press(appearance)
                do {
                    _ = try await ChatGPTLiveAppearance.wait(.settings, timeout: .milliseconds(350)) {
                        try checkFocus()
                        return radio("System")
                    }
                } catch Failure.settings {
                    try checkFocus()
                    try await controls.activateFocusedAppearance(in: window)
                }
            }
            let system = try await ChatGPTLiveAppearance.wait(.settings) {
                try checkFocus()
                return radio("System")
            }
            guard controls.isSelected(system) != true else { return }
            guard let prior = ["Light", "Dark"].first(where: { label in
                radio(label).flatMap(controls.isSelected) == true
            }) else {
                // Some builds don’t expose radio state. Import directly if the matching control is visible.
                guard button(trigger) != nil else { throw Failure.settings }
                return
            }
            try checkFocus()
            recordingPriorMode(prior)
            try controls.press(system)
            _ = try await ChatGPTLiveAppearance.wait(.settings) {
                try checkFocus()
                return radio("System").flatMap { controls.isSelected($0) == true ? true : nil }
            }
        }

        func restoreAppearance(_ prior: String, input: AXUIElement?, text: String) async {
            guard ChatGPTLiveAppearance.isFrontmost(pid), controls.isFocused(window) else { return }
            if let field = field(restoring: true) {
                guard let input, CFEqual(input, field), controls.cancelImport(input, text: text, in: window)
                else { return }
                let deadline = ContinuousClock.now + .milliseconds(350)
                while self.field(restoring: true) != nil {
                    guard .now < deadline, ChatGPTLiveAppearance.isFrontmost(pid), controls.isFocused(window)
                    else { return }
                    // Cleanup also runs after the import task is cancelled.
                    await Task.detached { try? await Task.sleep(for: .milliseconds(50)) }.value
                }
            }
            guard let system = radio("System", restoring: true), controls.isSelected(system) == true,
                  let original = radio(prior, restoring: true), ChatGPTLiveAppearance.isFrontmost(pid),
                  controls.isFocused(window)
            else { return }
            try? controls.press(original)
        }

        func submit(_ text: String, recordingInput: (AXUIElement) -> Void) async throws -> AXUIElement {
            let importButton = try await ChatGPTLiveAppearance.wait(.openImport) {
                try checkFocus()
                return button(trigger)
            }
            try controls.press(importButton)
            let input: AXUIElement
            do {
                input = try await ChatGPTLiveAppearance.wait(.openImport, timeout: .milliseconds(600)) {
                    try checkFocus()
                    return field()
                }
            } catch Failure.openImport {
                try checkFocus()
                try await controls.activateFocusedImport(dark: dark, in: window)
                input = try await ChatGPTLiveAppearance.wait(.openImport) {
                    try checkFocus()
                    return field()
                }
            }
            recordingInput(input)
            do { try await controls.fillImportField(input, text: text, dark: dark, in: window) } catch {
                throw Failure.enterTheme
            }
            let submit = try await ChatGPTLiveAppearance.wait(.enterTheme) {
                try checkFocus()
                guard let submit = button("Import theme"), controls.enabled(submit),
                      controls.value(input) == text else { return nil as AXUIElement? }
                return submit
            }
            try controls.press(submit)
            return input
        }

        func confirmImport(_ input: AXUIElement, text: String, colors: ShareColors) async throws {
            func confirmed() throws -> Bool? {
                try checkFocus()
                guard field() == nil else { return nil as Bool? }
                let confirmed = controls.showsColors(
                    accent: colors.accent,
                    background: colors.surface,
                    ink: colors.ink,
                    dark: dark,
                    in: window
                )
                    || controls.find(variant + " theme imported", roles: ["AXStaticText", "AXGroup"], in: window) != nil
                return confirmed ? true : nil
            }
            do {
                _ = try await ChatGPTLiveAppearance.wait(.confirm, timeout: .milliseconds(650), until: confirmed)
            } catch Failure.confirm {
                try checkFocus()
                if let current = field(), CFEqual(current, input), controls.value(current) == text,
                   let confirm = button("Import theme"), controls.enabled(confirm)
                {
                    try await controls.submitFocusedImport(current, text: text, dark: dark, in: window)
                }
                _ = try await ChatGPTLiveAppearance.wait(.confirm, until: confirmed)
            }
        }
    }

    private struct ShareColors: Decodable {
        let accent: String
        let surface: String
        let ink: String
    }

    private struct Share: Decodable {
        let theme: ShareColors
    }

    private static func expectedColors(in text: String) throws -> ShareColors {
        guard text.hasPrefix(ChatGPTDesktopTheme.sharePrefix),
              let share = try? JSONDecoder().decode(
                  Share.self,
                  from: Data(text.dropFirst(ChatGPTDesktopTheme.sharePrefix.count).utf8)
              )
        else { throw Failure.enterTheme }
        return share.theme
    }

    private static func isFrontmost(_ pid: pid_t) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    private static func wait<T>(
        _ failure: Failure,
        timeout: Duration = .seconds(3),
        until read: () throws -> T?
    ) async throws -> T {
        let deadline = ContinuousClock.now + timeout
        repeat {
            try Task.checkCancellation()
            if let value = try read() { return value }
            try await Task.sleep(for: .milliseconds(70))
        } while .now < deadline
        throw failure
    }
}
