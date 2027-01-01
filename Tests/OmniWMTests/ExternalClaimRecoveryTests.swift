// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
@testable import OmniWM
import OmniWMExternalClaims
import XCTest

extension ClaimSessionTests {
    func testConflictingReservationsDoNotReplaceTheLastAcceptedGeneration() async throws {
        let root = makeRoot()
        let session = try await ClaimSession.open(root: root) { _ in }
        let producer = UUID()
        let process = try currentProcess()
        let token = UUID().uuidString
        let display: [String: Any] = [
            "token": token, "vendorID": 1, "productID": 2, "serialNumber": 3, "name": "Virtual screen"
        ]
        let owner: [String: Any] = ["token": UUID().uuidString, "ownerPID": process.pid]
        var first = document(session: session.id, producer: producer, process: process, generation: 1)
        first["displayReservations"] = [display, display]
        first["windowOwnerReservations"] = [owner, owner]
        try publish(first, producer: producer, root: root)
        let accepted = await session.reconcile()
        let claims = try XCTUnwrap(accepted.producers.first)
        XCTAssertEqual(claims.displayReservations.map(\.token), [token])
        XCTAssertEqual(claims.ownerReservations.map(\.ownerPID), [process.pid])

        var next = first
        next["generation"] = claims.generation + 1
        var changedDisplay = display
        changedDisplay["name"] = "Another screen"
        next["displayReservations"] = [display, changedDisplay]
        try publish(next, producer: producer, root: root)
        let afterDisplayConflict = await session.reconcile()
        XCTAssertEqual(afterDisplayConflict, accepted)

        var changedOwner = owner
        changedOwner["ownerPID"] = process.pid + 1
        next["displayReservations"] = [display]
        next["windowOwnerReservations"] = [owner, changedOwner]
        try publish(next, producer: producer, root: root)
        let afterOwnerConflict = await session.reconcile()
        XCTAssertEqual(afterOwnerConflict, accepted)

        changedOwner["token"] = UUID().uuidString
        next["windowOwnerReservations"] = [owner, changedOwner]
        try publish(next, producer: producer, root: root)
        let corrected = await session.reconcile()
        XCTAssertEqual(corrected.producers.first?.generation, claims.generation + 1)
        XCTAssertEqual(corrected.producers.first?.ownerReservations.map(\.ownerPID), [process.pid, process.pid + 1])
        await session.close()
    }

    @MainActor
    private final class RetryGate {
        let signal = AsyncStream.makeStream(of: Void.self)
        var delays: [Duration] = []

        func wait(_ duration: Duration) async {
            delays.append(duration)
            var iterator = signal.stream.makeAsyncIterator()
            _ = await iterator.next()
        }
    }

    @MainActor
    private struct FailedReceipt {
        let runtime: ExternalClaims
        let session: ClaimSession
        let root: URL
        let producer: UUID
        let generation: UInt64
        let gate: RetryGate
        let retry: Task<Void, Never>

        var path: String {
            ClaimPaths(root: root).acknowledgement(producer)
        }

        func resume() async {
            gate.signal.continuation.finish()
            await retry.value
            XCTAssertNil(runtime.receiptRetry)
        }
    }

