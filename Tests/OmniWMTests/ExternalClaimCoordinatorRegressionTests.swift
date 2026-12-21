// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Darwin
import Dispatch
import Foundation
@testable import OmniWM
import OmniWMExternalClaims
import OmniWMIPC
import XCTest

@MainActor
final class ExternalClaimCoordinatorRegressionTests: XCTestCase {
    func testFailedAcknowledgementWriteIsRetriedWithoutARevisionChange() throws {
        if geteuid() == 0 { throw MissingTestPrerequisite("Directory write permissions do not stop root") }
        let (controller, store, coordinator, root) = makeCoordinator(prefix: "external-claim-ack-retry")
        defer { cleanUp(controller: controller, coordinator: coordinator, root: root) }
        coordinator.setEnabled(true)
        let session = try XCTUnwrap(coordinator.currentSession)
        let document = try document(
            session: session, generation: 1, displays: []
        )
        try publish(document, to: store)
        let snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        let acknowledgements = store.claimPaths.acknowledgementsDirectory
        XCTAssertEqual(chmod(acknowledgements.path, mode_t(0o500)), 0)
        defer { _ = chmod(acknowledgements.path, mode_t(0o700)) }

        XCTAssertTrue(coordinator.writeReadyAcknowledgements(snapshot))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: store.claimPaths.acknowledgement(producerID: document.producer.id).path
        ))

        XCTAssertEqual(chmod(acknowledgements.path, mode_t(0o700)), 0)
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))
        let acknowledgement = try JSONDecoder().decode(
            ExternalClaimAcknowledgement.self,
            from: Data(contentsOf: store.claimPaths.acknowledgement(producerID: document.producer.id))
        )
        XCTAssertTrue(acknowledgement.isCurrent(
            session: session, producerID: document.producer.id, generation: 1
        ))
        XCTAssertTrue(controller.hasStartedServices == false)
    }

    func testAcknowledgementWaitsForAnInFlightRetryRaise() async throws {
        let (controller, store, coordinator, root) = makeCoordinator(prefix: "external-claim-ack-raise")
        let pid: pid_t = 839_021
        let windowId = 839_121
        let window = AXWindowRef(
            element: AXUIElementCreateApplication(pid), windowId: windowId
        )
        let gate = ExternalClaimGate.shared
        gate.install(.empty)
        let context = try await AppAXContextRegistry.getOrCreate(.current, pid: pid)
        let worker = try XCTUnwrap(context)
        let bound = expectation(description: "Window bound on the application AX thread")
        worker.bindWindows([windowId: window]) { _ in bound.fulfill() }
        await fulfillment(of: [bound], timeout: failureBound)
        defer {
            worker.destroy()
            gate.install(.empty)
            cleanUp(controller: controller, coordinator: coordinator, root: root)
        }
        let raiseStarted = expectation(description: "Retry raise entered the AX call")
        let raiseFinished = expectation(description: "Retry raise completed")
        let releaseRaise = DispatchSemaphore(value: 0)
        defer { releaseRaise.signal() }
        XCTAssertTrue(worker.enqueueRetryRaise(
            window,
            job: RunLoopJob(),
            awaitingSubmittedFocus: {},
            raiseWindow: { _ in
                raiseStarted.fulfill()
                releaseRaise.wait()
                return true
            },
            completion: { raiseFinished.fulfill() }
        ))
        await fulfillment(of: [raiseStarted], timeout: failureBound)

        coordinator.setEnabled(true)
        let session = try XCTUnwrap(coordinator.currentSession)
        let producerID = UUID()
        try publish(
            ExternalClaimDocument(
                session: session, producer: try liveIdentity(id: producerID), generation: 1,
                windows: [ExternalClaimWindow(id: UInt32(windowId), ownerPID: pid)]
            ),
            to: store
        )
        let snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        coordinator.bindWindowForTesting(
            ExternalClaimWindowKey(id: UInt32(windowId), ownerPID: pid),
            axRef: window, snapshot: snapshot
        )
        let acknowledgementURL = store.claimPaths.acknowledgement(producerID: producerID)

        XCTAssertTrue(coordinator.writeReadyAcknowledgements(snapshot))
        XCTAssertFalse(FileManager.default.fileExists(atPath: acknowledgementURL.path))

        releaseRaise.signal()
        await fulfillment(of: [raiseFinished], timeout: failureBound)
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))
        XCTAssertTrue(FileManager.default.fileExists(atPath: acknowledgementURL.path))
    }

    func testAcknowledgementWaitsForInFlightRetryRaiseAfterReplacement() async throws {
        let (controller, store, coordinator, root) = makeCoordinator(
            prefix: "external-claim-ack-replaced-raise"
        )
        let pid: pid_t = 839_022
        let windowId = 839_122
        let otherWindowId = 839_123
        let window = AXWindowRef(
            element: AXUIElementCreateApplication(pid), windowId: windowId
        )
        let otherWindow = AXWindowRef(
            element: AXUIElementCreateApplication(pid), windowId: otherWindowId
        )
        let gate = ExternalClaimGate.shared
        gate.install(.empty)
        let context = try await AppAXContextRegistry.getOrCreate(.current, pid: pid)
        let worker = try XCTUnwrap(context)
        let bound = expectation(description: "Windows bound on the application AX thread")
        worker.bindWindows([windowId: window, otherWindowId: otherWindow]) { _ in bound.fulfill() }
        await fulfillment(of: [bound], timeout: failureBound)
        defer {
            worker.destroy()
            gate.install(.empty)
            cleanUp(controller: controller, coordinator: coordinator, root: root)
        }
        let raiseStarted = expectation(description: "Retry raise entered the AX call")
        let replacementFinished = expectation(description: "Replacement retry raise completed")
        let releaseRaise = DispatchSemaphore(value: 0)
        defer { releaseRaise.signal() }
        XCTAssertTrue(worker.enqueueRetryRaise(
            window,
            job: RunLoopJob(),
            awaitingSubmittedFocus: {},
            raiseWindow: { _ in
                raiseStarted.fulfill()
                releaseRaise.wait()
                return true
            },
            completion: {}
        ))
        await fulfillment(of: [raiseStarted], timeout: failureBound)

        coordinator.setEnabled(true)
        let session = try XCTUnwrap(coordinator.currentSession)
        let producerID = UUID()
        try publish(
            ExternalClaimDocument(
                session: session, producer: try liveIdentity(id: producerID), generation: 1,
                windows: [ExternalClaimWindow(id: UInt32(windowId), ownerPID: pid)]
            ),
            to: store
        )
        let snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        coordinator.bindWindowForTesting(
            ExternalClaimWindowKey(id: UInt32(windowId), ownerPID: pid),
            axRef: window, snapshot: snapshot
        )
        let acknowledgementURL = store.claimPaths.acknowledgement(producerID: producerID)

        XCTAssertTrue(worker.enqueueRetryRaise(
            otherWindow,
            job: RunLoopJob(),
            awaitingSubmittedFocus: {},
            raiseWindow: { _ in true },
            completion: { replacementFinished.fulfill() }
        ))
        XCTAssertTrue(worker.hasPendingRetryRaise(for: windowId))
        XCTAssertTrue(coordinator.writeReadyAcknowledgements(snapshot))
        XCTAssertFalse(FileManager.default.fileExists(atPath: acknowledgementURL.path))

        releaseRaise.signal()
        await fulfillment(of: [replacementFinished], timeout: failureBound)
        for _ in 0 ..< 100 where worker.hasPendingRetryRaise(for: windowId) {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(worker.hasPendingRetryRaise(for: windowId))
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))
        XCTAssertTrue(FileManager.default.fileExists(atPath: acknowledgementURL.path))
    }

    func testAcknowledgementCacheDoesNotSurviveANewCapabilitySession() throws {
        let (controller, store, coordinator, root) = makeCoordinator(prefix: "external-claim-ack-session")
        defer { cleanUp(controller: controller, coordinator: coordinator, root: root) }
        coordinator.setEnabled(true)
        var session = try XCTUnwrap(coordinator.currentSession)
        let producerID = UUID()
        var identity = try liveIdentity(id: producerID)
        try publish(
            ExternalClaimDocument(session: session, producer: identity, generation: 4),
            to: store
        )
        var snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))

        coordinator.setEnabled(false)
        coordinator.setEnabled(true)
        session = try XCTUnwrap(coordinator.currentSession)
        identity = try liveIdentity(id: producerID)
        try publish(
            ExternalClaimDocument(session: session, producer: identity, generation: 4),
            to: store
        )
        snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))
        let acknowledgement = try JSONDecoder().decode(
            ExternalClaimAcknowledgement.self,
            from: Data(contentsOf: store.claimPaths.acknowledgement(producerID: producerID))
        )
        XCTAssertTrue(acknowledgement.isCurrent(
            session: session, producerID: producerID, generation: 4
        ))
    }

    func testWithdrawalDropsTheAcknowledgementCacheForASameGenerationRepublish() throws {
        let (controller, store, coordinator, root) = makeCoordinator(prefix: "external-claim-ack-withdraw")
        defer { cleanUp(controller: controller, coordinator: coordinator, root: root) }
        coordinator.setEnabled(true)
        let session = try XCTUnwrap(coordinator.currentSession)
        let producerID = UUID()
        let claim = ExternalClaimDocument(
            session: session, producer: try liveIdentity(id: producerID), generation: 3
        )
        try publish(claim, to: store)
        var snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))

        ExternalClaimFiles.removeFile(store.claimPaths.claim(producerID: producerID))
        snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: store.claimPaths.acknowledgement(producerID: producerID).path
        ))

        try publish(claim, to: store)
        snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: store.claimPaths.acknowledgement(producerID: producerID).path
        ))
    }

    func testWithdrawalDropsTheAcknowledgementCacheWhenItsSnapshotIsAlreadyStale() throws {
        let (controller, store, coordinator, root) = makeCoordinator(
            prefix: "external-claim-ack-withdraw-stale"
        )
        defer { cleanUp(controller: controller, coordinator: coordinator, root: root) }
        coordinator.setEnabled(true)
        let session = try XCTUnwrap(coordinator.currentSession)
        let producerID = UUID()
        let claim = ExternalClaimDocument(
            session: session, producer: try liveIdentity(id: producerID), generation: 3
        )
        try publish(claim, to: store)
        var snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))
        let acknowledgementURL = store.claimPaths.acknowledgement(producerID: producerID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: acknowledgementURL.path))

        ExternalClaimFiles.removeFile(store.claimPaths.claim(producerID: producerID))
        let withdrawal = store.refreshNow()
        try publish(claim, to: store)
        snapshot = store.refreshNow()
        XCTAssertNotEqual(withdrawal.revision, snapshot.revision)

        coordinator.applyAcceptedSnapshot(withdrawal)
        coordinator.applyAcceptedSnapshot(snapshot)
        XCTAssertFalse(FileManager.default.fileExists(atPath: acknowledgementURL.path))
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))
        XCTAssertTrue(FileManager.default.fileExists(atPath: acknowledgementURL.path))
        let acknowledgement = try JSONDecoder().decode(
            ExternalClaimAcknowledgement.self,
            from: Data(contentsOf: acknowledgementURL)
        )
        XCTAssertTrue(acknowledgement.isCurrent(
            session: session, producerID: producerID, generation: 3
        ))
    }

    func testMainDisplayChangeRewritesTheSameGenerationAcknowledgement() throws {
        let uuid = UUID()
        let main = monitor(id: 31, uuid: UUID(), isMain: true)
        let secondary = monitor(id: 32, uuid: uuid, isMain: false)
        var mainDisplayID: UInt32 = main.displayId
        let (controller, store, coordinator, root) = makeCoordinator(prefix: "external-claim-ack-main")
        coordinator.rawMonitorProvider = { [main, secondary] }
        coordinator.mainDisplayIDProvider = { mainDisplayID }
        defer { cleanUp(controller: controller, coordinator: coordinator, root: root) }
        coordinator.setEnabled(true)
        let session = try XCTUnwrap(coordinator.currentSession)
        let producerID = UUID()
        try publish(
            ExternalClaimDocument(
                session: session, producer: try liveIdentity(id: producerID), generation: 2,
                displays: [ExternalClaimDisplay(id: secondary.displayId, uuid: uuid)]
            ),
            to: store
        )
        let snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))
        var acknowledgement = try readAcknowledgement(store: store, producerID: producerID)
        XCTAssertTrue(acknowledgement.skipped.isEmpty)

        mainDisplayID = secondary.displayId
        coordinator.refreshDisplayResolution()
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))
        acknowledgement = try readAcknowledgement(store: store, producerID: producerID)
        XCTAssertEqual(acknowledgement.generation, 2)
        XCTAssertEqual(acknowledgement.skipped, [
            ExternalClaimSkippedResource(
                kind: .display, id: secondary.displayId, reason: "mainDisplay"
            )
        ])

        mainDisplayID = main.displayId
        coordinator.refreshDisplayResolution()
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))
        acknowledgement = try readAcknowledgement(store: store, producerID: producerID)
        XCTAssertTrue(acknowledgement.skipped.isEmpty)
    }

    func testAcknowledgementSkipsAbsentAndMismatchedDirectDisplayClaims() throws {
        let uuid = UUID()
        let main = monitor(id: 41, uuid: UUID(), isMain: true)
        let secondary = monitor(id: 42, uuid: uuid, isMain: false)
        let (controller, store, coordinator, root) = makeCoordinator(prefix: "external-claim-ack-display")
        coordinator.rawMonitorProvider = { [main, secondary] }
        coordinator.mainDisplayIDProvider = { main.displayId }
        defer { cleanUp(controller: controller, coordinator: coordinator, root: root) }
        coordinator.setEnabled(true)
        let session = try XCTUnwrap(coordinator.currentSession)
        let producerID = UUID()
        try publish(
            ExternalClaimDocument(
                session: session, producer: try liveIdentity(id: producerID), generation: 1,
                displays: [
                    ExternalClaimDisplay(id: secondary.displayId, uuid: UUID()),
                    ExternalClaimDisplay(id: 43)
                ]
            ),
            to: store
        )
        let snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))
        let acknowledgement = try readAcknowledgement(store: store, producerID: producerID)
        XCTAssertEqual(acknowledgement.skipped, [
            ExternalClaimSkippedResource(
                kind: .display, id: secondary.displayId, reason: "displayMismatch"
            ),
            ExternalClaimSkippedResource(
                kind: .display, id: 43, reason: "displayNotPresent"
            )
        ])
    }

    func testOwnerReservationForAnUnavailableApplicationIsSkipped() throws {
        let token = UUID()
        let (controller, store, coordinator, root) = makeCoordinator(prefix: "external-claim-owner-ack")
        coordinator.rawMonitorProvider = { [] }
        defer { cleanUp(controller: controller, coordinator: coordinator, root: root) }
        coordinator.setEnabled(true)
        let session = try XCTUnwrap(coordinator.currentSession)
        let ownerPID: Int32 = 9_999_999
        let producerID = UUID()
        try publish(
            ExternalClaimDocument(
                session: session, producer: try liveIdentity(id: producerID), generation: 1,
                windowOwnerReservations: [
                    ExternalClaimWindowOwnerReservation(token: token, ownerPID: ownerPID)
                ]
            ),
            to: store
        )
        let snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))
        let acknowledgement = try readAcknowledgement(store: store, producerID: producerID)
        XCTAssertEqual(acknowledgement.skipped, [
            ExternalClaimSkippedResource(
                kind: .reservation, token: token, reason: "ownerInstanceUnavailable"
            )
        ])
    }

    func testMismatchedDirectClaimIsSkippedEvenWhileAReservationHoldsTheDisplay() throws {
        let actualUUID = UUID()
        let main = monitor(id: 51, uuid: UUID(), isMain: true)
        let secondary = monitor(id: 52, uuid: actualUUID, isMain: false)
        var rawMonitors = [main]
        let (controller, store, coordinator, root) = makeCoordinator(prefix: "external-claim-ack-reserved")
        coordinator.rawMonitorProvider = { rawMonitors }
        coordinator.mainDisplayIDProvider = { main.displayId }
        defer { cleanUp(controller: controller, coordinator: coordinator, root: root) }
        coordinator.setEnabled(true)
        let session = try XCTUnwrap(coordinator.currentSession)
        let producerID = UUID()
        let reservation = ExternalClaimDisplayReservation(
            token: UUID(), vendorID: 0, productID: 0, serialNumber: 0,
            name: secondary.name
        )
        try publish(
            ExternalClaimDocument(
                session: session, producer: try liveIdentity(id: producerID), generation: 1,
                displayReservations: [reservation],
                displays: [ExternalClaimDisplay(id: secondary.displayId, uuid: UUID())]
            ),
            to: store
        )
        let snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        XCTAssertTrue(coordinator.resolvedDisplayClaims.isEmpty)

        rawMonitors = [main, secondary]
        coordinator.refreshDisplayResolution()
        XCTAssertEqual(
            coordinator.resolvedDisplayClaims,
            [ExternalClaimDisplay(id: secondary.displayId, uuid: actualUUID)]
        )
        XCTAssertTrue(ExternalClaimGate.shared.claims(
            displayID: secondary.displayId, uuid: actualUUID, mainDisplayID: main.displayId
        ))

        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))
        let acknowledgement = try readAcknowledgement(store: store, producerID: producerID)
        XCTAssertEqual(acknowledgement.skipped, [
            ExternalClaimSkippedResource(
                kind: .display, id: secondary.displayId, reason: "displayMismatch"
            )
        ])
    }

    func testDuplicateDisplayUUIDsPreserveTheClaimedDisplayInDiagnostics() throws {
        let sharedUUID = UUID()
        let main = monitor(id: 71, uuid: UUID(), isMain: true)
        let claimed = monitor(id: 72, uuid: sharedUUID, isMain: false)
        let sibling = monitor(id: 73, uuid: sharedUUID, isMain: false)
        let (controller, store, coordinator, root) = makeCoordinator(prefix: "external-claim-duplicate-uuid")
        coordinator.rawMonitorProvider = { [main, claimed, sibling] }
        coordinator.mainDisplayIDProvider = { main.displayId }
        defer { cleanUp(controller: controller, coordinator: coordinator, root: root) }
        coordinator.setEnabled(true)
        let session = try XCTUnwrap(coordinator.currentSession)
        try publish(
            ExternalClaimDocument(
                session: session, producer: try liveIdentity(id: UUID()), generation: 1,
                displays: [ExternalClaimDisplay(id: claimed.displayId, uuid: sharedUUID)]
            ),
            to: store
        )
        let snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)

        let unclaimed = Monitor.unclaimedDisplays(
            coordinator.rawMonitorProvider(), mainDisplayID: main.displayId
        )
        XCTAssertEqual(unclaimed.map(\.displayId), [main.displayId, sibling.displayId])
        let managedMonitors = Monitor.discardingAmbiguousDisplayUUIDs(in: unclaimed)
        XCTAssertEqual(managedMonitors.map(\.displayId), [main.displayId, sibling.displayId])
        XCTAssertEqual(managedMonitors[1].displayUUID, sharedUUID.uuidString)
        controller.workspaceManager.applyMonitorConfigurationChange(managedMonitors)
        let router = IPCQueryRouter(controller: controller, sessionToken: "diagnostics")

        let diagnostics = router.externalClaimsResult()
        XCTAssertEqual(diagnostics.effectiveDisplays, [
            IPCExternalClaimDisplayEntry(
                id: Int(claimed.displayId), uuid: sharedUUID.uuidString
            )
        ])
        let displays = router.displaysResult(IPCQueryRequest(
            name: .displays, fields: ["id", "externally-claimed"]
        )).displays
        XCTAssertEqual(
            displays.first { $0.id == "display:\(claimed.displayId)" }?.externallyClaimed,
            true
        )
        let managed = router.displaysResult(IPCQueryRequest(
            name: .displays, selectors: IPCQuerySelectors(managed: true), fields: ["id"]
        )).displays
        XCTAssertFalse(managed.contains { $0.id == "display:\(claimed.displayId)" })
    }

    func testStartReconcilesASnapshotAlreadyAcceptedByTheStore() async throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "external-claim-ack-start")
        controller.hasStartedServices = true
        let root = temporaryRoot()
        let store = ExternalClaimStore(paths: ExternalClaimPaths(rootDirectory: root))
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try store.start()
        let session = try XCTUnwrap(store.currentSession)
        let producerID = UUID()
        try publish(
            ExternalClaimDocument(
                session: session, producer: try liveIdentity(id: producerID), generation: 1
            ),
            to: store
        )
        _ = store.refreshNow()
        let coordinator = ExternalClaimCoordinator(controller: controller, store: store)
        coordinator.rawMonitorProvider = { [] }
        defer {
            coordinator.setEnabled(false)
            ExternalClaimGate.shared.install(.empty)
        }

        coordinator.setEnabled(true)
        let acknowledgementURL = store.claimPaths.acknowledgement(producerID: producerID)
        for _ in 0 ..< 40 where !FileManager.default.fileExists(atPath: acknowledgementURL.path) {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: acknowledgementURL.path))
    }

    private func makeCoordinator(prefix: String) -> (
        WMController, ExternalClaimStore, ExternalClaimCoordinator, URL
    ) {
        let controller = WindowAdmissionTestSupport.controller(prefix: prefix)
        let root = temporaryRoot()
        let store = ExternalClaimStore(paths: ExternalClaimPaths(rootDirectory: root))
        let coordinator = ExternalClaimCoordinator(controller: controller, store: store)
        controller.externalClaimCoordinator = coordinator
        return (controller, store, coordinator, root)
    }

    private func cleanUp(controller: WMController, coordinator: ExternalClaimCoordinator, root: URL) {
        withExtendedLifetime(controller) {}
        coordinator.setEnabled(false)
        ExternalClaimGate.shared.install(.empty)
        try? FileManager.default.removeItem(at: root)
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "OmniWMExternalClaimCoordinatorRegressionTests/\(UUID().uuidString)/external-claims")
    }

    private func liveIdentity(id: UUID) throws -> ExternalClaimProducerIdentity {
        let pid = getpid()
        return ExternalClaimProducerIdentity(
            id: id, pid: pid,
            startTime: try XCTUnwrap(ExternalClaimStartTime.current(pid: pid)),
            name: "Coordinator regression test"
        )
    }

    private func document(
        session: UUID, generation: UInt64, displays: [ExternalClaimDisplay]
    ) throws -> ExternalClaimDocument {
        ExternalClaimDocument(
            session: session, producer: try liveIdentity(id: UUID()),
            generation: generation, displays: displays
        )
    }

    private func publish(_ document: ExternalClaimDocument, to store: ExternalClaimStore) throws {
        try ExternalClaimFiles.writeAtomically(
            JSONEncoder().encode(document),
            to: store.claimPaths.claim(producerID: document.producer.id)
        )
    }

    private func readAcknowledgement(
        store: ExternalClaimStore, producerID: UUID
    ) throws -> ExternalClaimAcknowledgement {
        try JSONDecoder().decode(
            ExternalClaimAcknowledgement.self,
            from: Data(contentsOf: store.claimPaths.acknowledgement(producerID: producerID))
        )
    }

    private func monitor(id: UInt32, uuid: UUID, isMain: Bool) -> Monitor {
        Monitor(
            id: .init(displayId: id), displayId: id,
            frame: CGRect(x: 0, y: 0, width: 1_200, height: 800),
            visibleFrame: CGRect(x: 0, y: 0, width: 1_200, height: 800),
            hasNotch: false, name: "Regression \(id)",
            displayUUID: uuid.uuidString, isMain: isMain
        )
    }
}
