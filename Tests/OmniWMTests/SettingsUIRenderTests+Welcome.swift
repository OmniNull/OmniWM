// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import SwiftUI
import XCTest

#if OMNIWM_LIVE_CHECKS

    @MainActor
    extension SettingsUIRenderTests {
        func testWelcomeWindowFitsItsMinimumSizeInLightAndDark() async throws {
            try requireNativeRendering()
            let fixture = try Fixture()
            try await fixture.prepare()
            do {
                fixture.settings.hotkeyBindings = HotkeyBindingRegistry.defaults()
                for dark in [false, true] {
                    let windowClass = WindowClass(size: WelcomeView.minimumSize, dark: dark)
                    let setup = WelcomeSetup(settings: fixture.settings)
                    let pages: [(WelcomeSetup.Step, [String])] = [
                        (
                            .system,
                            ["Check Your Mac", "Accessibility", "Input Monitoring", "Stage Manager", "Skip Setup"]
                        ),
                        (
                            .profile,
                            ["Where are you coming from?", "Just macOS", "Rectangle / Magnet", "PaperWM", "Continue"]
                        ),
                        (
                            .preferences,
                            ["Make it yours", "Mouse first", "Keyboard first", "OmniShell bar", "Apply Setup"]
                        ),
                        (.tour, ["Try OmniWM", "Bar Menus", "Command Palette", "Read Guide", "Get Started"])
                    ]
                    for (step, text) in pages {
                        setup.step = step
                        try await render(
                            WelcomeView(
                                setup: setup,
                                reason: .firstRun,
                                tourBindings: { fixture.settings.hotkeyBindings },
                                onOpenMonitorSetup: {},
                                onOpenSettings: { _ in },
                                onDone: {}
                            ),
                            fixture: fixture, windowClass: windowClass, name: "welcome-\(step)-\(windowClass.suffix)",
                            requiredText: text
                        )
                    }
                    fixture.settings.hotkeyBindings = []
                    fixture.settings.quakeTerminal.enabled = false
                    try await render(
                        WelcomeView(
                            setup: setup,
                            reason: .reopened,
                            tourBindings: { fixture.settings.hotkeyBindings },
                            onOpenMonitorSetup: {},
                            onOpenSettings: { _ in },
                            onDone: {}
                        ),
                        fixture: fixture, windowClass: windowClass,
                        name: "welcome-tour-unassigned-\(windowClass.suffix)",
                        requiredText: [
                            "Try OmniWM", "Bar Menus", "Command Palette", "Quake Terminal", "Unassigned",
                            "Turn it on in Quake Terminal Settings", "Done"
                        ]
                    )
                    fixture.settings.hotkeyBindings = HotkeyBindingRegistry.defaults()
                    fixture.settings.quakeTerminal.enabled = true
                }
            } catch {
                await fixture.close()
                throw error
            }
            await fixture.close()
        }
    }
#endif
