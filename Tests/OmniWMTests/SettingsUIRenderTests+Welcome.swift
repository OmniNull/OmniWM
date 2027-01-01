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
                let desk = WelcomeDesk(
                    setup: setup, display: WelcomeDisplay(monitor, of: fixture.controller), adjust: { _ in }
                )
                for dark in [false, true] {
                    try await render(
                        WelcomeChoose(current: nil, choose: { _ in }, quickSetup: {}, skip: {}),
                        fixture: fixture, windowClass: WindowClass(size: WelcomeChoose.size, dark: dark),
                        name: "welcome-choose-\(dark)",
                        requiredText: ["How should your windows make room?", "Use Splits", "Use Scrolling Columns"]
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
                        requiredText: ["That’s your desktop now", "Undo Setup Changes", "under More", "Done"]
                    )
                    let tour = TourModel(
                        controller: fixture.controller, monitor: { monitor }, wait: { _ in }, finish: {}
                    )
                    let titles = TourPart.allCases.map(tour.course.title)
                    try await render(
                        TourPage(tour: tour, open: { _ in }, canTry: { _ in true }, tryOut: { _ in }),
                        fixture: fixture, windowClass: WindowClass(size: TourPage.size, dark: dark),
                        name: "tour-\(dark)", requiredText: ["Explore OmniWM", "Try It Yourself", "Next"] + titles
                    )
                    try await renderPermissions(fixture: fixture, dark: dark)
                }
            } catch {
                await fixture.close()
                throw error
            }
            await fixture.close()
        }

        private func renderPermissions(fixture: Fixture, dark: Bool) async throws {
            for (control, text) in [
                (LaunchPermissionSnapshot.Control.none, "Continue…"), (.everyApp, "Arrange My Windows"),
                (.someApps, "Open System Settings")
            ] {
                let permissions = LaunchPermissionsModel(environment: LaunchPermissionEnvironment(
                    snapshot: { LaunchPermissionSnapshot(control: control, listening: .granted) },
                    askForControl: {}, open: { _ in }
                ))
                let flow = WelcomeFlow(
                    reason: .firstRun, permissions: permissions, plan: WelcomePlan(preset: nil, practices: true)
                ) { [] }
                flow.offersExtras = { false }
                flow.resume()
                try await render(
                    WelcomeAllow(flow: flow, quit: {}), fixture: fixture,
                    windowClass: WindowClass(size: WelcomeAllow.size(for: flow), dark: dark),
                    name: "welcome-allow-\(control)-\(dark)", requiredText: [text]
                )
            }
            let extras = FeatureAccessModel(
                features: FeatureAccess.allCases, environment: .init(current: { _ in .unknown }, ask: { _, _ in })
            )
            try await render(
                WelcomeExtras(model: extras, parts: WelcomePart.allCases, next: {}), fixture: fixture,
                windowClass: WindowClass(size: WelcomeExtras.size, dark: dark), name: "welcome-extras-\(dark)",
                requiredText: ["What would you like to add?", "Set Up Everything…", "Next"]
            )
        }
    }
#endif
