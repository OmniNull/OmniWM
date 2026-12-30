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

    func testEveryMakerIsAskedOnceInEachRunAndOnlyOpenPagesAppear() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = fixture.primary
        let second = Fixture.Repository(id: first.id + 1, name: "garden/clock")
        let third = Fixture.Repository(id: second.id + 1, name: "garden/bell")
        let revision = Fixture.Revision("a", version: fixture.current)
        try fixture.list([first, second, third])
        try fixture.head(revision, for: first, extra: ", author = \"somebody-else\"")
        try fixture.head(revision, for: second)
        try fixture.head(revision, for: third)
        fixture.openSponsorsPage(of: fixture.publisher)
        try fixture.closeSponsorsPage(of: "garden")
        let result = try await fixture.discover()
        XCTAssertEqual(asked(fixture), [Fixture.sponsorsPath("garden"), Fixture.sponsorsPath(fixture.publisher)])
        XCTAssertEqual(result.index.packages.count, [first, second, third].count)
        XCTAssertEqual(result.index.packages.compactMap(\.sponsor), [fixture.publisher])
        XCTAssertNil(result.plan.ledger.latest(for: first.packageID)?.sponsor)
        XCTAssertEqual(fixture.hostsWithToken, [CatalogGitHubClient.api.host])
        fixture.clearRequests()
        try fixture.closeSponsorsPage(of: fixture.publisher)
        fixture.openSponsorsPage(of: "garden")
        let next = try await fixture.discover(previous: result.folder, at: fixture.nextDate)
        XCTAssertEqual(next.index.packages.compactMap(\.sponsor), [second, third].map { _ in "garden" })
        XCTAssertEqual(next.index.packages.map(\.asset), result.index.packages.map(\.asset))
        XCTAssertEqual(asked(fixture), [Fixture.sponsorsPath("garden"), Fixture.sponsorsPath(fixture.publisher)])
        XCTAssertFalse(fixture.requestPaths.contains(first.treePath(revision)))
        XCTAssertTrue(next.plan.releases.isEmpty)
    }

    func testRepositoryThatChangedHandsHasNoSponsor() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = fixture.primary
        let revision = Fixture.Revision("a", version: fixture.current)
        try fixture.list([source])
        try fixture.head(revision, for: source)
        fixture.openSponsorsPage(of: fixture.publisher)
        let result = try await fixture.discover()
        XCTAssertEqual(result.index.packages.compactMap(\.sponsor), [fixture.publisher])
        let moved = Fixture.Repository(id: source.id, name: "another/clock")
        try fixture.list([moved])
        try fixture.head(revision, for: moved)
        fixture.openSponsorsPage(of: "another")
        let next = try await fixture.discover(previous: result.folder, at: fixture.nextDate)
        XCTAssertEqual(next.index.packages.map(\.id), [source.packageID])
        XCTAssertNil(try XCTUnwrap(next.index.packages.first).sponsor)
    }

    func testPublicStyleAuthorSurvivesReleaseVerificationAndIsCheckedAgainWithoutReadingUnchangedFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = fixture.primary
        try fixture.list([source])
        try fixture.head(Fixture.Revision("a", version: fixture.current), for: source)
        try styles(fixture, author: author, revision: "b")
        fixture.openSponsorsPage(of: fixture.publisher)
        fixture.openSponsorsPage(of: author)
        let result = try await fixture.discover()
        XCTAssertEqual(result.index.styleSponsors, [style: author])
        let pending = try fixture.pending(result)
        let verified = try fixture.recover(
            previous: pending.folder, verified: fixture.verification(pending.proofs), at: fixture.nextDate
        )
        XCTAssertEqual(verified.index.styleSponsors, [style: author])
        XCTAssertEqual(verified.index.packages.compactMap(\.sponsor), [fixture.publisher])
        fixture.clearRequests()
        try fixture.closeSponsorsPage(of: author)
        let next = try await fixture.discover(previous: verified.folder)
        XCTAssertTrue(next.index.styleSponsors.isEmpty)
        XCTAssertFalse(fixture.requestPaths.contains { $0.contains("/git/blobs/") })
        XCTAssertTrue(fixture.requestPaths.contains(Fixture.stylePath))
        XCTAssertTrue(asked(fixture).contains(Fixture.sponsorsPath(author)))
    }

    func testPageWithoutAnswerKeepsWhatWasPublishedAndStillAllowsPublishing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = fixture.primary
        let newcomer = Fixture.Repository(id: source.id + 1, name: "garden/clock")
        try fixture.list([source])
        try fixture.head(Fixture.Revision("a", version: fixture.current), for: source)
        fixture.openSponsorsPage(of: fixture.publisher)
        let initial = try await fixture.discover()
        XCTAssertFalse(try initial.summary().contains("without an answer"))
        fixture.failSponsorsPage(of: fixture.publisher)
        fixture.failSponsorsPage(of: "garden")
        try fixture.list([source, newcomer])
        try fixture.head(Fixture.Revision("b", version: fixture.higher), for: source)
        try fixture.head(Fixture.Revision("a", version: fixture.current), for: newcomer)
        let updated = try await fixture.discover(previous: initial.folder)
        XCTAssertEqual(updated.index.packages.compactMap(\.sponsor), [fixture.publisher])
        XCTAssertEqual(updated.plan.releases.map(\.id).sorted(), [newcomer.packageID, source.packageID])
        XCTAssertTrue(updated.index.skipped.isEmpty)
        XCTAssertTrue(try updated.summary().contains("without an answer: \([source, newcomer].count)"))
    }

    func testUnreadableStylesKeepTheirAuthorsAndTheSummarySaysSo() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.list([])
        try styles(fixture, author: author, revision: "a")
        fixture.openSponsorsPage(of: author)
        let initial = try await fixture.discover()
        XCTAssertFalse(try initial.summary().contains(Fixture.stylePath))
        fixture.fail(Fixture.stylePath, status: Fixture.unavailableStatus)
        let next = try await fixture.discover(previous: initial.folder)
        XCTAssertEqual(next.index.styleSponsors, [style: author])
        XCTAssertTrue(try next.summary().contains(Fixture.stylePath))
    }

    func testPausedRunKeepsPublishedSponsors() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = fixture.primary
        try fixture.list([source])
        try fixture.head(Fixture.Revision("a", version: fixture.current), for: source)
        fixture.openSponsorsPage(of: fixture.publisher)
        let result = try await fixture.discover()
        fixture.throttle(Fixture.searchPath, resource: Fixture.searchResource)
        let paused = try await fixture.discover(previous: result.folder)
        XCTAssertFalse(try XCTUnwrap(paused.plan.crawl).finished)
        XCTAssertEqual(paused.index.packages.compactMap(\.sponsor), [fixture.publisher])
    }

    func testChangingTheOfficialTreeRefreshesAuthorsAndSkipsOmniNullAndNestedFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.list([])
        try styles(fixture, author: "OmniNull", revision: "a")
        fixture.openSponsorsPage(of: author)
        let first = try await fixture.discover()
        XCTAssertTrue(first.index.styleSponsors.isEmpty)
        XCTAssertTrue(asked(fixture).isEmpty)
        try styles(fixture, author: author, revision: "b")
        let next = try await fixture.discover(previous: first.folder)
        XCTAssertEqual(next.index.styleSponsors, [style: author])
        try styles(fixture, author: "other", revision: "c")
        let changed = try await fixture.discover(previous: next.folder)
        XCTAssertTrue(changed.index.styleSponsors.isEmpty)
    }

    private func asked(_ fixture: Fixture) -> [String] {
        fixture.requestPaths.filter { $0.hasPrefix(Fixture.sponsorsPath("")) }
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
