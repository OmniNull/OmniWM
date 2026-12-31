// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
@testable import OmniWMCatalogTool
import XCTest

@MainActor
final class CatalogIconTests: XCTestCase {
    private typealias Fixture = CatalogDiscoveryFixture
    private let icon = "clock.fill"

    func testAnAppAlsoCarriesItsManifestIcon() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = fixture.root.appending(path: "apps/clock")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let manifest = """
        return { version = "\(fixture.current)", views = { "window" }, window = {}, license = "MIT", icon = "\(icon)" }
        """
        try Data(manifest.utf8).write(to: root.appending(path: "component.manifest.luau"))
        try Data("return {}".utf8).write(to: root.appending(path: "init.luau"))
        let source = try CatalogSource.directory(fixture.root.path, id: "local", date: fixture.date)
        let candidate = try XCTUnwrap(CatalogCandidate.discover(in: source).first)
        let app = try await candidate.build(from: source, programsFloor: nil)
        XCTAssertEqual(app.package.kind, .app)
        XCTAssertEqual(app.package.icon, icon)
    }

    func testReadsTheOriginalManifestOnceEvenWhenANewerCommitChangesItsIcon() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = Fixture.Revision("a", version: fixture.current)
        let changed = Fixture.Revision("b", version: fixture.current)
        try fixture.list([fixture.primary])
        try fixture.head(first, for: fixture.primary, extra: ", icon = \"\(icon)\"")
        let initial = try await fixture.discover()
        let original = try XCTUnwrap(initial.index.packages.first)
        XCTAssertEqual(original.icon, icon)
        try removeIconFields(from: initial.folder)
        try fixture.head(changed, for: fixture.primary, extra: ", icon = \"moon\"")
        fixture.clearRequests()
        let refreshed = try await fixture.discover(previous: initial.folder, at: fixture.nextDate)
        let path = manifest(first, in: fixture.primary)
        XCTAssertEqual(fixture.requestPaths.filter { $0 == path }, [path])
        XCTAssertEqual(refreshed.index.packages, [original])
        XCTAssertEqual(refreshed.plan.ledger.latest(for: original.id), original)
        XCTAssertTrue(refreshed.plan.releases.isEmpty)
        fixture.clearRequests()
        let again = try await fixture.discover(previous: refreshed.folder)
        XCTAssertEqual(again.index.packages, [original])
        XCTAssertFalse(fixture.requestPaths.contains(path))
    }

    func testAMismatchedManifestIsRetriedAndAnAbsentIconIsRemembered() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = Fixture.Revision("a", version: fixture.current)
        let path = manifest(first, in: fixture.primary)
        try fixture.list([fixture.primary])
        let honest = ", author = \"test\""
        let changed = ", icon = \"moon.2\""
        XCTAssertEqual(honest.utf8.count, changed.utf8.count)
        try fixture.head(first, for: fixture.primary, extra: honest)
        let listed = try await fixture.discover()
        try removeIconFields(from: listed.folder)
        try fixture.head(first, for: fixture.primary, extra: changed)
        let mismatch = try await fixture.discover(previous: listed.folder)
        XCTAssertEqual(mismatch.index.packages, listed.index.packages)
        try fixture.head(first, for: fixture.primary, extra: honest)
        fixture.clearRequests()
        let retried = try await fixture.discover(previous: mismatch.folder)
        XCTAssertTrue(fixture.requestPaths.contains(path))
        fixture.clearRequests()
        let cached = try await fixture.discover(previous: retried.folder)
        XCTAssertEqual(cached.index.packages, listed.index.packages)
        XCTAssertFalse(fixture.requestPaths.contains(path))
    }

    private func manifest(_ release: Fixture.Revision, in repository: Fixture.Repository) -> String {
        "/\(repository.name)/\(release.sha)/widgets/clock/component.manifest.luau"
    }

    private func removeIconFields(from folder: URL) throws {
        typealias Object = [String: Any]
        let file = folder.appending(path: "ledger.json")
        var ledger = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? Object)
        var packages = try XCTUnwrap(ledger["packages"] as? [String: Object])
        let key = try XCTUnwrap(packages.keys.first)
        var latest = try XCTUnwrap(packages[key]?["latest"] as? Object)
        latest.removeValue(forKey: "icon")
        packages[key]?["latest"] = latest
        packages[key]?.removeValue(forKey: "iconChecked")
        ledger["packages"] = packages
        try JSONSerialization.data(withJSONObject: ledger).write(to: file)
    }
}
