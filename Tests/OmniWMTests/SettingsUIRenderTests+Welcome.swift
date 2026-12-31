// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import SwiftUI
import XCTest

#if OMNIWM_LIVE_CHECKS

    @MainActor
    extension SettingsUIRenderTests {
        func testWelcomePagesShowTheirWordsInLightAndDark() async throws {
            try requireNativeRendering()
            let fixture = try Fixture()
            try await fixture.prepare()
            do {
                let setup = WelcomeSetup(settings: fixture.settings)
                let preset = WelcomePreset(.tiling, animations: true, replaceShortcuts: true)
                let monitor = try XCTUnwrap(fixture.controller.workspaceManager.monitors.first)
                let desk = WelcomeDesk(setup: setup, display: WelcomeDisplay(monitor, of: fixture.controller))
                for dark in [false, true] {
                    try await render(
                        WelcomeChoose(current: nil, choose: { _ in }, quickSetup: {}, skip: {}),
                        fixture: fixture, windowClass: WindowClass(size: WelcomeChoose.size, dark: dark),
                        name: "welcome-choose-\(dark)",
                        requiredText: ["How should your windows make room?", "Use Tiling", "Use Scrolling Columns"]
                    )
                    try await render(
                        WelcomeQuick(preset: preset, use: { _ in }, back: {}),
                        fixture: fixture, windowClass: WindowClass(size: WelcomeQuick.size, dark: dark),
                        name: "welcome-quick-\(dark)",
                        requiredText: ["What do you know already?", "Move windows smoothly", "Use This Setup"]
                    )
                    try await render(
                        WelcomeRead(sentences: desk.sentences, canUndo: true, undo: {}, done: {}),
                        fixture: fixture, windowClass: WindowClass(size: WelcomeRead.size, dark: dark),
                        name: "welcome-read-\(dark)",
                        requiredText: ["That’s your desktop now", "Undo Everything", "Done"]
                    )
                }
            } catch {
                await fixture.close()
                throw error
            }
            await fixture.close()
        }
    }
#endif
