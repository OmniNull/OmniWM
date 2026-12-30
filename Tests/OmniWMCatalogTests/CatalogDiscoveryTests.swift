// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
@testable import OmniWMCatalogTool
import XCTest

@MainActor
final class CatalogDiscoveryTests: XCTestCase {
    private typealias Fixture = CatalogDiscoveryFixture

    func testIntroducesAReleaseAndReusesAnUnchangedHeadCheck() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = fixture.primary
        let first = Fixture.Revision("a", version: fixture.current)
        try fixture.list([repository])
        try fixture.head(first, for: repository)

        let result = try await fixture.discover()

        let listed = try XCTUnwrap(result.index.packages.first)
        let release = try XCTUnwrap(result.plan.releases.first)
        XCTAssertEqual(result.index.packages.map(\.id), [repository.packageID])
        XCTAssertEqual(result.plan.releases.map(\.id), [repository.packageID])
        XCTAssertEqual(listed.commit, first.sha)
        XCTAssertEqual(release.commit, first.sha)
        XCTAssertNil(release.draftID)
        XCTAssertEqual(release.url, listed.asset.url)
        XCTAssertEqual(release.sha256, listed.asset.sha256)
        XCTAssertEqual(release.size, listed.asset.size)
        XCTAssertEqual(try result.payload(for: listed).version, first.version)
        XCTAssertEqual(fixture.requestPaths.filter { $0.hasPrefix(repository.apiPath) }, [
            repository.headPath, repository.treePath(first)
        ])

        fixture.clearRequests()
        let unchanged = try await fixture.discover(previous: result.folder, at: fixture.nextDate)

