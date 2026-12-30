// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
@testable import OmniWMCatalogTool
import XCTest

@MainActor
final class CatalogSponsorTests: XCTestCase {
    private typealias Fixture = CatalogDiscoveryFixture
    private typealias Object = [String: Any]
    private let style = "lefty"
    private let author = "artist"

    func testOneRequestRefreshesUnchangedRepositoriesAndOnlyPublicListingsAppear() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = fixture.primary
        let second = Fixture.Repository(id: first.id + 1, name: "garden/clock", ownerID: first.ownerID + 1)
        let revision = Fixture.Revision("a", version: fixture.current)
        try fixture.list([first, second])
        try fixture.head(revision, for: first, extra: ", author = \"somebody-else\"")
        try fixture.head(revision, for: second)
        try fixture.reply(["data": [
            "r\(first.id)": repository(first),
            "r\(second.id)": repository(second, isPublic: false)
        ]], at: Fixture.graphPath)
        let result = try await fixture.discover()
        XCTAssertEqual(fixture.requestPaths.filter { $0 == Fixture.graphPath }, [Fixture.graphPath])
        XCTAssertEqual(result.index.packages.count, [first, second].count)
        XCTAssertEqual(result.index.packages.compactMap(\.sponsor), [fixture.publisher])
        XCTAssertNil(result.plan.ledger.latest(for: first.packageID)?.sponsor)
        fixture.clearRequests()
        try fixture.reply(["data": [
            "r\(first.id)": repository(first, isPublic: false),
            "r\(second.id)": repository(second)
        ]], at: Fixture.graphPath)
        let next = try await fixture.discover(previous: result.folder, at: fixture.nextDate)
        XCTAssertEqual(next.index.packages.compactMap(\.sponsor), ["garden"])
        XCTAssertEqual(next.index.packages.map(\.asset), result.index.packages.map(\.asset))
        XCTAssertEqual(fixture.requestPaths.filter { $0 == Fixture.graphPath }, [Fixture.graphPath])
        XCTAssertFalse(fixture.requestPaths.contains(first.treePath(revision)))
        XCTAssertTrue(next.plan.releases.isEmpty)
    }

    func testWrongRepositoryOwnerOrLoginCannotReceiveSponsorship() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = fixture.primary
        try fixture.list([source])
        try fixture.head(Fixture.Revision("a", version: fixture.current), for: source)
        let changed = [
            Fixture.Repository(id: source.id + 1, name: source.name),
            Fixture.Repository(id: source.id, name: source.name, ownerID: source.ownerID + 1),
            Fixture.Repository(id: source.id, name: "another/clock")
        ]
        for other in changed {
            try fixture.reply(["data": ["r\(source.id)": repository(other)]], at: Fixture.graphPath)
            let result = try await fixture.discover()
            XCTAssertNil(try XCTUnwrap(result.index.packages.first).sponsor)
        }
    }

    func testPublicStyleAuthorSurvivesReleaseVerificationAndIsCheckedAgainWithoutReadingUnchangedFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = fixture.primary
        try fixture.list([source])
        try fixture.head(Fixture.Revision("a", version: fixture.current), for: source)
        try styles(fixture, author: author, revision: "b")
        try fixture.reply(["data": [
            "r\(source.id)": repository(source),
            "a0": ["login": author, "sponsorsListing": ["isPublic": true]]
        ]], at: Fixture.graphPath)
        let result = try await fixture.discover()
        XCTAssertEqual(result.index.styleSponsors, [style: author])
        XCTAssertEqual(fixture.requestPaths.filter { $0 == Fixture.graphPath }, [Fixture.graphPath])
        let pending = try fixture.pending(result)
        let verified = try fixture.recover(
            previous: pending.folder, verified: fixture.verification(pending.proofs), at: fixture.nextDate
        )
        XCTAssertEqual(verified.index.styleSponsors, [style: author])
        XCTAssertEqual(verified.index.packages.compactMap(\.sponsor), [fixture.publisher])
        fixture.clearRequests()
        try fixture.reply(["data": ["a0": ["login": author, "sponsorsListing": NSNull()]]], at: Fixture.graphPath)
        let next = try await fixture.discover(previous: verified.folder)
        XCTAssertTrue(next.index.styleSponsors.isEmpty)
        XCTAssertFalse(fixture.requestPaths.contains { $0.contains("/git/blobs/") })
        XCTAssertTrue(fixture.requestPaths.contains(Fixture.stylePath))
        XCTAssertTrue(fixture.requestPaths.contains(Fixture.graphPath))
    }

    func testUnavailableSponsorsOmitStaleLinksAndStillAllowPublishing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = fixture.primary
        try fixture.list([source])
        try fixture.head(Fixture.Revision("a", version: fixture.current), for: source)
        try fixture.reply(["data": ["r\(source.id)": repository(source)]], at: Fixture.graphPath)
        let initial = try await fixture.discover()
        XCTAssertEqual(initial.index.packages.compactMap(\.sponsor), [fixture.publisher])
        fixture.fail(Fixture.graphPath, status: Fixture.unavailableStatus)
        let missing = try await fixture.discover(previous: initial.folder)
        XCTAssertNil(try XCTUnwrap(missing.index.packages.first).sponsor)
        try fixture.head(Fixture.Revision("b", version: fixture.higher), for: source)
        let updated = try await fixture.discover(previous: missing.folder)
        XCTAssertNil(try XCTUnwrap(updated.index.packages.first).sponsor)
        XCTAssertEqual(updated.plan.releases.map(\.version), [fixture.higher])
        XCTAssertTrue(updated.index.skipped.isEmpty)
    }

    func testChangingTheOfficialTreeRefreshesAuthorsAndSkipsOmniNullAndNestedFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.list([])
        try styles(fixture, author: "OmniNull", revision: "a")
        let first = try await fixture.discover()
        XCTAssertTrue(first.index.styleSponsors.isEmpty)
        XCTAssertFalse(fixture.requestPaths.contains(Fixture.graphPath))
        try styles(fixture, author: author, revision: "b")
        try fixture.reply(["data": ["a0": [
            "login": author, "sponsorsListing": ["isPublic": true]
        ]]], at: Fixture.graphPath)
        let next = try await fixture.discover(previous: first.folder)
        XCTAssertEqual(next.index.styleSponsors, [style: author])
        try styles(fixture, author: "other", revision: "c")
        let mismatch = try await fixture.discover(previous: next.folder)
        XCTAssertTrue(mismatch.index.styleSponsors.isEmpty)
    }

    private func repository(_ source: Fixture.Repository, isPublic: Bool = true) -> Object {
        let owner: Object = [
            "login": String(source.name.prefix { $0 != "/" }), "databaseId": source.ownerID,
            "sponsorsListing": ["isPublic": isPublic]
        ]
        return ["databaseId": source.id, "owner": owner]
    }

    private func styles(_ fixture: Fixture, author: String, revision: Character) throws {
        let head = Fixture.Revision(revision, version: fixture.current)
        let fields: Object = ["mode": "100644", "type": "blob", "sha": head.sha]
        let root = fields.merging(["path": "\(style)/style.luau"]) { _, value in value }
        let nested = fields.merging(["path": "\(style)/lib/style.luau"]) { _, value in value }
        try fixture.reply([
            "truncated": false, "sha": head.tree, "tree": [root, nested]
        ], at: Fixture.stylePath)
        let manifest = "return { name = \"\(style)\", author = \"\(author)\" }"
        fixture.data(Data(manifest.utf8), at: "/repos/OmniNull/OmniWM/git/blobs/\(head.sha)")
    }
}
