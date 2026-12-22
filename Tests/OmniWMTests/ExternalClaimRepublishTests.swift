// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMExternalClaims
import XCTest

extension ClaimSessionTests {
    func testRepublishingWithdrawnGenerationRequiresFreshRevisionAndRecreatesReceipt() async throws {
        let root = makeRoot()
        let paths = ClaimPaths(root: root)
        let session = try await ClaimSession.open(root: root) { _ in }
        let producer = UUID()
        let generation: UInt64 = 1
        let process = try currentProcess()
        let claim = document(session: session.id, producer: producer, process: process, generation: generation)
        let decisions = [ClaimDecision(producerID: producer, generation: generation, skipped: [])]
        let receipt = paths.acknowledgement(producer)

        try publish(claim, producer: producer, root: root)
        let initial = await session.reconcile()
        let first = await session.acknowledge(decisions, revision: initial.revision)
        XCTAssertEqual(first.publishedCount, decisions.count)
        XCTAssertEqual(try json(receipt)["generation"] as? UInt64, generation)

        try FileManager.default.removeItem(atPath: paths.claims + "/" + producer.uuidString + ".json")
        let withdrawn = await session.reconcile()
        XCTAssertTrue(withdrawn.producers.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: receipt))

        try publish(claim, producer: producer, root: root)
        let restored = await session.reconcile()
        XCTAssertEqual(restored.producers, initial.producers)
        XCTAssertGreaterThan(restored.revision, withdrawn.revision)
        let stale = await session.acknowledge(decisions, revision: initial.revision)
        XCTAssertEqual(stale.publishedCount, 0)
        XCTAssertFalse(stale.needsRetry)
        XCTAssertFalse(FileManager.default.fileExists(atPath: receipt))
        let fresh = await session.acknowledge(decisions, revision: restored.revision)
        XCTAssertEqual(fresh.publishedCount, decisions.count)
        let recreated = try json(receipt)
        XCTAssertEqual(recreated["state"] as? String, ClaimWire.appliedState)
        XCTAssertEqual(recreated["producerID"] as? String, producer.uuidString)
        XCTAssertEqual(recreated["generation"] as? UInt64, generation)
        await session.close()
    }

    func testRejectsInvalidClaimVariantsAndAcceptsUnknownFields() async throws {
        let root = makeRoot()
        let session = try await ClaimSession.open(root: root) { _ in }
        let producer = UUID()
        let generation: UInt64 = 1
        let process = try currentProcess()
        let valid = document(session: session.id, producer: producer, process: process, generation: generation)
        XCTAssertNotNil(valid["futureField"])
        let truncated = try JSONSerialization.data(withJSONObject: valid).dropLast()
        XCTAssertNil(ClaimWire.claims(from: truncated, producerID: producer, session: session.id))

        var unsupported = valid
        unsupported["version"] = ClaimWire.version + 1
        var unnumbered = valid
        unnumbered["generation"] = 0
        for (claim, filename) in [(unsupported, producer), (unnumbered, producer), (valid, UUID())] {
            try publish(claim, producer: filename, root: root)
            let rejected = await session.reconcile()
            XCTAssertTrue(rejected.producers.isEmpty)
        }

        try publish(valid, producer: producer, root: root)
        let accepted = await session.reconcile()
        XCTAssertEqual(accepted.producers.map(\.producerID), [producer])
        XCTAssertEqual(accepted.producers.first?.generation, generation)
        await session.close()
    }
}