        XCTAssertEqual(unchanged.index.packages, result.index.packages)
        XCTAssertTrue(unchanged.plan.releases.isEmpty)
        XCTAssertEqual(fixture.requestPaths, [
            Fixture.searchPath, repository.headPath, Fixture.stylePath, Fixture.sponsorsPath(fixture.publisher)
        ])
    }

    func testChecksChangedHeadsAndKeepsPublishedBytesForTheSameOrLowerVersion() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = fixture.primary
        let first = Fixture.Revision("a", version: fixture.current)
        let same = Fixture.Revision("b", version: fixture.current, code: "return { changed = true }")
        let lower = Fixture.Revision("c", version: fixture.lower)
        try fixture.list([repository])
        try fixture.head(first, for: repository)
        let published = try await fixture.discover()
        var previous = published.folder

        for revision in [same, lower] {
            try fixture.head(revision, for: repository)
            fixture.clearRequests()
            let result = try await fixture.discover(previous: previous)

            XCTAssertTrue(fixture.requestPaths.contains(repository.treePath(revision)))
            XCTAssertEqual(result.index.packages, published.index.packages)
            XCTAssertTrue(result.plan.releases.isEmpty)
            previous = result.folder
        }
    }

    func testFailingCommitDoesNotBurnAHigherVersion() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = fixture.primary
        let first = Fixture.Revision("a", version: fixture.current)
        let failing = Fixture.Revision("b", version: fixture.higher, code: "return function(")
        let passing = Fixture.Revision("c", version: fixture.higher, code: "error('compile without evaluating')")
        try fixture.list([repository])
        try fixture.head(first, for: repository)
        let published = try await fixture.discover()
        try fixture.head(failing, for: repository)

        let invalid = try await fixture.discover(previous: published.folder)

        XCTAssertEqual(invalid.index.packages, published.index.packages)
        XCTAssertTrue(invalid.plan.releases.isEmpty)
        let reason = try XCTUnwrap(invalid.index.skipped.first?.reason)
        XCTAssertTrue(reason.contains(CatalogManifest.widgetCode), reason)
        XCTAssertTrue(try invalid.summary().contains(repository.name))

        try fixture.head(passing, for: repository)
        let valid = try await fixture.discover(previous: invalid.folder, at: fixture.nextDate)

        let listed = try XCTUnwrap(valid.index.packages.first)
        let earlier = try XCTUnwrap(published.index.packages.first)
        XCTAssertEqual(listed.version, passing.version)
        XCTAssertEqual(listed.commit, passing.sha)
        XCTAssertEqual(listed.firstListedAt, earlier.firstListedAt)
        XCTAssertEqual(valid.plan.releases.map(\.commit), [passing.sha])
        XCTAssertEqual(
            try valid.payload(for: listed).files.first { $0.path == CatalogManifest.widgetCode }?.data,
            Data(passing.code.utf8)
        )
    }

    func testTransientSourceFailureKeepsAListingAndRetriesTheSameHead() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = fixture.primary
        let first = Fixture.Revision("a", version: fixture.current)
        let update = Fixture.Revision("b", version: fixture.higher)
        try fixture.list([repository])
        try fixture.head(first, for: repository)
        let published = try await fixture.discover()
        try fixture.head(update, for: repository)
        fixture.fail(repository.treePath(update), status: Fixture.unavailableStatus)

        let interrupted = try await fixture.discover(previous: published.folder)

        XCTAssertEqual(interrupted.index.packages, published.index.packages)
        XCTAssertTrue(interrupted.plan.releases.isEmpty)
        XCTAssertTrue(try interrupted.summary().contains(repository.name))

        try fixture.head(update, for: repository)
        fixture.clearRequests()
        let retried = try await fixture.discover(previous: interrupted.folder, at: fixture.nextDate)

        XCTAssertTrue(fixture.requestPaths.contains(repository.treePath(update)))
        XCTAssertEqual(retried.plan.releases.map(\.commit), [update.sha])
        XCTAssertEqual(retried.index.packages.map(\.version), [update.version])
    }

    func testDoesNotCheckArchivedOrBlockedRepositoryHeads() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let archived = Fixture.Repository(id: 2, name: "archive/clock", archived: true)
        let owner = Fixture.Repository(id: 3, name: "owner-blocked/clock")
        let repository = Fixture.Repository(id: 4, name: "other/repository-blocked")
        let package = Fixture.Repository(id: 5, name: "other/package-blocked")
        let eligible = fixture.primary
        let first = Fixture.Revision("a", version: fixture.current)
        try fixture.list([archived, owner, repository, eligible, package])
        try fixture.head(first, for: eligible)
        try fixture.head(first, for: package)
        let ownerName = try XCTUnwrap(owner.name.split(separator: "/").first)
        try fixture.setBlocklist("""
        return {
          { id = "\(ownerName)", scope = "owner", reason = "Owner removal", critical = false },
          { id = "\(repository.name)", scope = "repository", reason = "Repository removal", critical = false },
          { id = "\(package.packageID)", reason = "Package removal", critical = false },
        }
        """)

        let result = try await fixture.discover()

        XCTAssertEqual(result.index.packages.map(\.id), [eligible.packageID])
        for skipped in [archived, owner, repository] {
            XCTAssertFalse(fixture.requestPaths.contains { $0.hasPrefix(skipped.apiPath) }, skipped.name)
        }
        XCTAssertTrue(fixture.requestPaths.contains(eligible.headPath))
        XCTAssertFalse(fixture.requestPaths.contains { $0.hasPrefix("/\(package.name)/\(first.sha)/") })
        XCTAssertEqual(result.index.removed.map(\.id), [package.packageID])
    }

    func testOwnerRuleIncludesDelistedPackagesWhenSearchIsIncomplete() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let active = fixture.primary
        let delisted = Fixture.Repository(id: 2, name: "\(fixture.publisher)/gone")
        let first = Fixture.Revision("a", version: fixture.current)
        try fixture.list([active, delisted])
        try fixture.head(first, for: active)
        try fixture.head(first, for: delisted)
        let both = try await fixture.discover()
        try fixture.list([active])
        let one = try await fixture.discover(previous: both.folder)
        XCTAssertEqual(one.index.packages.map(\.id), [active.packageID])

        let reason = "Publisher removal"
        try fixture.setBlocklist("""
        return { { id = "\(fixture.publisher)", scope = "owner", reason = "\(reason)", critical = true } }
        """)
        fixture.throttle(Fixture.searchPath, resource: Fixture.searchResource)
        fixture.clearRequests()
        let blocked = try await fixture.discover(previous: one.folder)

        XCTAssertEqual(fixture.requestPaths, [Fixture.searchPath])
        XCTAssertTrue(blocked.index.packages.isEmpty)
        XCTAssertTrue(blocked.plan.releases.isEmpty)
        XCTAssertEqual(blocked.index.removed, [active.packageID, delisted.packageID].sorted().map {
            CatalogRemoval(id: $0, reason: reason, critical: true)
        })
    }

    func testRateLimitedRunResumesWithoutRepeatingCompletedSearchAndRepositoryChecks() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let checked = fixture.primary
        let waiting = Fixture.Repository(id: 2, name: "\(fixture.publisher)/waiting")
        let first = Fixture.Revision("a", version: fixture.current)
        try fixture.list([checked, waiting])
        try fixture.head(first, for: checked)
        try fixture.head(first, for: waiting)
        let published = try await fixture.discover()

        let update = Fixture.Revision("b", version: fixture.higher)
        try fixture.head(update, for: waiting)
        fixture.throttle(waiting.headPath, resource: Fixture.coreResource)
        fixture.clearRequests()
        let partial = try await fixture.discover(previous: published.folder)

        XCTAssertEqual(fixture.requestPaths, [Fixture.searchPath, checked.headPath, waiting.headPath])
        XCTAssertEqual(partial.index, published.index)
        XCTAssertTrue(partial.plan.releases.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: partial.folder.appending(path: "crawl.json").path))

        try fixture.head(update, for: waiting)
        fixture.clearRequests()
        let resumed = try await fixture.discover(previous: partial.folder, at: fixture.nextDate)

        XCTAssertEqual(fixture.requestPaths.first, waiting.headPath)
        XCTAssertFalse(fixture.requestPaths.contains(Fixture.searchPath))
        XCTAssertFalse(fixture.requestPaths.contains(checked.headPath))
        XCTAssertEqual(resumed.index.packages.map(\.version), [fixture.current, update.version])
        XCTAssertEqual(resumed.plan.releases.map(\.id), [waiting.packageID])
    }
}

