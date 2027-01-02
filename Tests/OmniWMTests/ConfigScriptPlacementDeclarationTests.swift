// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ConfigScriptPlacementDeclarationTests: XCTestCase {
    private let loader = ConfigScriptLoader()
    private let countLimit = Int(OMNI_CONFIG_PLACEMENT_COLUMN_COUNT_LIMIT)

    func testKeepAppActivePolicy() async throws {
        let evaluation = try await load([
            "omniwm.focusPolicy { match = { bundleId = 'test.Editor' }, keepAppActiveAfterLastWindow = false }",
            "omniwm.focusPolicy { keepAppActiveAfterLastWindow = true }"
        ])
        XCTAssertEqual(evaluation.focusPolicies.count, 2)
        XCTAssertEqual(evaluation.focusPolicies.first?.bundleId, "test.Editor")
        XCTAssertEqual(evaluation.focusPolicies.first?.keepAppActiveAfterLastWindow, false)
        XCTAssertEqual(evaluation.focusPolicies.last?.keepAppActiveAfterLastWindow, true)
        try await assertRejected(
            "omniwm.focusPolicy { match = { bundleId = '' }, keepAppActiveAfterLastWindow = true }",
            reason: "focusPolicy bundle IDs"
        )
        try await assertRejected("omniwm.focusPolicy {}", reason: "requires an action")
        try await assertRejected("omniwm.focusPolicy { keepAppActiveAfterLastWindow = 1 }", reason: "boolean")
    }

    func testPolicyOrderAndExactSelectors() async throws {
        let bundle = "test.Editor"
        let source = "Café"
        let display = "Studio Display"
        let writing = "Writing"
        let threshold = 2
        let evaluation = try await load([
            """
            omniwm.placement {
                match = { bundleId = '\(bundle)', workspace = '\(source)', display = '\(display)' },
                workspace = '\(writing)',
                niri = {
                    otherwise = { kind = 'own-column', tabbed = true },
                    atColumnCount = { count = \(threshold), action = { kind = 'focused-tab' } },
                },
            }
            """,
            "omniwm.placement { niri = { otherwise = { kind = 'default' } } }",
            "omniwm.placement { workspace = 'Later' }"
        ])
        XCTAssertNil(evaluation.generation)
        let policies = ConfigPlacementPolicies(evaluation.placements)
        XCTAssertTrue(policies.needsWorkspaceName)
        XCTAssertTrue(policies.needsDisplayName)
        XCTAssertTrue(policies.canUseFocusedTab)
        let index = try XCTUnwrap(matching(bundle, source, display, policies: policies))
        let match = policies.decision(at: index)
        XCTAssertEqual(match.workspace, writing)
        let niri = try XCTUnwrap(match.niri)
        XCTAssertEqual(niri.action(columnCount: threshold - 1), .ownColumn(tabbed: true))
        XCTAssertEqual(niri.action(columnCount: threshold), .focusedTab)
        XCTAssertEqual(niri.action(columnCount: threshold + 1), .focusedTab)

        let unmatched = [
            (bundle, source.decomposedStringWithCanonicalMapping, display),
            (bundle.lowercased(), source, display),
            (bundle, source, display.lowercased())
        ]
        for (bundleId, workspace, displayName) in unmatched {
            let index = try XCTUnwrap(matching(bundleId, workspace, displayName, policies: policies))
            let fallback = policies.decision(at: index)
            XCTAssertNil(fallback.workspace)
            XCTAssertEqual(fallback.niri?.action(columnCount: threshold), .default)
        }
    }

    private func matching(
        _ bundleId: String, _ workspaceName: String, _ displayName: String, policies: borrowing ConfigPlacementPolicies
    ) -> Int? {
        let rawName = "1"
        let configurations = [WorkspaceConfiguration(name: rawName, displayName: workspaceName)]
        let displayId: UInt32 = 37
        let monitor = Monitor(
            id: .init(displayId: displayId), displayId: displayId, frame: .zero, visibleFrame: .zero,
            hasNotch: false, name: displayName, isMain: true
        )
        let monitors = [monitor]
        return policies.firstDestinationIndex(
            bundleId: bundleId, workspaceName: rawName, monitorId: monitor.id,
            monitors: monitors.span, configurations: configurations.span
        )
    }

    func testPlacementAcceptsBoundaryLengthsCountsAndUnspecifiedTabbed() async throws {
        let nameLimit = Int(OMNI_CONFIG_PLACEMENT_NAME_BYTE_LIMIT)
        let scalar = "é"
        let name = String(repeating: scalar, count: nameLimit / scalar.utf8.count)
            + String(repeating: "Z", count: nameLimit % scalar.utf8.count)
        XCTAssertEqual(name.utf8.count, nameLimit)
        let source = """
        omniwm.placement {
            workspace = '\(name)',
            niri = {
                otherwise = { kind = 'own-column' },
                atColumnCount = { count = \(countLimit), action = { kind = 'focused-tab' } },
            },
        }
        """
        let evaluation = try await load([source])
        let policy = try XCTUnwrap(evaluation.placements.first)
        XCTAssertEqual(policy.workspace, name)
        XCTAssertEqual(policy.niri?.action(columnCount: countLimit - 1), .ownColumn(tabbed: false))
        XCTAssertEqual(policy.niri?.action(columnCount: countLimit), .focusedTab)
        try await assertRejected("omniwm.placement { workspace = '\(name)Z' }", reason: "1 to \(nameLimit) UTF-8 bytes")
    }

    func testPlacementCountCapAndCallerLine() async throws {
        let limit = Int(OMNI_CONFIG_PLACEMENT_LIMIT)
        let declaration = "omniwm.placement { workspace = 'Writing' }"
        let lines = ["for index = 1, \(limit) do", "    \(declaration)", "end"]
        let evaluated = try await load(lines)
        XCTAssertEqual(evaluated.placements.count, limit)
        try await assertRejected(declaration, after: lines, reason: "config placement limit exceeded")
    }

    func testMalformedPlacementTablesReportCallerLine() async throws {
        let cases = [
            ("nil", "one policy table"),
            ("{}, nil", "one policy table"),
            ("{}", "needs a workspace or niri action"),
            ("{ destination = 'Writing' }", "unknown placement policy field"),
            ("{ match = true, workspace = 'Writing' }", "match expects a table"),
            ("{ match = { app = 'test.Editor' }, workspace = 'Writing' }", "unknown placement match field"),
            ("{ match = { bundleId = 1 }, workspace = 'Writing' }", "expected a string token"),
            ("{ match = { workspace = '' }, workspace = 'Writing' }", "UTF-8 bytes"),
            ("{ match = { display = string.char(255) }, workspace = 'Writing' }", "valid UTF-8"),
            ("{ niri = true }", "niri expects a table"),
            ("{ niri = { other = {} } }", "unknown placement niri field"),
            ("{ niri = {} }", "niri requires otherwise"),
            ("{ niri = { otherwise = true } }", "action expects a table"),
            ("{ niri = { otherwise = {} } }", "action requires kind"),
            ("{ niri = { otherwise = { kind = 'normal' } } }", "unknown placement action kind"),
            ("{ niri = { otherwise = { kind = 'default', extra = true } } }", "unknown placement action field"),
            (
                "{ niri = { otherwise = { kind = 'default', tabbed = false } } }",
                "tabbed is only available for own-column"
            ),
            ("{ niri = { otherwise = { kind = 'own-column', tabbed = 1 } } }", "tabbed expects a boolean")
        ]
        for (policy, reason) in cases {
            try await assertRejected("omniwm.placement(\(policy))", reason: reason)
        }
    }

    func testMalformedColumnCountAndThresholdActionReportCallerLine() async throws {
        let action = "{ kind = 'focused-tab' }"
        let threshold = "count = 1, action = \(action)"
        let cases = [
            ("true", "atColumnCount expects a table"),
            ("{ count = 1 }", "atColumnCount requires count and action"),
            ("{ action = \(action) }", "atColumnCount requires count and action"),
            ("{ \(threshold), extra = 0 }", "unknown placement atColumnCount field")
        ]
        for (fields, reason) in cases {
            try await assertRejected(thresholdDeclaration(fields), reason: reason)
        }
        for value in ["0", "-1", "'1'", "1.5", "math.huge", "0/0", String(countLimit + 1)] {
            try await assertRejected(
                thresholdDeclaration("{ count = \(value), action = \(action) }"),
                reason: "count must be a positive signed 32-bit integer"
            )
        }
    }

    func testPlacementIsLoadOnly() async throws {
        let binding = "omniwm.command('Place', function()"
        let declaration = "    omniwm.placement { workspace = 'Writing' }"
        let evaluation = try await load([binding, declaration, "end)"])
        XCTAssertTrue(evaluation.placements.isEmpty)
        let generation = try XCTUnwrap(evaluation.generation)
        let function = try XCTUnwrap(evaluation.namedCommands.first?.function)
        do {
            _ = try await generation.invoke(function: function, context: ConfigScriptContext())
            XCTFail("Placement should fail inside a running callback")
        } catch {
            XCTAssertEqual(error.line, binding.split(separator: "\n").count + 1)
            XCTAssertTrue(error.message.contains("only available while loading the config"), error.message)
        }
    }

    private func thresholdDeclaration(_ fields: String) -> String {
        "omniwm.placement { niri = { otherwise = { kind = 'default' }, atColumnCount = \(fields) } }"
    }

    private func assertRejected(_ declaration: String, after lines: [String] = ["local prefix = true"], reason: String)
        async throws
    {
        do {
            _ = try await load(lines + [declaration])
            XCTFail("Accepted \(declaration)")
        } catch let failure as ConfigScriptError {
            XCTAssertEqual(failure.line, lines.count + 1, failure.message)
            XCTAssertTrue(failure.message.contains(reason), failure.message)
        }
    }

    private func load(_ lines: [String]) async throws -> ConfigScriptEvaluation {
        try await loader.evaluate(Data(lines.joined(separator: "\n").utf8), hyperMask: 0)
    }
}
