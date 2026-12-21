// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import CoreGraphics
import Foundation
@testable import OmniWM
import OmniWMExternalClaims
import XCTest

@MainActor
final class ExternalClaimProvisionalHoldTests: XCTestCase {
    private struct Fixture {
        let controller: WMController
        let store: ExternalClaimStore
        let coordinator: ExternalClaimCoordinator
        let root: URL
        let main: Monitor
        let claimed: Monitor
        let unclaimed: Monitor
    }

    private let initialTime: UInt64 = 10_000_000_000

    private func monitor(
        id: UInt32, x: CGFloat, uuid: UUID, isMain: Bool, name: String
    ) -> Monitor {
        Monitor(
            id: .init(displayId: id), displayId: id,
            frame: CGRect(x: x, y: 0, width: 1_200, height: 800),
            visibleFrame: CGRect(x: x, y: 0, width: 1_200, height: 800),
            hasNotch: false, name: name, displayUUID: uuid.uuidString, isMain: isMain
        )
    }

    private func makeFixture(
        prefix: String,
        rawMonitors: @escaping ([Monitor]) -> [Monitor] = { $0 }
    ) throws -> Fixture {
        let controller = WindowAdmissionTestSupport.controller(prefix: prefix)
        let root = FileManager.default.temporaryDirectory
            .appending(path: "OmniWMExternalClaimProvisionalHoldTests/\(UUID().uuidString)")
        let store = ExternalClaimStore(paths: ExternalClaimPaths(rootDirectory: root))
        let coordinator = ExternalClaimCoordinator(controller: controller, store: store)
        controller.externalClaimCoordinator = coordinator
        let mainUUID = UUID()
        let main = monitor(id: 501, x: 0, uuid: mainUUID, isMain: true, name: "Main")
        let claimed = monitor(id: 502, x: 1_200, uuid: UUID(), isMain: false, name: "Claimed")
        let unclaimed = monitor(id: 503, x: 2_400, uuid: UUID(), isMain: false, name: "Unclaimed")
        let all = [main, claimed, unclaimed]
        coordinator.rawMonitorProvider = { rawMonitors(all) }
        coordinator.mainDisplayIDProvider = { main.displayId }
        coordinator.adoptionClock = { self.initialTime }
        coordinator.setEnabled(true)
        return Fixture(
            controller: controller, store: store, coordinator: coordinator, root: root,
            main: main, claimed: claimed, unclaimed: unclaimed
        )
    }

    private func cleanUp(_ fixture: Fixture) {
        fixture.coordinator.setEnabled(false)
        ExternalClaimGate.shared.install(.empty)
        try? FileManager.default.removeItem(at: fixture.root)
    }

    private func producer(_ id: UUID) throws -> ExternalClaimProducerIdentity {
        let pid = getpid()
        return ExternalClaimProducerIdentity(
            id: id, pid: pid,
            startTime: try XCTUnwrap(ExternalClaimStartTime.current(pid: pid)),
            name: "Provisional hold test"
        )
    }

    private func publish(
        _ document: ExternalClaimDocument, to store: ExternalClaimStore
    ) throws {
        try ExternalClaimFiles.writeAtomically(
            JSONEncoder().encode(document),
            to: store.claimPaths.claim(producerID: document.producer.id)
        )
    }

    private func displayDocument(
        session: UUID, producerID: UUID, generation: UInt64, display: ExternalClaimDisplay,
        windows: [ExternalClaimWindow] = []
    ) throws -> ExternalClaimDocument {
        ExternalClaimDocument(
            session: session, producer: try producer(producerID), generation: generation,
            displays: [display], windows: windows
        )
    }

    private func centerFrame(of monitor: Monitor) -> CGRect {
        let center = CGPoint(x: monitor.frame.midX, y: monitor.frame.midY)
        return CGRect(x: center.x - 50, y: center.y - 50, width: 100, height: 100)
    }

    private func axRef(_ token: WindowToken) -> AXWindowRef {
        AXWindowRef(element: AXUIElementCreateApplication(token.pid), windowId: token.windowId)
    }

    @discardableResult
    private func applyDisplayClaim(
        fixture: Fixture, producerID: UUID, generation: UInt64 = 1,
        windows: [ExternalClaimWindow] = []
    ) throws -> ExternalClaimSnapshot {
        let session = try XCTUnwrap(fixture.coordinator.currentSession)
        let display = ExternalClaimDisplay(
            id: fixture.claimed.displayId,
            uuid: UUID(uuidString: try XCTUnwrap(fixture.claimed.displayUUID))
        )
        try publish(
            try displayDocument(
                session: session, producerID: producerID, generation: generation,
                display: display, windows: windows
            ),
            to: fixture.store
        )
        let snapshot = fixture.store.refreshNow()
        fixture.coordinator.applyAcceptedSnapshot(snapshot)
        return snapshot
    }

