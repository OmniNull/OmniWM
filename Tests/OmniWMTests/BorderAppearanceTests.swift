// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class BorderAppearanceTests: XCTestCase {
    func testGradientAndGlowRoundTripThroughLuau() throws {
        let cases: [(BorderGradient?, BorderGlow?)] = [
            (
                BorderGradient(enabled: true, start: solidRed, end: solidBlue, direction: .topRightToBottomLeft),
                BorderGlow(enabled: true, radius: 16, opacity: 0.6)
            ),
            (
                BorderGradient(
                    enabled: true,
                    start: SettingsColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.4),
                    end: SettingsColor(red: 0.7, green: 0.8, blue: 0.9, alpha: 1),
                    direction: .topRightToBottomLeft
                ),
                BorderGlow(enabled: true, radius: 8, opacity: 0.6)
            ),
            (BorderGradient.default, nil),
            (nil, BorderGlow(enabled: true, radius: 8, opacity: 0.6, color: solidBlue, darkColor: solidRed))
        ]
        for (gradient, glow) in cases {
            var export = SettingsExport.defaults()
            export.borders.gradient = gradient
            export.borders.glow = glow
            let data = try SettingsLuauDocument.initialSource(export)
            let fields = try SettingsLuauFixture.fields(in: data)
            let decoded = try SettingsLuauFixture.decode(data)
            XCTAssertEqual((fields["borders"]?["gradient"] != nil), gradient != nil)
            XCTAssertEqual((fields["borders"]?["glow"] != nil), glow != nil)
            XCTAssertNil(fields["borders"]?["gradient"]?["dark"])
            XCTAssertNil(decoded.borders.gradient?.dark)
            XCTAssertEqual(decoded.borders.gradient, gradient)
            XCTAssertEqual(decoded.borders.glow, glow)
        }
    }

    func testAbsentGradientAndGlowRemainAbsentInLuau() throws {
        let defaults = SettingsExport.defaults().borders
        XCTAssertNil(defaults.gradient)
        XCTAssertNil(defaults.glow)
        XCTAssertNil(defaults.darkColor)
        XCTAssertTrue(defaults.enabled)
        XCTAssertEqual(defaults.width, 5)
        let data = try SettingsLuauDocument.initialSource(.defaults())
        let fields = try SettingsLuauFixture.fields(in: data)
        XCTAssertNil(fields["borders"]?["gradient"])
        XCTAssertNil(fields["borders"]?["glow"])
        XCTAssertNil(fields["borders"]?["darkColor"])
        let decoded = try SettingsLuauFixture.decode(data)
        XCTAssertNil(decoded.borders.gradient)
        XCTAssertNil(decoded.borders.glow)
        XCTAssertNil(decoded.borders.darkColor)
    }

    func testLightAppearanceUsesBaseColor() {
        XCTAssertEqual(BorderConfig.resolvedColor(solidRed, dark: solidBlue, isDark: false), solidRed)
        XCTAssertEqual(BorderConfig.resolvedColor(solidRed, dark: nil, isDark: false), solidRed)
    }

    func testDarkAppearancePrefersDarkColor() {
        XCTAssertEqual(BorderConfig.resolvedColor(solidRed, dark: solidBlue, isDark: true), solidBlue)
    }

    func testDarkAppearanceFallsBackToBaseColorWhenUnset() {
        XCTAssertEqual(BorderConfig.resolvedColor(solidRed, dark: nil, isDark: true), solidRed)
    }

    func testResolvedGradientResolvesStopsAndDropsDarkOverride() {
        let gradient = BorderGradient(
            enabled: true,
            start: solidRed,
            end: solidBlue,
            direction: .topRightToBottomLeft,
            dark: BorderGradientColors(
                start: SettingsColor(red: 1, green: 1, blue: 0, alpha: 1),
                end: SettingsColor(red: 0, green: 1, blue: 1, alpha: 1)
            )
        )

        let darkResolved = BorderConfig.resolvedGradient(gradient, isDark: true)
        XCTAssertEqual(darkResolved.start, gradient.dark?.start)
        XCTAssertEqual(darkResolved.end, gradient.dark?.end)
        XCTAssertNil(darkResolved.dark)

        let lightResolved = BorderConfig.resolvedGradient(gradient, isDark: false)
        XCTAssertEqual(lightResolved.start, solidRed)
        XCTAssertEqual(lightResolved.end, solidBlue)
        XCTAssertNil(lightResolved.dark)
    }

    func testResolvedGradientFallsBackPerStop() {
        let yellow = SettingsColor(red: 1, green: 1, blue: 0, alpha: 1)
        for (dark, expectedStart, expectedEnd) in [
            (BorderGradientColors(start: solidBlue, end: solidBlue), solidBlue, solidBlue),
            (BorderGradientColors(start: yellow, end: nil), yellow, solidBlue)
        ] {
            let gradient = BorderGradient(
                enabled: true, start: solidRed, end: solidBlue, direction: .topLeftToBottomRight, dark: dark
            )
            let resolved = BorderConfig.resolvedGradient(gradient, isDark: true)
            XCTAssertEqual(resolved.start, expectedStart)
            XCTAssertEqual(resolved.end, expectedEnd)
            XCTAssertNil(resolved.dark)
        }
    }

    func testDarkBorderColorRoundTripsThroughLuau() throws {
        var export = SettingsExport.defaults()
        export.borders.darkColor = solidBlue

        let data = try SettingsLuauDocument.initialSource(export)
        let fields = try SettingsLuauFixture.fields(in: data)
        let decoded = try SettingsLuauFixture.decode(data)

        XCTAssertTrue((fields["borders"]?["darkColor"] != nil))
        XCTAssertEqual(decoded.borders.darkColor, solidBlue)
    }

    func testGradientDarkColorsRoundTripThroughLuau() throws {
        for end in [solidRed, nil] {
            var export = SettingsExport.defaults()
            var gradient = BorderGradient.default
            gradient.enabled = true
            gradient.dark = BorderGradientColors(start: solidBlue, end: end)
            export.borders.gradient = gradient
            let data = try SettingsLuauDocument.initialSource(export)
            let fields = try SettingsLuauFixture.fields(in: data)
            let decoded = try SettingsLuauFixture.decode(data)
            XCTAssertTrue((fields["borders"]?["gradient"]?["dark"] != nil))
            XCTAssertEqual(decoded.borders.gradient?.dark, gradient.dark)
            if end == nil {
                XCTAssertNil(fields["borders"]?["gradient"]?["dark"]?["end"])
                XCTAssertEqual(decoded.borders.gradient?.dark?.start, solidBlue)
                XCTAssertNil(decoded.borders.gradient?.dark?.end)
                let resolved = BorderConfig.resolvedGradient(try XCTUnwrap(decoded.borders.gradient), isDark: true)
                XCTAssertEqual(resolved.start, solidBlue)
                XCTAssertEqual(resolved.end, BorderGradient.default.end)
                XCTAssertNil(resolved.dark)
            }
        }
    }

    func testEditingDarkGradientStartKeepsEndInheritedThroughLuau() throws {
        let settings = BorderSettings()
        settings.gradient = .default
        settings.setDarkGradientColor(solidBlue, at: \.start)
        settings.gradient?.end = solidRed

        var export = SettingsExport.defaults()
        export.borders = settings.export()
        let data = try SettingsLuauDocument.initialSource(export)
        let fields = try SettingsLuauFixture.fields(in: data)
        XCTAssertTrue((fields["borders"]?["gradient"]?["dark"] != nil))
        XCTAssertNil(fields["borders"]?["gradient"]?["dark"]?["end"])
        let decoded = try SettingsLuauFixture.decode(data)
        let gradient = try XCTUnwrap(decoded.borders.gradient)
        let resolved = BorderConfig.resolvedGradient(gradient, isDark: true)

        XCTAssertEqual(gradient.dark?.start, solidBlue)
        XCTAssertNil(gradient.dark?.end)
        XCTAssertEqual(resolved.start, solidBlue)
        XCTAssertEqual(resolved.end, solidRed)
        XCTAssertNil(resolved.dark)
    }

    func testEditingDarkGradientEndKeepsStartInheritedThroughLuau() throws {
        let settings = BorderSettings()
        settings.gradient = .default
        settings.setDarkGradientColor(solidRed, at: \.end)
        settings.gradient?.start = solidBlue

        var export = SettingsExport.defaults()
        export.borders = settings.export()
        let decoded = try SettingsLuauFixture.decode(SettingsLuauDocument.initialSource(export))
        let gradient = try XCTUnwrap(decoded.borders.gradient)
        let resolved = BorderConfig.resolvedGradient(gradient, isDark: true)

        XCTAssertNil(gradient.dark?.start)
        XCTAssertEqual(gradient.dark?.end, solidRed)
        XCTAssertEqual(resolved.start, solidBlue)
        XCTAssertEqual(resolved.end, solidRed)
    }

    func testResettingDarkGradientEndpointsRestoresInheritanceThroughLuau() throws {
        let settings = BorderSettings()
        settings.gradient = .default
        settings.setDarkGradientColor(solidBlue, at: \.start)
        settings.setDarkGradientColor(solidRed, at: \.end)
        settings.setDarkGradientColor(nil, at: \.start)

        XCTAssertNil(settings.gradient?.dark?.start)
        XCTAssertEqual(settings.gradient?.dark?.end, solidRed)

        settings.setDarkGradientColor(nil, at: \.end)
        var export = SettingsExport.defaults()
        export.borders = settings.export()
        let data = try SettingsLuauDocument.initialSource(export)
        let decoded = try SettingsLuauFixture.decode(data)
        let gradient = try XCTUnwrap(decoded.borders.gradient)
        let resolved = BorderConfig.resolvedGradient(gradient, isDark: true)

        XCTAssertNil(try SettingsLuauFixture.fields(in: data)["borders"]?["gradient"]?["dark"])
        XCTAssertNil(gradient.dark)
        XCTAssertEqual(resolved.start, gradient.start)
        XCTAssertEqual(resolved.end, gradient.end)
    }

    func testResettingBorderAndGlowColorsRestoresInheritanceThroughLuau() throws {
        let settings = BorderSettings()
        settings.color = solidRed
        settings.darkColor = solidBlue
        settings.glow = BorderGlow(enabled: true, radius: 8, opacity: 0.6, color: solidBlue, darkColor: solidRed)
        settings.glow?.darkColor = nil
        XCTAssertEqual(BorderConfig.resolvedGlow(try XCTUnwrap(settings.glow), isDark: true).color, solidBlue)

        settings.darkColor = nil
        settings.glow?.color = nil
        var export = SettingsExport.defaults()
        export.borders = settings.export()
        let decoded = try SettingsLuauFixture.decode(SettingsLuauDocument.initialSource(export))
        let glow = try XCTUnwrap(decoded.borders.glow)

        XCTAssertNil(decoded.borders.darkColor)
        XCTAssertEqual(
            BorderConfig.resolvedColor(decoded.borders.color, dark: decoded.borders.darkColor, isDark: true),
            solidRed
        )
        XCTAssertNil(glow.color)
        XCTAssertNil(glow.darkColor)
        XCTAssertNil(BorderConfig.resolvedGlow(glow, isDark: false).color)
        XCTAssertNil(BorderConfig.resolvedGlow(glow, isDark: true).color)
    }

    func testInvalidGlowFallsBackToPreviousValue() {
        let valid = BorderGlow(enabled: true, radius: 8, opacity: 0.6)
        for (radius, opacity) in [(64.0, 0.6), (8.0, 2.0), (64.0, 2.0)] {
            let settings = BorderSettings()
            settings.glow = valid
            var export = SettingsExport.defaults().borders
            export.glow = BorderGlow(enabled: true, radius: radius, opacity: opacity)
            settings.apply(export)
            XCTAssertEqual(settings.glow, valid)
        }
    }

    func testInvalidGlowColorFallsBackToPreviousValue() {
        let settings = BorderSettings()
        let valid = BorderGlow(enabled: true, radius: 8, opacity: 0.6, color: solidBlue)
        settings.glow = valid

        var export = SettingsExport.defaults().borders
        export.glow = BorderGlow(
            enabled: true,
            radius: 8,
            opacity: 0.6,
            color: SettingsColor(red: .nan, green: 0, blue: 0, alpha: 1)
        )
        settings.apply(export)

        XCTAssertEqual(settings.glow, valid)
    }

    func testInvalidGradientFallsBackToPreviousValue() {
        let settings = BorderSettings()
        let valid = BorderGradient(
            enabled: true,
            start: solidRed,
            end: solidBlue,
            direction: .topLeftToBottomRight
        )
        settings.gradient = valid

        var export = SettingsExport.defaults().borders
        export.gradient = BorderGradient(
            enabled: true,
            start: SettingsColor(red: .infinity, green: 0, blue: 0, alpha: 1),
            end: solidBlue,
            direction: .topLeftToBottomRight
        )
        settings.apply(export)

        XCTAssertEqual(settings.gradient, valid)
    }

    func testInvalidDarkGradientColorFallsBack() {
        let settings = BorderSettings()
        let valid = BorderGradient.default
        settings.gradient = valid

        var invalid = valid
        invalid.enabled = true
        invalid.dark = BorderGradientColors(
            start: SettingsColor(red: .infinity, green: 0, blue: 0, alpha: 1),
            end: valid.end
        )
        var export = SettingsExport.defaults().borders
        export.gradient = invalid
        settings.apply(export)

        XCTAssertEqual(settings.gradient, valid)
    }

    func testValidGradientClampsComponentsToUnitRange() {
        let settings = BorderSettings()
        var export = SettingsExport.defaults().borders
        export.gradient = BorderGradient(
            enabled: true,
            start: SettingsColor(red: -0.1, green: 1.5, blue: 0.5, alpha: 2.0),
            end: SettingsColor(red: 0.3, green: 0.4, blue: 0.5, alpha: 0.6),
            direction: .topRightToBottomLeft
        )
        settings.apply(export)

        XCTAssertEqual(settings.gradient?.start.red, 0)
        XCTAssertEqual(settings.gradient?.start.green, 1)
        XCTAssertEqual(settings.gradient?.start.alpha, 1)
    }

    func testValidGradientClampsDarkComponentsToUnitRange() {
        let settings = BorderSettings()
        var export = SettingsExport.defaults().borders
        export.gradient = BorderGradient(
            enabled: true,
            start: solidRed,
            end: solidBlue,
            direction: .topLeftToBottomRight,
            dark: BorderGradientColors(
                start: SettingsColor(red: -0.1, green: 1.5, blue: 0.5, alpha: 2.0),
                end: SettingsColor(red: 0.3, green: 0.4, blue: 0.5, alpha: 0.6)
            )
        )
        settings.apply(export)

        XCTAssertNotNil(settings.gradient?.dark)
        XCTAssertEqual(settings.gradient?.dark?.start?.red, 0)
        XCTAssertEqual(settings.gradient?.dark?.start?.green, 1)
        XCTAssertEqual(settings.gradient?.dark?.start?.alpha, 1)
    }

    func testNilGradientPassesThroughValidation() {
        let settings = BorderSettings()
        var export = SettingsExport.defaults().borders
        export.gradient = BorderGradient.default
        settings.apply(export)

        export.gradient = nil
        settings.apply(export)

        XCTAssertNil(settings.gradient)
    }

    func testDarkColorClampsComponents() {
        let settings = BorderSettings()
        var export = SettingsExport.defaults().borders
        export.darkColor = SettingsColor(red: -0.5, green: 1.5, blue: 0.5, alpha: 2.0)
        settings.apply(export)

        XCTAssertEqual(settings.darkColor?.red, 0)
        XCTAssertEqual(settings.darkColor?.green, 1)
        XCTAssertEqual(settings.darkColor?.alpha, 1)
    }

    func testFloatingBorderColorIsAbsentByDefault() throws {
        XCTAssertNil(SettingsExport.defaults().borders.floatingColor)
        let data = try SettingsLuauDocument.initialSource(.defaults())
        XCTAssertNil(try SettingsLuauFixture.fields(in: data)["borders"]?["floatingColor"])
        XCTAssertNil(try SettingsLuauFixture.decode(data).borders.floatingColor)
    }

    func testFloatingBorderColorRoundTripsThroughLuau() throws {
        var export = SettingsExport.defaults()
        export.borders.floatingColor = solidRed

        let data = try SettingsLuauDocument.initialSource(export)

        XCTAssertNotNil(try SettingsLuauFixture.fields(in: data)["borders"]?["floatingColor"])
        XCTAssertEqual(try SettingsLuauFixture.decode(data).borders.floatingColor, solidRed)
    }

    func testFloatingDarkBorderColorRoundTripsThroughLuau() throws {
        var export = SettingsExport.defaults()
        export.borders.floatingDarkColor = solidBlue

        let data = try SettingsLuauDocument.initialSource(export)

        XCTAssertNotNil(try SettingsLuauFixture.fields(in: data)["borders"]?["floatingDarkColor"])
        XCTAssertEqual(try SettingsLuauFixture.decode(data).borders.floatingDarkColor, solidBlue)
    }

    func testAboveWindowsDefaultsOffAndRoundTripsThroughLuau() throws {
        XCTAssertEqual(SettingsExport.defaults().borders.aboveWindows, false)
        var export = SettingsExport.defaults()
        export.borders.aboveWindows = true

        let data = try SettingsLuauDocument.initialSource(export)

        XCTAssertNotNil(try SettingsLuauFixture.fields(in: data)["borders"]?["aboveWindows"])
        XCTAssertEqual(try SettingsLuauFixture.decode(data).borders.aboveWindows, true)
    }

    @MainActor
    func testBorderSettingsReadAMissingAboveWindowsKeyAsOff() {
        let settings = BorderSettings()
        var values = SettingsExport.Borders.defaults()
        values.aboveWindows = true
        settings.apply(values)
        XCTAssertTrue(settings.aboveWindows)
        values.aboveWindows = nil
        settings.apply(values)
        XCTAssertFalse(settings.aboveWindows)
    }

    func testFloatingColorClampsComponentsAndKeepsPreviousWhenInvalid() {
        let settings = BorderSettings()
        var export = SettingsExport.defaults().borders
        export.floatingColor = SettingsColor(red: -0.5, green: 1.5, blue: 0.5, alpha: 2.0)
        settings.apply(export)
        XCTAssertEqual(settings.floatingColor, SettingsColor(red: 0, green: 1, blue: 0.5, alpha: 1))

        export.floatingColor = SettingsColor(red: .nan, green: 0, blue: 0, alpha: 1)
        settings.apply(export)
        XCTAssertEqual(settings.floatingColor, SettingsColor(red: 0, green: 1, blue: 0.5, alpha: 1))

        export.floatingColor = nil
        settings.apply(export)
        XCTAssertNil(settings.floatingColor)
    }

    func testFloatingColorReplacesColorGradientAndGlowOnlyForFloatingWindows() {
        let config = BorderConfig(
            enabled: true,
            color: solidBlue,
            gradient: .default,
            glow: BorderGlow(enabled: true, radius: 8, opacity: 0.6, color: solidBlue),
            floatingColor: solidRed
        )

        var tiled = config
        tiled.floatingColor = nil
        XCTAssertEqual(config.applying(.tiling), tiled)

        let floating = config.applying(.floating)
        XCTAssertEqual(floating.color, solidRed)
        XCTAssertNil(floating.gradient)
        XCTAssertEqual(floating.glow?.color, solidRed)
    }

    func testFloatingWindowsKeepTheBorderWithoutAFloatingColor() {
        let config = BorderConfig(enabled: true, color: solidBlue)
        XCTAssertEqual(config.applying(.floating), config)
    }

    func testKeyboardModeColorWinsOverFloatingColor() throws {
        let config = BorderConfig(enabled: true, color: solidBlue, floatingColor: solidRed)
        let paused = config.indicating(.paused)
        let modeColor = try XCTUnwrap(BorderConfig.keyboardModeColor(.paused))

        XCTAssertEqual(paused.applying(.floating).color, modeColor)
    }

    func testInvalidColorFallsBackToPreviousValue() {
        let settings = BorderSettings()
        settings.color = solidRed

        var export = SettingsExport.defaults().borders
        export.color = SettingsColor(red: .nan, green: 0, blue: 0, alpha: 1)
        settings.apply(export)

        XCTAssertEqual(settings.color, solidRed)
    }

    func testInvalidDarkColorFallsBackToPreviousValue() {
        let settings = BorderSettings()
        settings.darkColor = solidBlue

        var export = SettingsExport.defaults().borders
        export.darkColor = SettingsColor(red: .nan, green: 0, blue: 0, alpha: 1)
        settings.apply(export)

        XCTAssertEqual(settings.darkColor, solidBlue)
    }

    func testNilDarkColorClearsPreviousValue() {
        let settings = BorderSettings()
        settings.darkColor = solidBlue

        settings.apply(SettingsExport.defaults().borders)

        XCTAssertNil(settings.darkColor)
    }

    func testResolvedGlowColorsFollowAppearance() {
        let lightOnly = BorderGlow(enabled: true, radius: 8, opacity: 0.6, color: solidBlue)
        XCTAssertEqual(BorderConfig.resolvedGlow(lightOnly, isDark: true).color, solidBlue)
        XCTAssertEqual(BorderConfig.resolvedGlow(lightOnly, isDark: false).color, solidBlue)
        XCTAssertNil(BorderConfig.resolvedGlow(lightOnly, isDark: true).darkColor)

        let both = BorderGlow(enabled: true, radius: 8, opacity: 0.6, color: solidBlue, darkColor: solidRed)
        XCTAssertEqual(BorderConfig.resolvedGlow(both, isDark: true).color, solidRed)
        XCTAssertEqual(BorderConfig.resolvedGlow(both, isDark: false).color, solidBlue)

        let inherited = BorderGlow(enabled: true, radius: 8, opacity: 0.6)
        XCTAssertNil(BorderConfig.resolvedGlow(inherited, isDark: true).color)
        XCTAssertNil(BorderConfig.resolvedGlow(inherited, isDark: false).color)
    }

    func testRenderPadding() {
        let cases: [(label: String, glow: BorderGlow?, scale: CGFloat, expected: CGFloat)] = [
            ("disabled", BorderGlow(enabled: false, radius: 16, opacity: 0.5), 2, 0),
            ("nil", nil, 2, 0),
            ("one and a half multiplier", BorderGlow(enabled: true, radius: 8, opacity: 0.6), 1, 12),
            ("retina scale", BorderGlow(enabled: true, radius: 8, opacity: 0.6), 2, 12),
            ("fractional at 1x", BorderGlow(enabled: true, radius: 5, opacity: 0.6), 1, 8),
            ("fractional at 2x", BorderGlow(enabled: true, radius: 5, opacity: 0.6), 2, 7.5),
            ("max radius", BorderGlow(enabled: true, radius: 32, opacity: 1), 1, 48),
            ("negative radius", BorderGlow(enabled: true, radius: -5, opacity: 0.6), 1, 0),
            ("radius over max", BorderGlow(enabled: true, radius: 100, opacity: 0.6), 1, 48)
        ]
        for testCase in cases {
            XCTAssertEqual(
                BorderConfig.renderPadding(glow: testCase.glow, scale: testCase.scale),
                testCase.expected,
                testCase.label
            )
        }
    }

    func testResolvedGeometryExpandsSurfaceForGlow() {
        let config = BorderConfig(
            enabled: true,
            width: 4,
            color: solidRed,
            glow: BorderGlow(enabled: true, radius: 8, opacity: 0.6)
        )
        let target = CGRect(x: 10, y: 20, width: 100, height: 80)
        let geometry = config.resolvedGeometry(for: target, scale: 1)

        XCTAssertEqual(geometry.surfacePadding, 12)
        XCTAssertEqual(geometry.surfaceFrame, target.insetBy(dx: -16, dy: -16))
        XCTAssertEqual(geometry.targetFrame, target)
        let localized = geometry.localized()
        XCTAssertEqual(localized.surfaceFrame, CGRect(x: 0, y: 0, width: 132, height: 112))
        XCTAssertEqual(localized.targetFrame, CGRect(x: 16, y: 16, width: 100, height: 80))
    }

    func testResolvedGeometryWithoutGlowKeepsLegacyLayout() {
        let config = BorderConfig(enabled: true, width: 4, color: solidRed)
        let target = CGRect(x: 10, y: 20, width: 100, height: 80)
        let geometry = config.resolvedGeometry(for: target, scale: 1).localized()

        XCTAssertEqual(geometry.surfacePadding, 0)
        XCTAssertEqual(geometry.targetFrame, CGRect(x: 4, y: 4, width: 100, height: 80))
        XCTAssertEqual(geometry.surfaceFrame, CGRect(x: 0, y: 0, width: 108, height: 88))
    }

    private let solidRed = SettingsColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let solidBlue = SettingsColor(red: 0, green: 0, blue: 1, alpha: 1)
}
