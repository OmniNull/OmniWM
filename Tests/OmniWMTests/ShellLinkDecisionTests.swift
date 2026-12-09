// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class ShellLinkDecisionTests: XCTestCase {
    private let principal = ShellWidgetPrincipal(
        role: .component, name: "links", source: "origin:7/widget/widgets/links"
    )

    func testLinkDecisionsRoundTripAndTheListIsOptional() throws {
        var decisions = ShellPermissionDecisions()
        decisions.setLink(.allowed, for: principal)
        let decoded = try JSONDecoder().decode(ShellPermissionDecisions.self, from: JSONEncoder().encode(decisions))
        XCTAssertEqual(decoded, decisions)
        XCTAssertTrue(try JSONDecoder().decode(ShellPermissionDecisions.self, from: Data("{}".utf8)).links.isEmpty)

        decisions.setLink(.denied, for: principal)
        XCTAssertEqual(decisions.links.map(\.allowed), [false])
        decisions.setLink(nil, for: principal)
        XCTAssertTrue(decisions.links.isEmpty)
    }

    func testTheStoreAnswersLinkDecisionsAndADenyWins() {
        var decisions = ShellPermissionDecisions()
        let permissions = ShellNetworkPermissions(decisions: decisions)
        XCTAssertNil(permissions.decideLink(for: principal))

        let link = ShellPermissionDecisions.Link(
            role: principal.role, name: principal.name, source: principal.source, allowed: true
        )
        var denial = link
        denial.allowed = false
        decisions.links = [link, denial]
        XCTAssertTrue(permissions.update(decisions: decisions))
        XCTAssertEqual(permissions.decideLink(for: principal), false)
    }

    @MainActor
    func testDuplicateLinkRowsFromTheSettingsFileShowAndEnforceTheDenial() throws {
        let allow = ShellPermissionDecisions.Link(
            role: principal.role, name: principal.name, source: principal.source, allowed: true
        )
        var deny = allow
        deny.allowed = false
        var configured = SettingsExport.defaults()
        configured.shellPermissions.links = [allow, deny]

        let decoded = try SettingsLuauDocument(SettingsLuauDocument.initialSource(configured)).export.shellPermissions
        XCTAssertEqual(decoded.links, [allow, deny])
        XCTAssertEqual(decoded.effectiveLinks.map(\.index), [1])
        XCTAssertEqual(decoded.effectiveLinks.map(\.link.allowed), [false])
        XCTAssertEqual(ShellNetworkPermissions(decisions: decoded).decideLink(for: principal), false)
    }
}
