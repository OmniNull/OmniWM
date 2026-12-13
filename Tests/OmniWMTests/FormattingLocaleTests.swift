// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

final class FormattingLocaleTests: XCTestCase {
    func testTheFormattingLocaleIsEnglishInTheSameRegion() {
        for identifier in ["de_DE", "fr_FR", "ja_JP", "en_CA", "sr_Latn_RS"] {
            let base = Locale(identifier: identifier)
            let pinned = Locale(identifier: FormattingLocale.englishIdentifier(for: base))
            XCTAssertEqual(pinned.language.languageCode, .english, identifier)
            XCTAssertEqual(pinned.region, base.region, identifier)
            XCTAssertEqual(pinned.measurementSystem, base.measurementSystem, identifier)
        }
    }

    func testAnExplicitHourCycleSurvivesTheLanguageSwitch() {
        for identifier in ["de_DE@hours=h12", "en_US@hours=h23"] {
            let base = Locale(identifier: identifier)
            let pinned = Locale(identifier: FormattingLocale.englishIdentifier(for: base))
            XCTAssertEqual(pinned.hourCycle, base.hourCycle, identifier)
        }
    }
}
