// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
@testable import OmniWM
import OmniWMExternalClaims
import XCTest

final class ExternalClaimStoreTests: XCTestCase {
    private var rootURL: URL!
    private var paths: ExternalClaimPaths!
    private var store: ExternalClaimStore!

    override func setUp() {
        super.setUp()
        rootURL = FileManager.default.temporaryDirectory
            .appending(path: "OmniWMExternalClaimStoreTests/\(UUID().uuidString)/external-claims")
        paths = ExternalClaimPaths(rootDirectory: rootURL)
        store = ExternalClaimStore(paths: paths)
    }

    override func tearDown() {
        store = nil
        paths = nil
        if let rootURL {
            try? FileManager.default.removeItem(at: rootURL)
        }
        super.tearDown()
    }

    private func identity(id: UUID = UUID(), name: String? = nil) throws -> ExternalClaimProducerIdentity {
        let pid = getpid()
        return ExternalClaimProducerIdentity(
            id: id,
            pid: pid,
            startTime: try XCTUnwrap(ExternalClaimStartTime.current(pid: pid)),
            name: name
        )
    }

    private func document(
        producer: ExternalClaimProducerIdentity,
        session: UUID,
        generation: UInt64 = 1,
        reservations: [ExternalClaimDisplayReservation] = [],
        displays: [ExternalClaimDisplay] = [],
        windows: [ExternalClaimWindow] = []
    ) -> ExternalClaimDocument {
        ExternalClaimDocument(
            session: session,
            producer: producer,
            generation: generation,
            displayReservations: reservations,
            displays: displays,
            windows: windows
        )
    }

    private func publish(_ document: ExternalClaimDocument, to root: URL? = nil) throws {
        let directory = (root.map(ExternalClaimPaths.init(rootDirectory:)) ?? paths).claimsDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(document).write(
            to: directory.appending(path: "\(document.producer.id.uuidString).json")
        )
        _ = chmod(directory.appending(path: "\(document.producer.id.uuidString).json").path, 0o600)
    }