extension CatalogDiscoveryTests {
    func testAPartialReleaseDoesNotSetFirstListedAtUntilThePackageIsListed() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let checked = fixture.primary
        let waiting = Fixture.Repository(id: checked.id + 1, name: "\(fixture.publisher)/waiting")
        let first = Fixture.Revision("a", version: fixture.current)
        try fixture.list([checked, waiting])
        try fixture.head(first, for: checked)
        try fixture.head(first, for: waiting)
        fixture.throttle(waiting.headPath, resource: Fixture.coreResource)

        let partial = try await fixture.discover()

        XCTAssertTrue(partial.index.packages.isEmpty)
        XCTAssertEqual(partial.plan.releases.map(\.id), [checked.packageID])
        let partialPending = try fixture.pending(partial)
        let partialProof = try fixture.verification(partialPending.proofs)
        let checkpoint = try fixture.recover(previous: partialPending.folder, verified: partialProof)
        XCTAssertTrue(checkpoint.index.packages.isEmpty)

        try fixture.head(first, for: waiting)
        let resumed = try await fixture.discover(previous: checkpoint.folder, at: fixture.nextDate)
        XCTAssertEqual(resumed.plan.releases.map(\.id), [waiting.packageID])
        let pending = try fixture.pending(resumed, after: checkpoint.folder)
        let proofs = try fixture.verification(pending.proofs)
        let final = try fixture.recover(previous: pending.folder, verified: proofs, at: fixture.nextDate)

