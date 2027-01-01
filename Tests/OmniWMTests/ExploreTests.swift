// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class ExploreTests: XCTestCase {
    private func cards(_ fixture: WelcomeFixture) -> [String: ExploreCard] {
        let cards = ExploreGroup.all(for: fixture.controller).flatMap(\.cards)
        return Dictionary(uniqueKeysWithValues: cards.map { ($0.title, $0) })
    }

    func testEveryCardHasKeysOrAButtonInBothLayouts() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        for layout in LayoutType.allCases {
            fixture.settings.workspaces.defaultLayoutType = layout
            let cards = cards(fixture)
            for card in cards.values {
                XCTAssertTrue(card.keys != nil || card.button != nil, "\(layout) \(card.title)")
                guard case let .settings(.page(route)) = card.button?.target else { continue }
                XCTAssertEqual(SettingsTopic.allCases.flatMap(\.pages).count { $0.contains(route) }, 1, card.title)
            }
            for title in ["Stack or unstack", "Columns on screen"] {
                XCTAssertEqual(cards[title] == nil, layout == .dwindle, "\(layout) \(title)")
            }
        }
    }

    func testTheKeysAreTheOnesInSettings() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let palette = try XCTUnwrap(fixture.settings.hotkeyBindings.first { $0.command == .openCommandPalette })
        let own = KeyBinding(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(cmdKey | controlKey))
        XCTAssertEqual(cards(fixture)["Command palette"]?.keys, palette.binding.humanReadableString)
        fixture.settings.updateBinding(for: palette.id, newBinding: own)
        XCTAssertEqual(cards(fixture)["Command palette"]?.keys, own.humanReadableString)

        fixture.settings.hotkeysEnabled = false
        let shown = cards(fixture).values.filter { $0.keys != nil }.map(\.title)
        XCTAssertEqual(shown, ["Bring a window here"])
    }

    func testTheButtonsOpenWhatTheirCardIsAbout() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let cards = cards(fixture)
        XCTAssertEqual(cards["Command palette"]?.button, .open(.palette(.commands)))
        XCTAssertEqual(cards["Pinned settings"]?.button, .open(.settings(.tab(.pinned))))
        XCTAssertEqual(cards["Columns on screen"]?.button, .settings(SettingsControlKey.visibleColumns.route()))
    }

    func testStackingFollowsTheDisplayAndItsSetting() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let monitor = try XCTUnwrap(fixture.controller.monitorForInteraction())
        for (orientation, arrows, line) in [
            (Monitor.Orientation.horizontal, "Left or Right Arrow", "column"), (.vertical, "Up or Down Arrow", "row")
        ] {
            fixture.settings.monitors.updateOrientationSettings(
                MonitorOrientationSettings(
                    monitorName: monitor.name, monitorDisplayId: monitor.displayId, orientation: orientation
                ), for: monitor
            )
            for stacks in [true, false] {
                fixture.settings.niri.moveWindowStacksIntoColumn = stacks
                let card = try XCTUnwrap(cards(fixture)["Stack or unstack"])
                XCTAssertTrue(card.text.contains(line), card.text)
                XCTAssertEqual(card.keys?.hasSuffix(arrows), stacks ? true : nil, card.keys ?? "no keys")
                XCTAssertEqual(card.button, stacks ? nil : .turnOn(SettingsControlKey.stackMoved.route()))
            }
        }
    }

    func testWhatIsOffIsOfferedWithoutItsKeys() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        for isOn in [false, true] {
            fixture.settings.windowSwitcher.enabled = isOn
            fixture.settings.quakeTerminal.enabled = isOn
            fixture.settings.commandPalette.disabledModes = isOn ? [] : CommandPaletteMode.allCases
            for title in ["Command palette", "Bring a window here", "Window switcher", "Quake terminal"] {
                let card = try XCTUnwrap(cards(fixture)[title])
                XCTAssertEqual(card.keys != nil, isOn, title)
                XCTAssertEqual(card.button?.title == "Turn On…", !isOn, title)
            }
        }
    }

    func testTheSetupHandsOverToThePageAndGoesOnOnceItCloses() throws {
        for wasOpen in [false, true] {
            let fixture = WelcomeFixture()
            defer { fixture.cleanup() }
            if wasOpen { fixture.explore.show(fixture.controller) }
            var dismissals = 0
            fixture.welcome.show(settings: fixture.settings, controller: fixture.controller) { dismissals += 1 }
            let flow = try XCTUnwrap(fixture.welcome.flow)
            flow.arrange(.scrolling)
            while flow.step != .read, flow.step.isOnDesktop { flow.next() }
            XCTAssertEqual(flow.step, .read)

            fixture.welcome.explore()
            XCTAssertFalse(fixture.welcome.isVisible)
            XCTAssertEqual(dismissals, 0)
            XCTAssertEqual(fixture.shown.last?.title, "Explore OmniWM")
            fixture.evaluateDisplayGuide()
            XCTAssertEqual(fixture.settings.monitorSetupStatus, .notPresented)

            try fixture.pressMainButton()
            XCTAssertEqual(dismissals, 1)
            fixture.explore.show(fixture.controller)
            try fixture.pressMainButton()
            XCTAssertEqual(dismissals, 1)
        }
    }

    func testEveryTextFitsItsCardAndTheCardsFitThePage() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        for layout in [LayoutType.niri, .dwindle] {
            for isOn in [true, false] {
                fixture.settings.workspaces.defaultLayoutType = layout
                fixture.settings.windowSwitcher.enabled = isOn
                fixture.settings.quakeTerminal.enabled = isOn
                fixture.settings.niri.moveWindowStacksIntoColumn = isOn
                fixture.settings.commandPalette.disabledModes = isOn ? [] : CommandPaletteMode.allCases
                let groups = ExploreGroup.all(for: fixture.controller)
                let page = ExploreView(groups: { groups }, open: { _ in }, done: {}).page(groups)
                XCTAssertLessThanOrEqual(
                    NSHostingView(rootView: page.frame(width: ExploreView.size.width)).fittingSize.height,
                    ExploreView.size.height
                )
                let width = ExploreView.cardWidth(columns: groups.count)
                for card in groups.flatMap(\.cards) {
                    let host = NSHostingView(rootView: ExploreCardView(card: card, open: { _ in }).frame(width: width))
                    XCTAssertEqual(host.fittingSize.height, ExploreCardView.height, card.title)
                }
            }
        }
    }

    func testThePageShrinksOnlyWhereItDoesNotFit() {
        let natural = ExploreView.size
        let large = CGRect(x: 0, y: 0, width: natural.width * 2, height: natural.height * 2)
        XCTAssertEqual(natural.fitting(in: large), natural)
        for area in [
            CGRect(x: 0, y: 0, width: natural.width / 2, height: natural.height * 2),
            CGRect(x: 0, y: 0, width: natural.width * 2, height: natural.height / 2)
        ] {
            let size = natural.fitting(in: area)
            XCTAssertLessThan(size.width, area.width)
            XCTAssertLessThan(size.height, area.height)
            XCTAssertEqual(size.width / size.height, natural.width / natural.height, accuracy: 0.001)
        }
    }
}
