// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class DesktopThemeSystemColorTests: XCTestCase {
    private let failureBound: TimeInterval = 2

    func testSystemControlsDecodeDisabledUnlessExplicitlyEnabled() throws {
        let partial = try JSONDecoder().decode(
            DesktopThemeSystemColorSettings.self, from: Data(#"{"highlight":true}"#.utf8)
        )
        XCTAssertTrue(partial.highlight)
        XCTAssertFalse(partial.accent)
        XCTAssertFalse(partial.icons)
        XCTAssertNil(partial.managedIconStyle)
        let tinted = try JSONDecoder().decode(
            DesktopThemeSystemColorSettings.self, from: Data(#"{"icons":true}"#.utf8)
        )
        XCTAssertEqual(tinted.managedIconStyle, .tinted)
        let legacy = try JSONDecoder().decode(SettingsExport.AppTheming.self, from: Data("{}".utf8))
        XCTAssertEqual(legacy.systemColors, DesktopThemeSystemColorSettings())
    }

    func testIconStyleRoundTripsAndKeepsPreferenceWhenDisabled() throws {
        var settings = SettingsExport.defaults()
        settings.appTheming.systemColors.managedIconStyle = .untinted
        var restored = try SettingsLuauFixture.decode(SettingsLuauDocument.initialSource(settings))
        XCTAssertEqual(restored.appTheming.systemColors.managedIconStyle, .untinted)
        restored.appTheming.systemColors.managedIconStyle = nil
        restored = try SettingsLuauFixture.decode(SettingsLuauDocument.initialSource(restored))
        XCTAssertNil(restored.appTheming.systemColors.managedIconStyle)
        restored.appTheming.systemColors.icons = true
        XCTAssertEqual(restored.appTheming.systemColors.managedIconStyle, .untinted)
    }

    func testMatchesSystemAccentAcrossLightAndDarkVariants() {
        XCTAssertEqual(DesktopThemeMacAppearance.nearestAccent(.black), -1)
        for hex in ["#004400", "#b6ffb6"] {
            XCTAssertEqual(AppThemeColor(hex: hex).map(DesktopThemeMacAppearance.nearestAccent), 3)
        }
        XCTAssertEqual(AppThemeColor(hex: "#ff0080").map(DesktopThemeMacAppearance.nearestAccent), 6)
    }

    func testSolarizedLightUsesYellowAccentAndFocus() throws {
        let theme = ShellConfig().previewPalette(named: "solarized").theme
        let palette = AppThemePalette(theme: theme)
        let light = palette.scheme(dark: false).roles
        XCTAssertEqual(light[.accent], light[.yellow])
        XCTAssertEqual(light[.focus], light[.accent])
        XCTAssertEqual(DesktopThemeMacAppearance.nearestAccent(try XCTUnwrap(light[.accent])), 2)
        let dark = palette.scheme(dark: true).roles
        XCTAssertEqual(DesktopThemeMacAppearance.nearestAccent(try XCTUnwrap(dark[.accent])), 4)
    }

    func testQuickSwitchPreservesLatestColorAndIsolatesFailure() async {
        let entered = expectation(description: "First highlight started")
        let finished = expectation(description: "Newest icon applied")
        var pending: CheckedContinuation<Void, Never>?
        var highlights: [AppThemeColor] = []
        let system = DesktopThemeSystemColors { request, _ in
            if case let .highlight(color) = request {
                highlights.append(color)
                if highlights.count == 1 {
                    await withCheckedContinuation {
                        pending = $0
                        entered.fulfill()
                    }
                }
                return .failed("Denied")
            }
            XCTAssertEqual(request, .icons(.white))
            finished.fulfill()
            return .applied
        }
        var options = DesktopThemeSystemColorSettings()
        options.highlight = true
        system.update(settings: options, accent: .black, highlight: .black)
        await fulfillment(of: [entered], timeout: failureBound)
        options.icons = true
        system.update(settings: options, accent: .white, highlight: .white)
        pending?.resume()
        await fulfillment(of: [finished], timeout: failureBound)
        XCTAssertEqual(highlights, [.black, .white])
        XCTAssertEqual(system.results[.icons], .applied)
        XCTAssertEqual(system.results[.highlight], .failed("Denied"))
        system.stop()
        XCTAssertTrue(system.results.isEmpty)
    }

    func testDisablingHighlightExpiresPendingAutomation() async {
        for keepsAccent in [false, true] {
            let entered = expectation(description: "Started applying the highlight")
            let expired = expectation(description: "Expired the highlight request")
            var pending: CheckedContinuation<Void, Never>?
            let system = DesktopThemeSystemColors { request, expiry in
                if request != .highlight(.white) { return .applied }
                XCTAssertTrue(expiry.registerIfPending { expired.fulfill() })
                await withCheckedContinuation {
                    pending = $0
                    entered.fulfill()
                }
                return .applied
            }
            var options = DesktopThemeSystemColorSettings()
            options.highlight = true
            options.accent = keepsAccent
            system.update(settings: options, accent: .black, highlight: .white)
            await fulfillment(of: [entered], timeout: failureBound)
            if keepsAccent {
                options.highlight = false
                system.update(settings: options, accent: .black, highlight: .white)
            } else {
                system.stop()
            }
            await fulfillment(of: [expired], timeout: failureBound)
            pending?.resume()
            await system.flush()
            XCTAssertNil(system.results[.highlight])
        }
    }

    func testUntintedIconsApplyWithoutPaletteAndDeduplicateAcrossThemeChanges() async {
        let untinted = expectation(description: "Apply adaptive untinted icons")
        let tinted = expectation(description: "Apply tinted icons once a theme is selected")
        let restored = expectation(description: "Return to untinted with the same theme")
        var requests: [DesktopThemeSystemColors.Request] = []
        let system = DesktopThemeSystemColors { request, _ in
            requests.append(request)
            switch requests.count {
            case 1: untinted.fulfill()
            case 2: tinted.fulfill()
            case 3: restored.fulfill()
            default: XCTFail("Unexpected request \(request)")
            }
            return .applied
        }
        var options = DesktopThemeSystemColorSettings()
        options.managedIconStyle = .untinted
        system.update(settings: options, accent: nil, highlight: nil)
        await fulfillment(of: [untinted], timeout: failureBound)
        system.update(settings: options, accent: .black, highlight: .black)
        system.update(settings: options, accent: .white, highlight: .white)
        XCTAssertEqual(system.results[.icons], .applied)
        options.managedIconStyle = .tinted
        system.update(settings: options, accent: nil, highlight: nil)
        XCTAssertNil(system.results[.icons])
        system.update(settings: options, accent: .white, highlight: .white)
        await fulfillment(of: [tinted], timeout: failureBound)
        options.managedIconStyle = .untinted
        system.update(settings: options, accent: .white, highlight: .white)
        await fulfillment(of: [restored], timeout: failureBound)
        options.managedIconStyle = nil
        system.update(settings: options, accent: .white, highlight: .white)
        XCTAssertNil(system.results[.icons])
        XCTAssertEqual(requests, [.icons(nil), .icons(.white), .icons(nil)])
    }
}
