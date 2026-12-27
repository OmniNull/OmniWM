// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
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
                fixture.settings.quakeTerminal.enabled = false
                let quakeCommand = HotkeyCommand.presentation(.quakeTerminal)
                let quake = try XCTUnwrap(fixture.settings.hotkeyBindings.first { $0.command == quakeCommand })
                let configuredTrigger = HotkeyTrigger.chord(KeyBinding(keyCode: UInt32(kVK_F13), modifiers: 0))
                fixture.settings.updateTrigger(for: quake.id, newTrigger: configuredTrigger)
                let effective = fixture.settings.hotkeyBindings.filter { $0.command != quakeCommand }
                let cases: [(step: WelcomeView.Step, text: [String])] = [
                    (
                        .system, [
                            "Check Your Mac",
                            "Accessibility",
                            "Input Monitoring",
                            "Displays have separate Spaces",
                            "Stage Manager",
                            "Continue"
                        ]
                    ),
                    (
                        .themes, [
                            "Choose a Desktop Theme",
                            "Save Your Current Appearance",
                            "Save Theme",
                            "Desktop Themes",
                            "Apply Theme",
                            "Continue"
                        ]
                    ),
                    (
                        .tour, [
                            "Try OmniWM",
                            WelcomeFeature.quakeTerminal.title,
                            WelcomeFeature.barMenus.actionTitle,
                            HotkeySettingsDisplayModel.displayString(for: configuredTrigger)
                        ]
                    )
                ]
                for dark in [false, true] {
                    let windowClass = WindowClass(size: WelcomeView.minimumSize, dark: dark)
                    for (step, requiredText) in cases {
                        try await render(
                            WelcomeView(
                                settings: fixture.settings,
                                themeController: fixture.controller,
                                reason: .firstRun,
                                initialStep: step,
                                tourBindings: { effective },
                                onOpenMonitorSetup: {},
                                onOpenSettings: { _ in },
                                onDone: {}
                            ),
                            fixture: fixture, windowClass: windowClass,
                            name: "welcome-\(step)-\(windowClass.suffix)", requiredText: requiredText
                        )
                    }
                }
            } catch {
                await fixture.close()
                throw error
            }
            await fixture.close()
        }
    }
#endif
