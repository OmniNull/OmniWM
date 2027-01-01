// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
@testable import OmniWM
import OmniWMExternalClaims
import XCTest

@MainActor
private final class SnapshotLog {
    var snapshots: [ClaimSnapshot] = []
}

final class ClaimSessionTests: XCTestCase {
    let failureBound: TimeInterval = 30
    private let directoryMode: mode_t = 0o700
    private let fileMode: mode_t = 0o600
    private let permissionMask: mode_t = 0o777

    func makeRoot() -> URL {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        return base.appendingPathComponent("external-claims")
    }

    func currentProcess() throws -> ClaimProcess {
        try XCTUnwrap(ClaimProcess(livePID: getpid()))
    }

    func document(
        session: UUID,
        producer: UUID,
        process: ClaimProcess,
        generation: UInt64,
        windows: [[String: Int64]] = [],
        protocolName: String = ClaimWire.protocolName
    ) -> [String: Any] {
        let start: [String: UInt64] = ["seconds": process.startSeconds, "microseconds": process.startMicroseconds]
        let identity: [String: Any] = ["id": producer.uuidString, "pid": process.pid, "startTime": start]
        return [
            "protocol": protocolName,
            "version": ClaimWire.version,
            "session": session.uuidString,
            "producer": identity,
            "generation": generation,
            "windows": windows,
            "futureField": true
        ]
    }

