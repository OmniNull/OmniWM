// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class RuleExampleTests: XCTestCase {
    private let bundle = "com.example.Reader"

    func testCheckReadsOnlyTheMatchingWindowAndShowsEachWinningRule() throws {
        let controller = WindowAdmissionTestSupport.controller(ownedWindowRegistry: OwnedWindowRegistry())
        defer {
            controller.axEventHandler.cleanup()
            controller.layoutRefreshController.resetState()
            controller.axManager.cleanup()
        }
        let general = AppRule(bundleId: bundle, layout: .float, minWidth: 720)
        let title = "Documentation"
        let specific = AppRule(bundleId: bundle, titleSubstring: title, layout: .tile)
        let otherApp = AppRule(bundleId: "com.example.Other", layout: .tile)
        controller.windowRuleEngine.rebuild(rules: [general, specific, otherApp])
        let normal = WindowToken(pid: .max, windowId: Int(pid_t.max))
        let selected = WindowToken(pid: normal.pid, windowId: normal.windowId + 1)
        let windows = [normal: "New window", selected: "Swift \(title)"]
        let manager = controller.workspaceManager
        let workspace = try XCTUnwrap(controller.activeWorkspace()?.id)
        var evidence: [WindowToken: WMController.WindowDecisionEvaluation] = [:]
        for (token, name) in windows {
            let evaluation = evaluate(token, title: name, in: controller)
            evidence[token] = evaluation
            let metadata = controller.axEventHandler.makeManagedReplacementMetadata(
                bundleId: bundle, workspaceId: workspace, mode: .tiling, facts: evaluation.facts
            )
            manager.addWindow(
                WindowAdmissionTestSupport.axRef(for: token), pid: token.pid, windowId: token.windowId,
                to: workspace, managedReplacementMetadata: metadata
            )
        }
        var reads: [WindowToken] = []
        controller.windowDispositionEvaluationForTests = { token in
            reads.append(token)
            return evidence[token]
        }
        guard case .unavailable = RuleExample(controller: controller, rule: otherApp).check() else {
            return XCTFail("An unrelated app cannot supply an example")
        }
        XCTAssertTrue(reads.isEmpty)
        guard case let .result(snapshot, matches, ties) = RuleExample(controller: controller, rule: specific).check()
        else {
            return XCTFail("Expected an example of the title-specific rule")
        }
        XCTAssertTrue(matches)
        XCTAssertTrue(ties.isEmpty)
        XCTAssertEqual(reads, [selected])
        XCTAssertEqual(snapshot.title, windows[selected])
        XCTAssertEqual(snapshot.disposition, .managed)
        XCTAssertEqual(snapshot.ruleProvenance.layout, specific.id)
        XCTAssertEqual(snapshot.minWidth, general.minWidth)
        XCTAssertEqual(snapshot.ruleProvenance.minWidth, general.id)
    }

    func testOnlyEligibleMatchesCompetingForTheSameSettingBreakTiesByOrder() {
        let controller = WindowAdmissionTestSupport.controller(ownedWindowRegistry: OwnedWindowRegistry())
        defer {
            controller.axEventHandler.cleanup()
            controller.layoutRefreshController.resetState()
            controller.axManager.cleanup()
        }
        let title = "Documentation"
        let reader = AppRule(
            bundleId: bundle, appNameSubstring: "Reader", titleSubstring: title, layout: .float, borderPlacement: .above
        )
        let explicit = AppRule(
            bundleId: bundle, axRole: kAXWindowRole as String, axSubrole: kAXStandardWindowSubrole as String,
            layout: .tile, exemptFromInactiveDimming: true
        )
        let engine = controller.windowRuleEngine
        let token = WindowToken(pid: .max, windowId: Int(pid_t.max))
        for pair in [[reader, explicit], [explicit, reader]] {
            engine.rebuild(rules: pair)
            let normal = evaluate(token, title: title, in: controller)
            XCTAssertEqual(normal.decision.ruleProvenance.layout, pair.first?.id)
            XCTAssertEqual(RuleExample.tieBreaks(in: normal, rules: engine.compiledUserRules), ["window layout"])

            let special = evaluate(token, title: title, in: controller, level: CGWindowLevelForKey(.statusWindow))
            XCTAssertEqual(special.decision.ruleProvenance.layout, explicit.id)
            XCTAssertTrue(RuleExample.tieBreaks(in: special, rules: engine.compiledUserRules).isEmpty)
        }
    }

    private func evaluate(
        _ token: WindowToken,
        title: String,
        in controller: WMController,
        level: Int32 = CGWindowLevelForKey(.normalWindow)
    ) -> WMController.WindowDecisionEvaluation {
        let facts = WindowRuleFacts(
            appName: "Reader",
            ax: AXWindowFacts(
                role: kAXWindowRole as String, subrole: kAXStandardWindowSubrole as String, title: title,
                hasCloseButton: true, hasFullscreenButton: true, fullscreenButtonEnabled: true,
                hasZoomButton: true, hasMinimizeButton: true, appPolicy: .regular,
                bundleId: bundle, attributeFetchSucceeded: true
            ),
            sizeConstraints: .unconstrained,
            windowServer: WindowServerInfo(
                id: UInt32(token.windowId), pid: token.pid, level: level, frame: .zero
            )
        )
        return .init(
            token: token, facts: facts,
            decision: controller.windowRuleEngine.decision(for: facts, token: token, appFullscreen: false),
            appFullscreen: false, manualOverride: nil, admissionGeometry: nil
        )
    }
}