    func testNewWindowOnClaimedDisplayIsHeldWithoutExactClaimOrOwnerReservation() throws {
        let fixture = try makeFixture(prefix: "external-claim-provisional-display")
        defer { cleanUp(fixture) }
        try applyDisplayClaim(fixture: fixture, producerID: UUID())

        let claimedToken = WindowToken(pid: 425_001, windowId: 900_001)
        let claimedFrame = centerFrame(of: fixture.claimed)
        XCTAssertTrue(fixture.coordinator.holdIfClaimed(
            token: claimedToken, axRef: axRef(claimedToken), frame: claimedFrame
        ))
        XCTAssertEqual(fixture.coordinator.heldWindowCount, 1)
        XCTAssertNil(fixture.coordinator.heldWindow(for: claimedToken)?.originalState)
        XCTAssertEqual(
            fixture.coordinator.heldWindow(for: claimedToken)?.provisional?.displayId,
            fixture.claimed.displayId
        )
        XCTAssertEqual(fixture.coordinator.pendingAdoptionCount, 0)

        let mainToken = WindowToken(pid: 425_002, windowId: 900_002)
        XCTAssertFalse(fixture.coordinator.holdIfClaimed(
            token: mainToken, axRef: axRef(mainToken), frame: centerFrame(of: fixture.main)
        ))
        let unclaimedToken = WindowToken(pid: 425_003, windowId: 900_003)
        XCTAssertFalse(fixture.coordinator.holdIfClaimed(
            token: unclaimedToken, axRef: axRef(unclaimedToken),
            frame: centerFrame(of: fixture.unclaimed)
        ))
        let serverToken = WindowToken(pid: 425_004, windowId: 900_004)
        XCTAssertTrue(fixture.coordinator.holdIfClaimed(
            token: serverToken, axRef: axRef(serverToken),
            windowServerFrame: ScreenCoordinateSpace.toWindowServer(
                rect: centerFrame(of: fixture.claimed)
            )
        ))
        XCTAssertEqual(
            fixture.coordinator.heldWindow(for: serverToken)?.provisional?.displayId,
            fixture.claimed.displayId
        )
        XCTAssertEqual(fixture.coordinator.heldWindowCount, 2)
    }

    func testResolvedDisplayReservationIsEnoughToHold() throws {
        let main = monitor(id: 511, x: 0, uuid: UUID(), isMain: true, name: "Main")
        let claimed = monitor(id: 512, x: 1_200, uuid: UUID(), isMain: false, name: "Reserved")
        var rawMonitors = [main]
        let fixture = try makeFixture(prefix: "external-claim-provisional-reservation") {
            _ in rawMonitors
        }
        defer { cleanUp(fixture) }
        fixture.coordinator.rawMonitorProvider = { rawMonitors }
        fixture.coordinator.mainDisplayIDProvider = { main.displayId }

        let session = try XCTUnwrap(fixture.coordinator.currentSession)
        let producerID = UUID()
        let reservation = ExternalClaimDisplayReservation(
            token: UUID(), vendorID: 0, productID: 0, serialNumber: 0, name: claimed.name
        )
        try publish(
            ExternalClaimDocument(
                session: session, producer: try producer(producerID), generation: 1,
                displayReservations: [reservation]
            ),
            to: fixture.store
        )
        fixture.coordinator.applyAcceptedSnapshot(fixture.store.refreshNow())
        rawMonitors = [main, claimed]
        fixture.coordinator.refreshDisplayResolution()
        XCTAssertEqual(fixture.coordinator.resolvedDisplayClaims, [
            ExternalClaimDisplay(
                id: claimed.displayId,
                uuid: UUID(uuidString: try XCTUnwrap(claimed.displayUUID))
            )
        ])

        let token = WindowToken(pid: 425_011, windowId: 900_011)
        XCTAssertTrue(fixture.coordinator.holdIfClaimed(
            token: token, axRef: axRef(token), frame: centerFrame(of: claimed)
        ))
        XCTAssertEqual(
            fixture.coordinator.heldWindow(for: token)?.provisional?.displayId,
            claimed.displayId
        )
    }