    func testStartAdvertisesCapabilityAndStopWithdrawsIt() throws {
        let snapshot = try store.start()
        XCTAssertEqual(snapshot, .empty)
        let session = try XCTUnwrap(store.currentSession)
        let capability = try ExternalClaimCapability.decode(from: Data(contentsOf: paths.capability))
        XCTAssertTrue(capability.supportsCurrentVersion)
        XCTAssertEqual(capability.session, session)

        let stopped = store.stop()
        XCTAssertEqual(stopped, .empty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.capability.path))
        XCTAssertFalse(store.isActive)
    }

    func testAcceptsValidProducerAndUnionsSimultaneousProducers() throws {
        _ = try store.start()
        let session = try XCTUnwrap(store.currentSession)
        let first = try identity(name: "First")
        let second = try identity(name: "Second")
        let display = ExternalClaimDisplay(id: 42, uuid: UUID())
        try publish(document(producer: first, session: session, displays: [display]))
        try publish(document(producer: second, session: session, displays: [display]))

        let snapshot = store.refreshNow()
        XCTAssertEqual(snapshot.activeProducerCount, 2)
        XCTAssertEqual(snapshot.displays, [display])
        XCTAssertTrue(snapshot.claims(displayID: 42, uuid: display.uuid))
        XCTAssertTrue(snapshot.hasClaim(by: first.id, display: display))
        XCTAssertTrue(snapshot.hasClaim(by: second.id, display: display))

        ExternalClaimFiles.removeFile(paths.claim(producerID: first.id))
        let afterWithdrawal = store.refreshNow()
        XCTAssertEqual(afterWithdrawal.activeProducerCount, 1)
        XCTAssertTrue(afterWithdrawal.claims(displayID: 42, uuid: display.uuid))

        ExternalClaimFiles.removeFile(paths.claim(producerID: second.id))
        let afterAllWithdrawn = store.refreshNow()
        XCTAssertEqual(afterAllWithdrawn.activeProducerCount, 0)
        XCTAssertTrue(afterAllWithdrawn.displays.isEmpty)
    }

    func testRejectsWrongSessionFilenameAndDeadProducer() throws {
        _ = try store.start()
        let session = try XCTUnwrap(store.currentSession)
        let producer = try identity()
        let display = ExternalClaimDisplay(id: 42)

        try publish(document(producer: producer, session: UUID(), displays: [display]))
        XCTAssertEqual(store.refreshNow(), .empty)

        let wrongFilename = paths.claimsDirectory.appending(path: "\(UUID().uuidString).json")
        try JSONEncoder().encode(document(producer: producer, session: session, displays: [display]))
            .write(to: wrongFilename)
        _ = chmod(wrongFilename.path, 0o600)
        ExternalClaimFiles.removeFile(paths.claim(producerID: producer.id))
        XCTAssertEqual(store.refreshNow(), .empty)

        let dead = ExternalClaimProducerIdentity(
            id: UUID(),
            pid: 9_999_999,
            startTime: ExternalClaimStartTime(seconds: 1, microseconds: 2)
        )
        try publish(document(producer: dead, session: session, displays: [display]))
        XCTAssertEqual(store.refreshNow(), .empty)

        let reusedPID = ExternalClaimProducerIdentity(
            id: UUID(),
            pid: producer.pid,
            startTime: ExternalClaimStartTime(
                seconds: producer.startTime.seconds,
                microseconds: producer.startTime.microseconds + 1
            )
        )
        try publish(document(producer: reusedPID, session: session, displays: [display]))
        XCTAssertEqual(store.refreshNow(), .empty)
    }

    func testMalformedReplacementRetainsLastValidDocumentAndMissingFileWithdraws() throws {
        _ = try store.start()
        let session = try XCTUnwrap(store.currentSession)
        let producer = try identity()
        let display = ExternalClaimDisplay(id: 42)
        let claimURL = paths.claim(producerID: producer.id)
        try publish(document(producer: producer, session: session, displays: [display]))
        XCTAssertEqual(store.refreshNow().displays, [display])

        try Data("{".utf8).write(to: claimURL)
        _ = chmod(claimURL.path, 0o600)
        XCTAssertEqual(store.refreshNow().displays, [display])

        let newerUnknownVersion = ExternalClaimDocument(
            session: session,
            producer: producer,
            generation: 2,
            displays: [display],
            version: 99
        )
        try JSONEncoder().encode(newerUnknownVersion).write(to: claimURL)
        _ = chmod(claimURL.path, 0o600)
        XCTAssertEqual(store.refreshNow().displays, [display])
        XCTAssertEqual(store.acceptedGeneration(for: producer.id), 1)

        ExternalClaimFiles.removeFile(claimURL)
        let afterWithdrawal = store.refreshNow()
        XCTAssertEqual(afterWithdrawal.activeProducerCount, 0)
        XCTAssertTrue(afterWithdrawal.displays.isEmpty)
    }

    func testFIFOCandidateDoesNotBlockClaimRefresh() throws {
        _ = try store.start()
        let session = try XCTUnwrap(store.currentSession)
        let producer = try identity()
        try publish(document(
            producer: producer, session: session, displays: [ExternalClaimDisplay(id: 42)]
        ))
        let fifo = paths.claimsDirectory.appending(path: "\(UUID().uuidString).json")
        XCTAssertEqual(mkfifo(fifo.path, mode_t(0o600)), 0)
        defer { _ = unlink(fifo.path) }

        let snapshot = store.refreshNow()
        XCTAssertEqual(snapshot.activeProducerCount, 1)
        XCTAssertEqual(snapshot.displays, [ExternalClaimDisplay(id: 42)])
    }

    func testUnreadableClaimsDirectoryRetainsLiveProducer() throws {
        if geteuid() == 0 { throw MissingTestPrerequisite("Directory read permissions do not stop root") }
        _ = try store.start()
        let session = try XCTUnwrap(store.currentSession)
        let producer = try identity()
        let display = ExternalClaimDisplay(id: 42)
        try publish(document(producer: producer, session: session, displays: [display]))
        XCTAssertEqual(store.refreshNow().displays, [display])

        XCTAssertEqual(chmod(paths.claimsDirectory.path, mode_t(0o300)), 0)
        defer { _ = chmod(paths.claimsDirectory.path, mode_t(0o700)) }
        let retained = store.refreshNow()
        XCTAssertEqual(retained.activeProducerCount, 1)
        XCTAssertEqual(retained.displays, [display])
        XCTAssertEqual(store.acceptedGeneration(for: producer.id), 1)

        _ = chmod(paths.claimsDirectory.path, mode_t(0o700))
        ExternalClaimFiles.removeFile(paths.claim(producerID: producer.id))
        XCTAssertEqual(store.refreshNow().activeProducerCount, 0)
    }

    func testOnlyIncreasingGenerationsReplaceAcceptedState() throws {
        _ = try store.start()
        let session = try XCTUnwrap(store.currentSession)
        let producer = try identity()
        let claimURL = paths.claim(producerID: producer.id)

        try publish(document(
            producer: producer, session: session, generation: 2, displays: [ExternalClaimDisplay(id: 1)]
        ))
        XCTAssertEqual(store.refreshNow().generation(for: producer.id), 2)

        try publish(document(
            producer: producer, session: session, generation: 2, displays: [ExternalClaimDisplay(id: 2)]
        ))
        XCTAssertEqual(store.refreshNow().displays, [ExternalClaimDisplay(id: 1)])

        try publish(document(
            producer: producer, session: session, generation: 1, displays: [ExternalClaimDisplay(id: 3)]
        ))
        XCTAssertEqual(store.refreshNow().displays, [ExternalClaimDisplay(id: 1)])

        try publish(document(
            producer: producer, session: session, generation: 3, displays: [ExternalClaimDisplay(id: 4)]
        ))
        XCTAssertEqual(store.refreshNow().displays, [ExternalClaimDisplay(id: 4)])
        XCTAssertEqual(store.acceptedGeneration(for: producer.id), 3)
        ExternalClaimFiles.removeFile(claimURL)
    }

    func testNoChangeKeepsSnapshotRevisionStable() throws {
        _ = try store.start()
        let session = try XCTUnwrap(store.currentSession)
        let producer = try identity()
        try publish(document(producer: producer, session: session, displays: [ExternalClaimDisplay(id: 1)]))
        let first = store.refreshNow()
        let second = store.refreshNow()
        XCTAssertEqual(first, second)
        XCTAssertEqual(store.snapshot, first)
        XCTAssertGreaterThan(first.revision, 0)
    }

    func testRestartUsesNewSessionAndIgnoresOldProducerFiles() throws {
        _ = try store.start()
        let firstSession = try XCTUnwrap(store.currentSession)
        let producer = try identity()
        try publish(document(
            producer: producer, session: firstSession, generation: 7,
            displays: [ExternalClaimDisplay(id: 1)]
        ))
        XCTAssertEqual(store.refreshNow().activeProducerCount, 1)
        store.stop()

        _ = try store.start()
        let secondSession = try XCTUnwrap(store.currentSession)
        XCTAssertNotEqual(firstSession, secondSession)
        let afterRestart = store.refreshNow()
        XCTAssertEqual(afterRestart.activeProducerCount, 0)
        XCTAssertTrue(afterRestart.displays.isEmpty)
        // The producer's old file is still on disk but carries no authority.
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.claim(producerID: producer.id).path))

        try publish(document(
            producer: producer, session: secondSession, generation: 1,
            displays: [ExternalClaimDisplay(id: 1)]
        ))
        XCTAssertEqual(store.refreshNow().activeProducerCount, 1)
        XCTAssertEqual(store.acceptedGeneration(for: producer.id), 1)
    }

    func testStartClearsOldAcknowledgementsBeforeAdvertisingNewSession() throws {
        let oldSession = UUID()
        let oldProducer = UUID()
        try FileManager.default.createDirectory(at: paths.acknowledgementsDirectory, withIntermediateDirectories: true)
        let oldAck = ExternalClaimAcknowledgement(
            session: oldSession, producerID: oldProducer, generation: 3
        )
        try JSONEncoder().encode(oldAck).write(to: paths.acknowledgement(producerID: oldProducer))

        _ = try store.start()
        let newSession = try XCTUnwrap(store.currentSession)
        XCTAssertNotEqual(newSession, oldSession)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.acknowledgement(producerID: oldProducer).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.capability.path))
    }

    func testAcknowledgementRequiresCurrentAcceptedGenerationAndIsRemovedOnStop() throws {
        _ = try store.start()
        let session = try XCTUnwrap(store.currentSession)
        let producer = try identity()
        try publish(document(producer: producer, session: session, generation: 4))
        _ = store.refreshNow()

        XCTAssertFalse(store.writeAcknowledgement(producerID: producer.id, generation: 3))
        XCTAssertFalse(store.writeAcknowledgement(producerID: UUID(), generation: 4))
        XCTAssertTrue(store.writeAcknowledgement(producerID: producer.id, generation: 4))
        let acknowledged = try JSONDecoder().decode(
            ExternalClaimAcknowledgement.self,
            from: Data(contentsOf: paths.acknowledgement(producerID: producer.id))
        )
        XCTAssertTrue(acknowledged.isCurrent(
            session: session, producerID: producer.id, generation: 4
        ))

        try publish(document(producer: producer, session: session, generation: 5))
        _ = store.refreshNow()
        XCTAssertFalse(store.writeAcknowledgement(producerID: producer.id, generation: 4))
        XCTAssertTrue(store.writeAcknowledgement(producerID: producer.id, generation: 5))

        ExternalClaimFiles.removeFile(paths.claim(producerID: producer.id))
        _ = store.refreshNow()
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.acknowledgement(producerID: producer.id).path))
        try publish(document(producer: producer, session: session, generation: 5))
        _ = store.refreshNow()
        XCTAssertTrue(store.writeAcknowledgement(producerID: producer.id, generation: 5))

        store.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.acknowledgement(producerID: producer.id).path))
    }

    @MainActor
    func testWatcherReportsDirectoryChanges() async throws {
        _ = try store.start()
        let session = try XCTUnwrap(store.currentSession)
        let producer = try identity()
        let changed = expectation(description: "Watcher reports the new claim")
        let watcher = ExternalClaimWatcher(store: store)
        try watcher.start { snapshot in
            if snapshot.activeProducerCount == 1 {
                changed.fulfill()
            }
        }
        defer { watcher.stop() }

        try publish(document(
            producer: producer, session: session,
            displays: [ExternalClaimDisplay(id: 42)]
        ))
        await fulfillment(of: [changed], timeout: failureBound)
        XCTAssertTrue(store.snapshot.claims(displayID: 42, uuid: nil))
    }

    func testDeadProducerLosesClaimsAndReadablePermissionsAreRequired() throws {
        _ = try store.start()
        let session = try XCTUnwrap(store.currentSession)
        let producer = try identity()
        let claimURL = paths.claim(producerID: producer.id)
        try publish(document(producer: producer, session: session, displays: [ExternalClaimDisplay(id: 1)]))
        XCTAssertEqual(store.refreshNow().activeProducerCount, 1)

        _ = chmod(claimURL.path, 0o644)
        XCTAssertEqual(store.refreshNow().activeProducerCount, 1)

        _ = chmod(claimURL.path, 0o600)
        try FileManager.default.createSymbolicLink(at: paths.claim(producerID: UUID()), withDestinationURL: claimURL)
        XCTAssertEqual(store.refreshNow().activeProducerCount, 1)

        let dead = ExternalClaimProducerIdentity(
            id: UUID(),
            pid: 9_999_999,
            startTime: ExternalClaimStartTime(seconds: 1, microseconds: 2)
        )
        try publish(document(producer: dead, session: session))
        _ = store.refreshNow()
        XCTAssertEqual(store.refreshNow().activeProducerCount, 1)

        ExternalClaimFiles.removeFile(claimURL)
        let afterRemoval = store.refreshNow()
        XCTAssertEqual(afterRemoval.activeProducerCount, 0)
        XCTAssertTrue(afterRemoval.displays.isEmpty)
    }
}

private extension ExternalClaimSnapshot {
    func generation(for producerID: UUID) -> UInt64? {
        producers.first { $0.identity.id == producerID }?.generation
    }
}