        XCTAssertEqual(final.index.packages.map(\.id), [checked.packageID, waiting.packageID])
        XCTAssertEqual(final.index.packages.map(\.firstListedAt), Array(repeating: fixture.nextDate, count: 2))
    }

    func testAnInterruptedPublicationRecoversTheSameBytesAfterSourceHeadChanges() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = fixture.primary
        let first = Fixture.Revision("a", version: fixture.current)
        let update = Fixture.Revision("b", version: fixture.higher)
        let later = Fixture.Revision("c", version: update.version, code: "return { different = true }")
        try fixture.list([repository])
        try fixture.head(first, for: repository)
        let published = try await fixture.discover()
        try fixture.head(update, for: repository)
        let proposed = try await fixture.discover(previous: published.folder)
        let pending = try fixture.pending(proposed, after: published.folder)

        try fixture.head(later, for: repository)
        fixture.clearRequests()
        let withheld = try await fixture.discover(previous: pending.folder)

        XCTAssertTrue(fixture.requestPaths.isEmpty)
        XCTAssertEqual(withheld.index.packages, published.index.packages)
        XCTAssertEqual(withheld.plan.releases.map(\.commit), [update.sha])

        let verified = try fixture.verification(pending.proofs)
        let recovered = try fixture.recover(previous: pending.folder, verified: verified)
        XCTAssertEqual(recovered.index.packages, proposed.index.packages)
        XCTAssertEqual(recovered.index.packages.map(\.commit), [update.sha])
        XCTAssertTrue(fixture.requestPaths.isEmpty)

        let next = try await fixture.discover(previous: recovered.folder)
        XCTAssertEqual(next.index.packages, recovered.index.packages)
        XCTAssertTrue(next.plan.releases.isEmpty)
    }

    func testRecoveryRequiresExactImmutableProofAndAppliesTheCurrentBlocklist() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = fixture.primary
        let first = Fixture.Revision("a", version: fixture.current)
        try fixture.list([repository])
        try fixture.head(first, for: repository)
        let proposed = try await fixture.discover()
        let pending = try fixture.pending(proposed)
        let release = try XCTUnwrap(proposed.plan.releases.first)
        let mutable = CatalogReleaseProof(
            tag: release.tag, draftID: fixture.draftID, size: release.size, sha256: release.sha256, immutable: false
        )
        let proofless = try fixture.recover(previous: pending.folder)
        XCTAssertTrue(proofless.index.packages.isEmpty)
        XCTAssertEqual(proofless.plan.releases.map(\.commit), [first.sha])
        let unverified = try fixture.verification([mutable])
        XCTAssertThrowsError(try fixture.recover(previous: pending.folder, verified: unverified))
        let wrongHash = CatalogReleaseProof(
            tag: release.tag, draftID: fixture.draftID, size: release.size,
            sha256: CatalogVerification.sha256(Data()), immutable: true
        )
        let wrongBytes = try fixture.verification([wrongHash])
        XCTAssertThrowsError(try fixture.recover(previous: pending.folder, verified: wrongBytes))

        let reason = "Removed after the draft"
        try fixture.setBlocklist("""
        return { { id = "\(repository.name)", scope = "repository", reason = "\(reason)", critical = true } }
        """)
        let verified = try fixture.verification(pending.proofs)
        let recovered = try fixture.recover(previous: pending.folder, verified: verified)

        XCTAssertTrue(recovered.index.packages.isEmpty)
        XCTAssertEqual(
            recovered.index.removed,
            [CatalogRemoval(id: repository.packageID, reason: reason, critical: true)]
        )

        try fixture.setBlocklist("return {}")
        let relisted = try await fixture.discover(previous: recovered.folder)
        XCTAssertEqual(relisted.index.packages, proposed.index.packages)
        XCTAssertTrue(relisted.plan.releases.isEmpty)
    }
}
