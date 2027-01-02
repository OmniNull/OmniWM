// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class TitleComparisonTests: XCTestCase {
    private let app = "com.example.app"

    func testComparisonsAgreeWithTheDecisionTheEngineMakes() {
        let engine = WindowRuleEngine()
        engine.rebuild(rules: [
            AppRule(bundleId: app, titleSubstring: "invoice", layout: .float),
            AppRule(bundleId: app, titleRegex: "^Invoice \\d+$", layout: .float)
        ])
        for title in ["", "Invoice 12", "invoice", "INVOICE draft", "Letter"] {
            let facts = WindowRuleFacts(
                appName: "Example",
                ax: AXWindowFacts(
                    role: nil, subrole: nil, title: title, hasCloseButton: true, hasFullscreenButton: true,
                    fullscreenButtonEnabled: true, hasZoomButton: true, hasMinimizeButton: true, appPolicy: .regular,
                    bundleId: app, attributeFetchSucceeded: true
                ),
                sizeConstraints: nil, windowServer: nil
            )
            XCTAssertEqual(
                comparisons(engine, title: title),
                Dictionary(uniqueKeysWithValues: engine.compiledUserRules.map {
                    ($0.rule.id.uuidString, $0.matches(facts) ? "matched" : "not_matched")
                }),
                title
            )
        }
        XCTAssertEqual(comparisons(engine, title: nil).map { Set($0.values) }, ["no_title"])
    }

    func testOnlyActiveTitleRulesOfTheAppAreListed() throws {
        let broken = AppRule(bundleId: app, titleRegex: "(", layout: .float)
        let named = AppRule(bundleId: "", appNameSubstring: "exam", titleSubstring: "a", layout: .float)
        let shortcuts = try AppRule(
            bundleId: app, titleSubstring: "a", passThrough: AppRuleShortcutPassThrough(["Command+K"])
        )
        let both = try AppRule(
            bundleId: app, titleSubstring: "b", layout: .float, passThrough: AppRuleShortcutPassThrough(["Command+K"])
        )
        let others = [
            AppRule(bundleId: app, layout: .float),
            AppRule(bundleId: app, titleSubstring: "a"),
            AppRule(bundleId: app, titleRegex: "("),
            AppRule(bundleId: "com.example.other", titleSubstring: "a", layout: .float),
            AppRule(bundleId: "com.example.other", titleRegex: "(", layout: .float),
            AppRule(bundleId: app, appNameSubstring: "Notes", titleSubstring: "a", layout: .float)
        ]
        let engine = WindowRuleEngine()
        engine.rebuild(rules: [broken, named, shortcuts, both] + others)
        XCTAssertEqual(comparisons(engine, title: "a"), [
            broken.id.uuidString: "invalid_pattern", named.id.uuidString: "matched", shortcuts.id.uuidString: "matched",
            both.id.uuidString: "not_matched"
        ])
        engine.rebuild(rules: others)
        XCTAssertNil(comparisons(engine, title: "a"))
    }

    private func comparisons(_ engine: WindowRuleEngine, title: String?) -> [String: String]? {
        engine.titleComparisons(bundleId: app, appName: "Example", title: title)
    }
}