    func testExactClaimTakesOverAndLaterRemovalUsesAdoption() throws {
        let fixture = try makeFixture(prefix: "external-claim-provisional-takeover")
        defer { cleanUp(fixture) }
        let producerID = UUID()
        try applyDisplayClaim(fixture: fixture, producerID: producerID)
        let token = WindowToken(pid: 425_021, windowId: 900_021)
        let ref = axRef(token)
        let frame = centerFrame(of: fixture.claimed)
        fixture.coordinator.adoptionFrameReader = { _ in frame }
        XCTAssertTrue(fixture.coordinator.holdIfClaimed(
            token: token, axRef: ref, frame: frame
        ))

        let snapshots = fixture.store
        let session = try XCTUnwrap(fixture.coordinator.currentSession)
        let display = ExternalClaimDisplay(
            id: fixture.claimed.displayId,
            uuid: UUID(uuidString: try XCTUnwrap(fixture.claimed.displayUUID))
        )
        let claimed = ExternalClaimDocument(
            session: session, producer: try producer(producerID), generation: 2,
            displays: [display],
            windows: [ExternalClaimWindow(id: UInt32(token.windowId), ownerPID: token.pid)]
        )
        try publish(claimed, to: snapshots)
        let claimedSnapshot = snapshots.refreshNow()
        fixture.coordinator.applyAcceptedSnapshot(claimedSnapshot)
        fixture.coordinator.bindWindowForTesting(
            ExternalClaimWindowKey(id: UInt32(token.windowId), ownerPID: token.pid),
            axRef: ref, snapshot: claimedSnapshot
        )
        fixture.coordinator.restoreReleasedHeldWindowsIfNeeded()
        XCTAssertEqual(fixture.coordinator.heldWindowCount, 1)
        XCTAssertNil(fixture.coordinator.heldWindow(for: token)?.provisional)

        let released = try displayDocument(
            session: session, producerID: producerID, generation: 3, display: display
        )
        try publish(released, to: snapshots)
        fixture.coordinator.applyAcceptedSnapshot(snapshots.refreshNow())
        fixture.coordinator.restoreReleasedHeldWindowsIfNeeded()
        XCTAssertEqual(fixture.coordinator.heldWindowCount, 1)
        XCTAssertEqual(fixture.coordinator.pendingAdoptionCount, 1)

        var now = initialTime + 1_000_000_000
        fixture.coordinator.adoptionClock = { now }
        fixture.coordinator.adoptReadyWindows()
        XCTAssertEqual(fixture.coordinator.heldWindowCount, 0)
        XCTAssertEqual(fixture.coordinator.pendingAdoptionCount, 0)
        XCTAssertNil(fixture.coordinator.restoreHint(for: token, axRef: ref))
        XCTAssertFalse(fixture.coordinator.holdIfClaimed(token: token, axRef: ref, frame: frame))
        now += 1_000_000_000
    }

    func testProvisionalTimeoutReleasesAndKeepsTheSameTokenFromBeingHeldAgain() throws {
        let fixture = try makeFixture(prefix: "external-claim-provisional-timeout")
        defer { cleanUp(fixture) }
        try applyDisplayClaim(fixture: fixture, producerID: UUID())
        let token = WindowToken(pid: 425_031, windowId: 900_031)
        let ref = axRef(token)
        let frame = centerFrame(of: fixture.claimed)
        fixture.coordinator.adoptionFrameReader = { _ in frame }
        XCTAssertTrue(fixture.coordinator.holdIfClaimed(token: token, axRef: ref, frame: frame))
        let deadline = try XCTUnwrap(
            fixture.coordinator.heldWindow(for: token)?.provisional?.deadline
        )

        var now = initialTime + 1_000_000_000
        fixture.coordinator.adoptionClock = { now }
        fixture.coordinator.restoreReleasedHeldWindowsIfNeeded()
        XCTAssertNotNil(fixture.coordinator.heldWindow(for: token)?.provisional)
        XCTAssertTrue(fixture.coordinator.holdIfClaimed(token: token, axRef: ref, frame: frame))
        XCTAssertEqual(
            fixture.coordinator.heldWindow(for: token)?.provisional?.deadline, deadline,
            "a rescan must not extend the deadline"
        )

        now = deadline
        fixture.coordinator.restoreReleasedHeldWindowsIfNeeded()
        XCTAssertNil(fixture.coordinator.heldWindow(for: token)?.provisional)
        XCTAssertEqual(fixture.coordinator.pendingAdoptionCount, 1)
        now += 1_000_000_000
        fixture.coordinator.adoptReadyWindows()
        XCTAssertEqual(fixture.coordinator.heldWindowCount, 0)
        XCTAssertNil(fixture.coordinator.restoreHint(for: token, axRef: ref))
        XCTAssertFalse(fixture.coordinator.holdIfClaimed(token: token, axRef: ref, frame: frame))
    }