    func publish(_ document: [String: Any], producer: UUID, root: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: document)
        let directory = ClaimPaths(root: root).claims
        let temporary = directory + "/." + producer.uuidString + "." + UUID().uuidString
        XCTAssertTrue(
            FileManager.default.createFile(
                atPath: temporary,
                contents: data,
                attributes: [.posixPermissions: NSNumber(value: fileMode)]
            )
        )
        XCTAssertEqual(rename(temporary, directory + "/" + producer.uuidString + ".json"), 0)
    }

    private func mode(_ path: String) -> mode_t? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return info.st_mode & permissionMask
    }

    func json(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testCapabilityUsesExactContractAndModes() async throws {
        let root = makeRoot()
        let paths = ClaimPaths(root: root)
        let session = try await ClaimSession.open(root: root) { _ in }
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.capability))
        try await session.advertise(windowOwnerReservations: false)

        let capability = try json(paths.capability)
        XCTAssertEqual(capability["protocol"] as? String, ClaimWire.protocolName)
        XCTAssertEqual(capability["versions"] as? [Int], [ClaimWire.version])
        XCTAssertEqual(capability["session"] as? String, session.id.uuidString)
        XCTAssertEqual(capability["claimsDirectory"] as? String, ClaimWire.claimsDirectory)
        XCTAssertEqual(capability["windowOwnerReservations"] as? Bool, false)
        XCTAssertEqual(mode(paths.capability), fileMode)
        let versionDirectory = (paths.claims as NSString).deletingLastPathComponent
        for directory in [paths.root, versionDirectory, paths.claims, paths.acknowledgements] {
            XCTAssertEqual(mode(directory), directoryMode)
        }

        await session.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.capability))
    }

    private func verifyReceipt(
        _ paths: ClaimPaths, producer: UUID, session: UUID, generation: UInt64, process: ClaimProcess
    ) throws {
        let acknowledgement = try json(paths.acknowledgement(producer))
        XCTAssertEqual(acknowledgement["state"] as? String, ClaimWire.appliedState)
        XCTAssertEqual(acknowledgement["session"] as? String, session.uuidString)
        XCTAssertEqual(acknowledgement["producerID"] as? String, producer.uuidString)
        XCTAssertEqual(acknowledgement["generation"] as? UInt64, generation)
        let skipped = try XCTUnwrap((acknowledgement["skipped"] as? [[String: Any]])?.first)
        XCTAssertEqual(skipped["kind"] as? String, "window")
        XCTAssertEqual(skipped["id"] as? UInt32, UInt32(Int32.max))
        XCTAssertEqual(skipped["ownerPID"] as? Int32, process.pid)
        XCTAssertEqual(mode(paths.acknowledgement(producer)), fileMode)
    }

    func testAcceptsNewerGenerationsAndGatesAcknowledgements() async throws {
        let root = makeRoot()
        let paths = ClaimPaths(root: root)
        let session = try await ClaimSession.open(root: root) { _ in }
        try await session.advertise(windowOwnerReservations: true)
        let producer = UUID()
        let process = try currentProcess()
        let window: [String: Int64] = ["id": Int64(Int32.max), "ownerPID": Int64(process.pid)]
        let first: UInt64 = 1
        let second = first + 1

        try publish(
            document(session: session.id, producer: producer, process: process, generation: first, windows: [window]),
            producer: producer,
            root: root
        )
        let accepted = await session.reconcile()
        XCTAssertEqual(accepted.producers.map(\.producerID), [producer])
        XCTAssertEqual(accepted.producers.first?.generation, first)
        XCTAssertEqual(
            accepted.producers.first?.windows,
            [ClaimedWindow(id: UInt32(Int32.max), ownerPID: process.pid)]
        )

        let skip = ClaimSkip(.window(id: UInt32(Int32.max), ownerPID: process.pid), reason: "windowNotPresent")
        let decision = ClaimDecision(producerID: producer, generation: first, skipped: [skip])
        let decisions = [decision]
        let early = await session.acknowledge(decisions, revision: accepted.revision - 1)
        XCTAssertEqual(early.publishedCount, 0)
        XCTAssertFalse(early.needsRetry)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.acknowledgement(producer)))

        let published = await session.acknowledge(decisions, revision: accepted.revision)
        XCTAssertEqual(published.publishedCount, decisions.count)
        XCTAssertFalse(published.needsRetry)
        try verifyReceipt(paths, producer: producer, session: session.id, generation: first, process: process)

        try publish(
            document(session: session.id, producer: producer, process: process, generation: second),
            producer: producer,
            root: root
        )
        let replaced = await session.reconcile()
        XCTAssertEqual(replaced.producers.first?.generation, second)
        XCTAssertEqual(replaced.revision, accepted.revision + 1)
        let stale = await session.acknowledge(decisions, revision: replaced.revision)
        XCTAssertEqual(stale.publishedCount, 0)
        XCTAssertFalse(stale.needsRetry)

        try publish(
            document(session: session.id, producer: producer, process: process, generation: first),
            producer: producer,
            root: root
        )
        let unchanged = await session.reconcile()
        XCTAssertEqual(unchanged, replaced)

        await session.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.acknowledgement(producer)))
    }

    func testRejectsInvalidDocumentsAndKeepsLastValid() async throws {
        let root = makeRoot()
        let session = try await ClaimSession.open(root: root) { _ in }
        let producer = UUID()
        let process = try currentProcess()
        let outOfRange: [String: Int64] = ["id": Int64(Int32.max) + 1, "ownerPID": Int64(process.pid)]
        let first: UInt64 = 1

        try publish(
            document(session: UUID(), producer: producer, process: process, generation: first),
            producer: producer,
            root: root
        )
        let staleSession = await session.reconcile()
        XCTAssertEqual(staleSession.producers, [])

        try publish(
            document(session: session.id, producer: producer, process: process, generation: first),
            producer: producer,
            root: root
        )
        let accepted = await session.reconcile()
        XCTAssertEqual(accepted.producers.map(\.generation), [first])

        try publish(
            document(
                session: session.id,
                producer: producer,
                process: process,
                generation: first + 1,
                windows: [outOfRange]
            ),
            producer: producer,
            root: root
        )
        let afterUnsafeWindow = await session.reconcile()
        XCTAssertEqual(afterUnsafeWindow, accepted)

        try publish(
            document(
                session: session.id,
                producer: producer,
                process: process,
                generation: first + 1,
                protocolName: ClaimWire.protocolName + ".next"
            ),
            producer: producer,
            root: root
        )
        let afterUnknownProtocol = await session.reconcile()
        XCTAssertEqual(afterUnknownProtocol, accepted)

        await session.close()
    }

    func testUnavailableClaimsDirectoryDoesNotWithdrawALiveProducer() async throws {
        let root = makeRoot()
        let paths = ClaimPaths(root: root)
        let session = try await ClaimSession.open(root: root) { _ in }
        let producer = UUID()
        try publish(
            document(session: session.id, producer: producer, process: currentProcess(), generation: 1),
            producer: producer, root: root
        )
        let accepted = await session.reconcile()
        XCTAssertEqual(accepted.producers.map(\.producerID), [producer])
        let saved = paths.claims + ".saved"
        try FileManager.default.moveItem(atPath: paths.claims, toPath: saved)
        let unavailable = await session.reconcile()
        XCTAssertEqual(unavailable, accepted)
        try FileManager.default.moveItem(atPath: saved, toPath: paths.claims)
        try FileManager.default.removeItem(atPath: paths.claims + "/" + producer.uuidString + ".json")
        let withdrawn = await session.reconcile()
        XCTAssertTrue(withdrawn.producers.isEmpty)
        XCTAssertEqual(withdrawn.revision, accepted.revision + 1)
        await session.close()
    }

    func testWatcherDeliversPublicationAndDeletion() async throws {
        let root = makeRoot()
        let log = SnapshotLog()
        let appeared = expectation(description: "claim accepted")
        let withdrawn = expectation(description: "claim withdrawn")
        let session = try await ClaimSession.open(root: root) { snapshot in
            log.snapshots.append(snapshot)
            if snapshot.producers.isEmpty {
                withdrawn.fulfill()
            } else {
                appeared.fulfill()
            }
        }
        try await session.advertise(windowOwnerReservations: false)
        let producer = UUID()
        let process = try currentProcess()
        let first: UInt64 = 1

        try publish(
            document(session: session.id, producer: producer, process: process, generation: first),
            producer: producer,
            root: root
        )
        await fulfillment(of: [appeared], timeout: failureBound)
        let delivered = await MainActor.run { log.snapshots.last }
        XCTAssertEqual(delivered?.producers.map(\.producerID), [producer])

        try FileManager.default.removeItem(atPath: ClaimPaths(root: root).claims + "/" + producer.uuidString + ".json")
        await fulfillment(of: [withdrawn], timeout: failureBound)
        let emptied = await MainActor.run { log.snapshots.last }
        XCTAssertEqual(emptied?.producers, [])

        await session.close()
    }

    func testProducerExitWithdrawsClaims() async throws {
        let root = makeRoot()
        let withdrawn = expectation(description: "producer exit withdrew claims")
        let session = try await ClaimSession.open(root: root) { snapshot in
            if snapshot.producers.isEmpty {
                withdrawn.fulfill()
            }
        }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/cat")
        child.standardInput = Pipe()
        child.standardOutput = FileHandle.nullDevice
        try child.run()
        defer {
            if child.isRunning {
                child.terminate()
            }
        }
        let process = try XCTUnwrap(ClaimProcess(livePID: child.processIdentifier))
        let producer = UUID()
        let first: UInt64 = 1

        try publish(
            document(session: session.id, producer: producer, process: process, generation: first),
            producer: producer,
            root: root
        )
        let accepted = await session.reconcile()
        XCTAssertEqual(accepted.producers.map(\.process), [process])

        child.terminate()
        await fulfillment(of: [withdrawn], timeout: failureBound)
        let emptied = await session.reconcile()
        XCTAssertEqual(emptied.producers, [])

        await session.close()
    }

    func testLeaseIsExclusiveAndStaleAdvertisementIsRemovedOnlyWhenUnowned() async throws {
        let root = makeRoot()
        let paths = ClaimPaths(root: root)
        XCTAssertEqual(ClaimSession.removeStaleAdvertisement(root: root), .absent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.root))

        let session = try await ClaimSession.open(root: root) { _ in }
        try await session.advertise(windowOwnerReservations: false)
        XCTAssertEqual(ClaimSession.removeStaleAdvertisement(root: root), .heldByLiveProvider)
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.capability))
        do {
            _ = try await ClaimSession.open(root: root) { _ in }
            XCTFail("a second provider acquired the lease")
        } catch {
            XCTAssertEqual(error as? ClaimSessionError, .providerActive)
        }
        await session.close()

        let abandoned = try ClaimWire.capability(session: UUID(), windowOwnerReservations: false)
        XCTAssertTrue(FileManager.default.createFile(atPath: paths.capability, contents: abandoned))
        XCTAssertEqual(ClaimSession.removeStaleAdvertisement(root: root), .removed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.capability))

        let reopened = try await ClaimSession.open(root: root) { _ in }
        await reopened.close()
    }
}