    @MainActor
    private func withFailedReceipt(_ check: (FailedReceipt) async throws -> Void) async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let root = makeRoot()
        let session = try await ClaimSession.open(root: root) { _ in }
        let gate = RetryGate()
        let started = expectation(description: "Waiting to republish a failed receipt")
        var platform = ClaimPlatform()
        platform.wait = { duration in
            if gate.delays.isEmpty { started.fulfill() }
            await gate.wait(duration)
        }
        let runtime = ExternalClaims(controller: fixture.controller, platform: platform)
        runtime.session = session
        let blocked = UUID()
        let sibling = UUID()
        let paths = ClaimPaths(root: root)
        let generation: UInt64 = 1
        for producer in [blocked, sibling] {
            try publish(
                document(session: session.id, producer: producer, process: currentProcess(), generation: generation),
                producer: producer, root: root
            )
        }
        try FileManager.default.createDirectory(
            atPath: paths.acknowledgement(blocked), withIntermediateDirectories: false
        )
        runtime.receive(await session.reconcile())
        await runtime.scheduled?.value
        await fulfillment(of: [started], timeout: failureBound)
        let retry = try XCTUnwrap(runtime.receiptRetry)
        XCTAssertNotNil(fixture.controller.externalClaimsStatus)
        let siblingPath = paths.acknowledgement(sibling)
        let siblingID = try FileManager.default.attributesOfItem(atPath: siblingPath)[.systemFileNumber] as? NSNumber
        XCTAssertNotNil(siblingID)
        try await check(FailedReceipt(
            runtime: runtime, session: session, root: root, producer: blocked, generation: generation,
            gate: gate, retry: retry
        ))
        if !runtime.stopping {
            let currentID = try FileManager.default
                .attributesOfItem(atPath: siblingPath)[.systemFileNumber] as? NSNumber
            XCTAssertEqual(currentID, siblingID)
            await runtime.stop()
        }
    }

    @MainActor
    func testReceiptRecoversAtSameGenerationWithoutAnotherPublication() async throws {
        try await withFailedReceipt { failed in
            XCTAssertEqual(rmdir(failed.path), 0)
            await failed.resume()
            let ack = try json(failed.path)
            XCTAssertEqual(ack["generation"] as? UInt64, failed.generation)
            XCTAssertEqual(ack["session"] as? String, failed.session.id.uuidString)
            XCTAssertEqual(ack["producerID"] as? String, failed.producer.uuidString)
            XCTAssertEqual(ack["state"] as? String, ClaimWire.appliedState)
            XCTAssertEqual(failed.gate.delays, Array(ExternalClaims.receiptRetryDelays.prefix(1)))
            XCTAssertNil(failed.runtime.controller?.externalClaimsStatus)
        }
    }

    @MainActor
    func testSupersededReceiptCannotBePublishedEvenBeforeNewSnapshotDelivery() async throws {
        try await withFailedReceipt { failed in
            let next = failed.generation + 1
            try publish(
                document(
                    session: failed.session.id, producer: failed.producer, process: currentProcess(), generation: next
                ),
                producer: failed.producer, root: failed.root
            )
            let updated = await failed.session.reconcile()
            XCTAssertEqual(rmdir(failed.path), 0)
            await failed.resume()
            XCTAssertFalse(FileManager.default.fileExists(atPath: failed.path))
            failed.runtime.receive(updated)
            await failed.runtime.scheduled?.value
            XCTAssertEqual(try json(failed.path)["generation"] as? UInt64, next)
        }
    }

    @MainActor
    func testWithdrawalCancelsTheReceiptRetry() async throws {
        try await withFailedReceipt { failed in
            let directory = ClaimPaths(root: failed.root).claims
            XCTAssertEqual(unlink(directory + "/" + failed.producer.uuidString + ".json"), 0)
            failed.runtime.receive(await failed.session.reconcile())
            XCTAssertTrue(failed.retry.isCancelled)
            XCTAssertEqual(rmdir(failed.path), 0)
            await failed.resume()
            await failed.runtime.scheduled?.value
            XCTAssertFalse(FileManager.default.fileExists(atPath: failed.path))
            XCTAssertNil(failed.runtime.controller?.externalClaimsStatus)
        }
    }

    @MainActor
    func testStoppingCancelsTheReceiptRetry() async throws {
        try await withFailedReceipt { failed in
            await failed.runtime.stop()
            XCTAssertTrue(failed.retry.isCancelled)
            XCTAssertEqual(rmdir(failed.path), 0)
            await failed.resume()
            XCTAssertFalse(FileManager.default.fileExists(atPath: failed.path))
        }
    }

    @MainActor
    func testPermanentReceiptFailureExhaustsBackoffAndKeepsFailureVisible() async throws {
        try await withFailedReceipt { failed in
            await failed.resume()
            XCTAssertEqual(failed.gate.delays, ExternalClaims.receiptRetryDelays)
            XCTAssertNotNil(failed.runtime.controller?.externalClaimsStatus)
            XCTAssertEqual(rmdir(failed.path), 0)
            XCTAssertFalse(FileManager.default.fileExists(atPath: failed.path))
        }
    }
}
