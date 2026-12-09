// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
@testable import OmniWMCatalogTool
import XCTest

@MainActor
final class CatalogRecoveryTests: XCTestCase {
    private typealias Fixture = CatalogDiscoveryFixture

    func testARemovalReachesTheIndexWhileAPendingReleaseFailsVerification() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = fixture.primary
        let update = Fixture.Revision("b", version: fixture.higher)
        try fixture.list([repository])
        try fixture.head(Fixture.Revision("a", version: fixture.current), for: repository)
        let published = try await fixture.discover()
        try fixture.head(update, for: repository)
        let pending = try await fixture.pending(fixture.discover(previous: published.folder), after: published.folder)
        let reason = "Removed while a release waits"
        try fixture.setBlocklist("""
        return { { id = "\(repository.name)", scope = "repository", reason = "\(reason)", critical = false } }
        """)
        let removal = [CatalogRemoval(id: repository.packageID, reason: reason, critical: false)]

        let overlay = try fixture.recover(previous: pending.folder)

        XCTAssertTrue(overlay.index.packages.isEmpty)
        XCTAssertEqual(overlay.index.removed, removal)
        XCTAssertEqual(overlay.plan.releases.map(\.commit), [update.sha])
        let release = try XCTUnwrap(overlay.plan.releases.first)
        let mutable = try fixture.verification([CatalogReleaseProof(
            tag: release.tag, draftID: XCTUnwrap(release.draftID), size: release.size, sha256: release.sha256,
            immutable: false
        )])
        XCTAssertThrowsError(try fixture.recover(previous: pending.folder, verified: mutable))

        for name in try FileManager.default.contentsOfDirectory(atPath: overlay.folder.path)
            where ["index.json", "ledger.json", "crawl.json"].contains(name)
        {
            let committed = pending.folder.appending(path: name)
            try? FileManager.default.removeItem(at: committed)
            try FileManager.default.copyItem(at: overlay.folder.appending(path: name), to: committed)
        }
        let retried = try fixture.recover(previous: pending.folder, at: fixture.nextDate)
        XCTAssertEqual(retried.index, overlay.index)
        XCTAssertEqual(retried.plan.releases.map(\.commit), [update.sha])

        let recovered = try fixture.recover(previous: pending.folder, verified: fixture.verification(pending.proofs))
        XCTAssertTrue(recovered.index.packages.isEmpty)
        XCTAssertEqual(recovered.index.removed, removal)
    }
}