extension ClaimSessionTests {
    @MainActor
    func testAckWaitsForAnExecutingRaiseWhileSiblingUsesAXWorker() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let first = fixture.window()
        let other = fixture.window(pid: first.token.pid)
        await fixture.admit(first)
        await fixture.admit(other)
        let worker = try await makeWorker(first: first, other: other)
        let entered = expectation(description: "Raise reached the worker")
        let cancelled = expectation(description: "Logical cancellation delivered")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        XCTAssertTrue(worker.enqueueRetryRaise(
            first.axRef, job: RunLoopJob(), awaitingSubmittedFocus: {},
            raiseWindow: { _ in
                entered.fulfill()
                gate.wait()
                return true
            }, completion: { cancelled.fulfill() }
        ))
        await fulfillment(of: [entered], timeout: failureBound)
        let root = makeRoot()
        let runtime = ExternalClaims(controller: fixture.controller, platform: ClaimPlatform(
            screens: { [] }, inventory: { _ in [first.windowId: first.info] },
            settledInventory: { _ in [first.windowId: first.info] }, resolve: { _, _ in first.axRef }
        ))
        let session = try await ClaimSession.open(root: root) { [weak runtime] in runtime?.receive($0) }
        runtime.session = session
        let producer = UUID()
        let generation: UInt64 = 1
        let window = ["id": Int64(first.windowId), "ownerPID": Int64(first.token.pid)]
        try publish(document(
            session: session.id,
            producer: producer,
            process: currentProcess(),
            generation: generation,
            windows: [window]
        ), producer: producer, root: root)
        await fulfillment(of: [cancelled], timeout: failureBound)
        try await verifyWorkerDuringHandoff(fixture, first: first, other: other, worker: worker)
        let path = ClaimPaths(root: root).acknowledgement(producer)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertEqual(runtime.windows.bindings[first.token]?.state, .draining)
        gate.signal()
        await runtime.scheduled?.value
        let ack = try json(path)
        XCTAssertEqual(ack["generation"] as? UInt64, generation)
        XCTAssertEqual(ack["state"] as? String, ClaimWire.appliedState)
        XCTAssertTrue(try XCTUnwrap(ack["skipped"] as? [Any]).isEmpty)
        await runtime.stop()
    }

    @MainActor
    private func makeWorker(
        first: NiriInitialPlacementFixture.Window, other: NiriInitialPlacementFixture.Window
    ) async throws -> AppAXContext {
        let context = try await AppAXContextRegistry.getOrCreate(.current, pid: first.token.pid)
        let worker = try XCTUnwrap(context)
        let bound = expectation(description: "Both AX bindings installed")
        worker
            .bindWindows([first.token.windowId: first.axRef, other.token.windowId: other.axRef]) { _ in
                bound.fulfill()
            }
        await fulfillment(of: [bound], timeout: failureBound)
        return worker
    }

    @MainActor
    private func verifyWorkerDuringHandoff(
        _ fixture: NiriInitialPlacementFixture, first: NiriInitialPlacementFixture.Window,
        other: NiriInitialPlacementFixture.Window, worker: AppAXContext
    ) async throws {
        XCTAssertNil(fixture.manager.entry(for: first.token))
        XCTAssertNotNil(fixture.manager.entry(for: other.token))
        let received = expectation(description: "Sibling still receives frame requests while the raise is held")
        let request = AXFrameApplicationRequest(
            requestId: AXFrameRequestId(other.token.windowId), pid: worker.pid, windowId: other.token.windowId,
            expectedWindow: other.axRef, frame: other.info.frame, currentFrameHint: nil
        )
        worker.setFramesBatch([request]) { results in
            XCTAssertEqual(results.map(\.requestId), [request.requestId])
            XCTAssertTrue(results.first?.didAttemptWrite == true)
            received.fulfill()
        }
        await fulfillment(of: [received], timeout: failureBound)
    }
}