    func testProvisionalDeadlineDelayReadsTheClockOnce() throws {
        let fixture = try makeFixture(prefix: "external-claim-provisional-clock")
        defer { cleanUp(fixture) }
        try applyDisplayClaim(fixture: fixture, producerID: UUID())
        let token = WindowToken(pid: 425_032, windowId: 900_032)
        let ref = axRef(token)
        let frame = centerFrame(of: fixture.claimed)
        fixture.coordinator.adoptionFrameReader = { _ in frame }
        XCTAssertTrue(fixture.coordinator.holdIfClaimed(token: token, axRef: ref, frame: frame))
        let deadline = try XCTUnwrap(
            fixture.coordinator.heldWindow(for: token)?.provisional?.deadline
        )
        let beforeDeadline = deadline - 1_000_000_000
        var reads = 0
        fixture.coordinator.adoptionClock = {
            reads += 1
            return reads < 3 ? beforeDeadline : deadline + 1
        }

        fixture.coordinator.restoreReleasedHeldWindowsIfNeeded()

        XCTAssertEqual(reads, 2)
        XCTAssertNotNil(fixture.coordinator.heldWindow(for: token)?.provisional)
    }

    func testAChangedSnapshotWithoutTheWindowClaimReleasesTheProvisionalHold() throws {
        let fixture = try makeFixture(prefix: "external-claim-provisional-snapshot")
        defer { cleanUp(fixture) }
        try applyDisplayClaim(fixture: fixture, producerID: UUID())
        let token = WindowToken(pid: 425_041, windowId: 900_041)
        let frame = centerFrame(of: fixture.claimed)
        let ref = axRef(token)
        fixture.coordinator.adoptionFrameReader = { _ in frame }
        XCTAssertTrue(fixture.coordinator.holdIfClaimed(token: token, axRef: ref, frame: frame))

        let otherProducer = UUID()
        let session = try XCTUnwrap(fixture.coordinator.currentSession)
        let display = ExternalClaimDisplay(
            id: fixture.claimed.displayId,
            uuid: UUID(uuidString: try XCTUnwrap(fixture.claimed.displayUUID))
        )
        try publish(
            ExternalClaimDocument(
                session: session, producer: try producer(otherProducer), generation: 1,
                displays: [display]
            ),
            to: fixture.store
        )
        fixture.coordinator.applyAcceptedSnapshot(fixture.store.refreshNow())
        fixture.coordinator.restoreReleasedHeldWindowsIfNeeded()
        XCTAssertEqual(fixture.coordinator.pendingAdoptionCount, 1)
        XCTAssertNil(fixture.coordinator.heldWindow(for: token)?.provisional)

        var now = initialTime + 1_000_000_000
        fixture.coordinator.adoptionClock = { now }
        fixture.coordinator.adoptReadyWindows()
        XCTAssertEqual(fixture.coordinator.heldWindowCount, 0)
        now += 1_000_000_000
    }

    func testASuccessorAXWindowDoesNotInheritTheOldProvisionalDeadline() throws {
        let fixture = try makeFixture(prefix: "external-claim-provisional-successor")
        defer { cleanUp(fixture) }
        try applyDisplayClaim(fixture: fixture, producerID: UUID())
        let token = WindowToken(pid: 425_051, windowId: 900_051)
        let first = axRef(token)
        let frame = centerFrame(of: fixture.claimed)
        fixture.coordinator.adoptionFrameReader = { _ in frame }
        XCTAssertTrue(fixture.coordinator.holdIfClaimed(token: token, axRef: first, frame: frame))
        let firstDeadline = try XCTUnwrap(
            fixture.coordinator.heldWindow(for: token)?.provisional?.deadline
        )

        var now = initialTime + 1_000_000_000
        fixture.coordinator.adoptionClock = { now }
        let successor = AXWindowRef(
            element: AXUIElementCreateApplication(token.pid + 1), windowId: token.windowId
        )
        XCTAssertTrue(fixture.coordinator.holdIfClaimed(
            token: token, axRef: successor, frame: frame
        ))
        XCTAssertEqual(fixture.coordinator.heldWindowCount, 1)
        XCTAssertEqual(fixture.coordinator.heldWindow(for: token)?.axRef, successor)
        XCTAssertGreaterThan(
            try XCTUnwrap(fixture.coordinator.heldWindow(for: token)?.provisional?.deadline),
            firstDeadline
        )
        now = firstDeadline + 1
        fixture.coordinator.restoreReleasedHeldWindowsIfNeeded()
        XCTAssertNotNil(
            fixture.coordinator.heldWindow(for: token)?.provisional,
            "the successor has its own deadline"
        )
        now += 1_000_000_000
    }

