// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class SystemActionNameTests: XCTestCase {
    private let close = SystemActionName(english: "Close", localized: "Lukk")

    private func advertised(_ name: String) -> String {
        "Name:\(name)\nTarget:0x0\nSelector:(null)"
    }

    func testEveryLocaleFindsTheNameItsAppShows() throws {
        let locales = Set(Locale.availableIdentifiers.map { Locale(identifier: $0).identifier(.bcp47) })
        let apps = [
            SystemActionName.notificationCenterPath: ["Close", "Clear All", "Show Details"],
            WiFiSettingsJoiner.settingsKitPath: ["Connect"]
        ]
        for (path, keys) in apps {
            let bundle = try XCTUnwrap(Bundle(path: path))
            let table = try XCTUnwrap(bundle.url(forResource: "Localizable", withExtension: "loctable"))
            let names = try XCTUnwrap(NSDictionary(contentsOf: table) as? [String: [String: Any]])
            for locale in locales {
                let shown = Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: [locale])
                for key in keys {
                    let action = try advertised(XCTUnwrap(shown.first.flatMap { names[$0]?[key] as? String }))
                    let match = SystemActionName(key, bundle: path, languages: [locale]).match(in: ["AXPress", action])
                    XCTAssertEqual(match, .one(action), "\(key) in \(locale)")
                }
            }
        }
    }

    func testShowDetailsIsFoundBesideOtherActions() {
        let details = advertised("Show Details")
        let actions = ["AXPress", advertised("Open"), details, advertised("Close")]
        XCTAssertEqual(SystemActionName.showNotificationDetails.match(in: actions), .one(details))
    }

    func testConnectIsFoundBesideOtherActions() {
        let connect = advertised("Connect")
        let actions = ["AXPress", advertised("Disconnect"), connect]
        XCTAssertEqual(WiFiSettingsJoiner.connect.match(in: actions), .one(connect))
    }

    func testTheTranslatedNameWinsOverAnAppsOwnEnglishButton() {
        let translated = advertised("Lukk")
        XCTAssertEqual(close.match(in: [advertised("Close"), translated]), .one(translated))
        XCTAssertEqual(close.match(in: [translated, advertised("Close")]), .one(translated))
    }

    func testEnglishCountsOnlyWithoutTheTranslation() {
        let english = advertised("Close")
        XCTAssertEqual(close.match(in: ["AXPress", english]), .one(english))
        XCTAssertEqual(close.match(in: [english, english]), .several)
    }

    func testRepeatedNamesAreAmbiguousAndLongerNamesDoNotCount() {
        let translated = advertised("Lukk")
        XCTAssertEqual(close.match(in: [translated, translated]), .several)
        XCTAssertEqual(close.match(in: [advertised("Lukk alle"), advertised("Close All"), "AXPress"]), .none)
    }
}
