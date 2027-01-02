// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class SettingsPagesTests: XCTestCase {
    private static let besideThePicture: [SettingsControlKey] = [.feel, .speed]
    private static let besideTheShortcuts: [SettingsControlKey] = [
        .shortcuts, .hyperTrigger, .hyperModifiers, .capsLockTap, .pauseTimeout, .pausePaste, .explainSecure
    ]

    static var pages: [(SettingsRoute, [SettingsGroup])] {
        [
            (SettingsRoute(section: .layouts, tab: "niri"), [WindowsSettingsPage.space] + WindowsSettingsPage.columns),
            (SettingsRoute(section: .layouts, tab: "dwindle"), WindowsSettingsPage.splits),
            (SettingsTopic.border.pages[0].route, BorderSettingsPage.groups),
            (SettingsTopic.movement.pages[0].route, MovementSettingsPage.groups),
            (SettingsRoute(section: .mouseTrackpad, tab: "mouse"), MouseSettingsPage.groups),
            (SettingsRoute(section: .mouseTrackpad, tab: "trackpad"), TrackpadSettingsPage.groups),
            (SettingsRoute(section: .general), GeneralSettingsPage.groups),
            (SettingsRoute(section: .network), PermissionsSettingsPage.groups),
            (SettingsRoute(section: .diagnostics), TroubleshootingSettingsPage.groups),
            (SettingsRoute(section: .workspaces), WorkspacesSettingsPage.groups),
            (SettingsRoute(section: .monitors), DisplaysSettingsPage.groups),
            (SettingsRoute(section: .launcher), LauncherSettingsPage.groups),
            (SettingsRoute(section: .menuBar), MenuBarSettingsPage.groups),
            (SettingsRoute(section: .styles), BarSettingsPage.groups),
            (SettingsRoute(section: .styles, tab: "island"), BarIslandPage.groups.filter { $0 != BarIslandPage.on }),
            (SettingsRoute(section: .styles, tab: "drawers"), BarDrawersPage.groups),
            (SettingsRoute(section: .appTheming), AppThemingSettingsPage.groups)
        ] + zip(
            [SettingsSection.overview, .windowSwitcher, .commandPalette, .quakeTerminal], SettingsTool.allCases
        ).map { (SettingsRoute(section: $0), $1.groups) }
    }

    func testEveryControlIsOnItsPageOnce() {
        var seen = Self.besideThePicture + Self.besideTheShortcuts
        for (page, groups) in Self.pages {
            for key in groups.flatMap(\.controls) {
                seen.append(key)
                XCTAssertEqual(key.route().section, page.section, "\(key)")
                if let tab = key.route().tab { XCTAssertEqual(tab, page.tab, "\(key)") }
            }
            XCTAssertEqual(Set(groups.map(\.id)).count, groups.count)
        }
        XCTAssertEqual(seen.count, Set(seen).count)
        XCTAssertEqual(Set(seen), Set(SettingsControlKey.allCases))
    }

    func testEverySearchResultLeadsToACardOnItsPage() {
        for entry in SettingsSearchIndex.entries {
            guard let anchor = entry.route.anchor, anchor != "Window Corners" else { continue }
            let groups = Self.pages.filter {
                $0.0.section == entry.route.section && (entry.route.tab == nil || $0.0.tab == entry.route.tab)
            }.flatMap(\.1)
            if groups.isEmpty || Self.besideThePicture
                .contains(where: { $0.info.anchors.contains(anchor) }) { continue }
            XCTAssertTrue(groups.contains { $0.anchors.contains(anchor) }, "\(entry.title): \(anchor)")
        }
    }

    func testEveryControlHasItsOwnDescriptionAndValue() {
        let fixture = SettingsControlFixture(prefix: "SettingsPages")
        defer { fixture.close() }
        for key in SettingsControlKey.allCases where key != .splitSpace {
            XCTAssertNotEqual(key.title, key.rawValue)
            guard case .nothing = fixture.context().control(key).value(of: key) else { continue }
            XCTFail("\(key) has no value")
        }
        let titles = SettingsControlKey.allCases.filter { $0 != .splitOneWindow && $0 != .splitResizeStep }
            .map(\.searchTitle)
        XCTAssertEqual(titles.count, Set(titles).count)
    }

    func testDarkColorsFollowTheLightOnesUntilTheyGetTheirOwn() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsPages")
        defer { fixture.close() }
        let borders = fixture.settings.borders
        let red = SettingsColor(red: 1, green: 0, blue: 0, alpha: 1)
        let green = SettingsColor(red: 0, green: 1, blue: 0, alpha: 1)
        let blue = SettingsColor(red: 0, green: 0, blue: 1, alpha: 1)
        borders.glow = .default
        borders.gradient = .default
        func value(_ key: SettingsControlKey, dark: Bool) throws -> [SettingsColorValue] {
            switch fixture.context().coloring(dark: dark).control(key).value(of: key) {
            case let .color(value): [value]
            case let .gradient(start, end): [start, end]
            default: try XCTUnwrap(nil as [SettingsColorValue]?, "\(key) is not a color")
            }
        }
        for key in [SettingsControlKey.borderColor, .floatingColor, .inactiveBorderColor, .glowColor, .borderGradient] {
            for index in try value(key, dark: false).indices {
                try value(key, dark: false)[index].field.write(red)
                XCTAssertEqual(try value(key, dark: true)[index].shown, red, "\(key)")
                XCTAssertNil(try value(key, dark: true)[index].field.value)
                try value(key, dark: true)[index].field.write(green)
                try value(key, dark: false)[index].field.write(blue)
                XCTAssertEqual(try value(key, dark: true)[index].shown, green, "\(key)")
                XCTAssertEqual(try value(key, dark: false)[index].shown, blue, "\(key)")
            }
        }
        XCTAssertFalse(borders.darkColors.isEmpty)
        borders.darkColors = SettingsDarkColors()
        for key in [SettingsControlKey.borderColor, .floatingColor, .inactiveBorderColor, .glowColor, .borderGradient] {
            for color in try value(key, dark: true) { XCTAssertEqual(color.shown, blue, "\(key)") }
        }
    }

    func testColorWellsWithTheSameTitleUndoSeparately() {
        let fixture = SettingsControlFixture(prefix: "SettingsPages")
        defer { fixture.close() }
        let borders = fixture.settings.borders
        let light = borders.color
        let dark = borders.darkColor
        let next = SettingsColor(red: 1, green: 0, blue: 0, alpha: 1)
        for isDark in [false, true] {
            let context = fixture.context().coloring(dark: isDark).control(.borderColor)
            guard case let .color(value) = context.value(of: .borderColor) else { return XCTFail("Missing color") }
            SettingsColorWell(title: "Color", value: value, context: context).choose(next)
        }
        fixture.undo.undo()
        XCTAssertEqual(borders.darkColor, dark)
        XCTAssertEqual(borders.color, next)
        fixture.undo.undo()
        XCTAssertEqual(borders.color, light)
    }

    func testSpeedPreservesEachStepAndHasAReset() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsPages")
        defer { fixture.close() }
        let context = fixture.context().control(.speed)
        guard case let .number(_, range, _) = context.value(of: .speed) else { return XCTFail("Missing speed") }
        for speed in stride(from: range.range.lowerBound, through: range.range.upperBound, by: range.step) {
            let text = speed.formatted(SettingsNumberField.format)
            XCTAssertEqual(try SettingsNumberField.format.parseStrategy.parse(text), speed)
        }
        XCTAssertEqual(SettingsControlKey.speed.resetValue, SettingsStore.defaultExport.animationSpeed)
        XCTAssertEqual(
            SettingsControlKey.dimStrength.resetValue,
            (InactiveWindowDimming.default.strength * 100).rounded()
        )
        XCTAssertEqual(SettingsControlKey.borderFadeTime.resetValue, FocusBorderFadeDuration.defaultValue * 1000)
    }

    func testPickingAColorIsOneStepBackHoweverLongItTakes() {
        let fixture = SettingsControlFixture(prefix: "SettingsPages")
        defer { fixture.close() }
        let borders = fixture.settings.borders
        let original = borders.color
        func pick(_ red: Double, merging key: String) {
            let context = fixture.context()
            guard case let .color(value) = context.value(of: .borderColor) else { return XCTFail("No color") }
            context.change(value.field, merging: key) {
                value.field.write(SettingsColor(red: red, green: 0, blue: 0, alpha: 1))
            }
        }
        for red in [0.2, 0.4, 0.6] { pick(red, merging: "Color") }
        fixture.undo.undo()
        XCTAssertEqual(borders.color, original)
        XCTAssertNil(fixture.undo.current)
        pick(0.2, merging: "Color")
        fixture.setSpace(fixture.settings.gaps.size + 1)
        pick(0.4, merging: "Color")
        fixture.undo.undo()
        XCTAssertEqual(borders.color.red, 0.2)
        fixture.undo.undo()
        fixture.undo.undo()
        XCTAssertEqual(borders.color, original)
    }
}