    func testInactiveSpaceAdmissionIsNotDeferredForAWindowOnTheClaimedDisplay() throws {
        let fixture = try makeFixture(prefix: "external-claim-provisional-inactive-space")
        defer { cleanUp(fixture) }
        try applyDisplayClaim(fixture: fixture, producerID: UUID())
        fixture.controller.workspaceManager.commitSpaceTopology(SpaceTopology(
            displays: [.init(
                displayIdentifier: "external-claim-provisional-test",
                spaceIds: [201, 202], currentSpaceId: 201
            )],
            activeSpaceId: 201
        ))
        let owner = getpid()
        let claimedFrame = centerFrame(of: fixture.claimed)
        let windowInfo = WindowServerInfo(
            id: 999_961, pid: owner, level: 0,
            frame: ScreenCoordinateSpace.toWindowServer(rect: claimedFrame)
        )
        XCTAssertTrue(fixture.controller.axEventHandler.shouldDeferCreateForInactiveNativeSpace(202))
        XCTAssertTrue(fixture.coordinator.claimsNewWindowAdmission(
            windowId: 999_961, ownerPID: owner, appKitFrame: claimedFrame
        ))
        XCTAssertFalse(fixture.controller.axEventHandler.shouldDeferNewWindowForInactiveNativeSpace(
            999_961, spaceId: 202, windowInfo: windowInfo
        ))
        let unclaimedFrame = centerFrame(of: fixture.unclaimed)
        XCTAssertTrue(fixture.controller.axEventHandler.shouldDeferNewWindowForInactiveNativeSpace(
            999_962, spaceId: 202,
            windowInfo: WindowServerInfo(
                id: 999_962, pid: owner, level: 0,
                frame: ScreenCoordinateSpace.toWindowServer(rect: unclaimedFrame)
            )
        ))
    }

    func testFullRescanCannotAdmitAProvisionallyHeldWindow() throws {
        let fixture = try makeFixture(prefix: "external-claim-provisional-rescan")
        defer { cleanUp(fixture) }
        try applyDisplayClaim(fixture: fixture, producerID: UUID())
        let token = WindowToken(pid: 425_071, windowId: 900_071)
        let ref = axRef(token)
        let frame = centerFrame(of: fixture.claimed)
        XCTAssertTrue(fixture.coordinator.holdIfClaimed(
            token: token, axRef: ref, frame: frame
        ))

        let evidence = AXWindowDecisionEvidence.unavailable(
            role: kAXWindowRole as String, subrole: kAXStandardWindowSubrole as String
        )
        let candidate = FullRescanWindowCandidate(
            enumeratedWindow: AXEnumeratedWindow(
                axRef: ref, axPid: token.pid,
                role: evidence.facts.role, subrole: evidence.facts.subrole,
                admissionGeometry: WindowAdmissionGeometryEvidence(
                    isSizeSettable: true, frame: frame
                ),
                decisionEvidence: evidence
            ),
            logicalPID: token.pid, windowServerInfo: nil, windowServerOwnerPID: nil,
            enumerationRoute: .persistent
        )
        let snapshot = AXManager.FullRescanEnumerationSnapshot(
            windows: [candidate],
            successfullyEnumeratedPIDs: [token.pid],
            failedPIDs: [],
            authoritativeTargetPIDs: [token.pid],
            exactWindowIds: nil,
            identityAliasesByWindowId: [
                candidate.windowId: .init(pids: [token.pid], axRefs: [candidate.axRef])
            ],
            windowServerInfoByWindowId: [:]
        )
        let focusedWorkspace = try XCTUnwrap(
            fixture.controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        for _ in 0 ..< 2 {
            var progress = FullRescanProgress(affectedWorkspaceIds: [])
            fixture.controller.layoutRefreshController.reconcileFullRescanCandidate(
                candidate,
                context: FullRescanMutationContext(
                    controller: fixture.controller,
                    enumerationSnapshot: snapshot,
                    scope: .all,
                    focusedWorkspaceId: focusedWorkspace,
                    screenFrames: []
                ),
                progress: &progress
            )
            XCTAssertNil(fixture.controller.workspaceManager.entry(for: token))
            XCTAssertTrue(progress.seenKeys.contains(token))
            XCTAssertEqual(fixture.coordinator.heldWindowCount, 1)
        }
    }
}
