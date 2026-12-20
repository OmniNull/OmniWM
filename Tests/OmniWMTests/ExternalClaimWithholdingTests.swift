// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import OmniWMExternalClaims
import XCTest

@MainActor
final class ExternalClaimWithholdingTests: XCTestCase {
    private func claim(
        token: WindowToken,
        session: UUID
    ) throws -> ExternalClaimDocument {
        let startTime = try XCTUnwrap(ExternalClaimStartTime.current(pid: getpid()))
        return ExternalClaimDocument(
            session: session,
            producer: ExternalClaimProducerIdentity(
                id: UUID(),
                pid: getpid(),
                startTime: startTime,
                name: "Withholding Test"
            ),
            generation: 1,
            windows: [ExternalClaimWindow(id: UInt32(token.windowId), ownerPID: token.pid)]
        )
    }

    private func applyWindowClaim(
        token: WindowToken,
        fixture: NiriGatherFixture
    ) throws -> (ExternalClaimStore, ExternalClaimCoordinator, URL) {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "OmniWMExternalClaimWithholdingTests/\(UUID().uuidString)/external-claims")
        let store = ExternalClaimStore(paths: ExternalClaimPaths(rootDirectory: root))
        let coordinator = ExternalClaimCoordinator(controller: fixture.controller, store: store)
        coordinator.setEnabled(true)
        let session = try XCTUnwrap(coordinator.currentSession)
        let document = try claim(token: token, session: session)
        try ExternalClaimFiles.writeAtomically(
            JSONEncoder().encode(document),
            to: store.claimPaths.claim(producerID: document.producer.id)
        )
        let snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        let axRef = try XCTUnwrap(fixture.manager.entry(for: token)?.axRef)
        coordinator.bindWindowForTesting(
            ExternalClaimWindowKey(id: UInt32(token.windowId), ownerPID: token.pid),
            axRef: axRef,
            snapshot: snapshot
        )
        coordinator.withholdManagedWindowsIfNeeded()
        return (store, coordinator, root)
    }

    func testClaimedNiriWindowLeavesLayoutAndWorkspaceModel() throws {
        let monitor = NiriGatherFixture.monitor(displayId: 111)
        let fixture = try NiriGatherFixture(
            prefix: "external-claim-hold-niri",
            monitors: [monitor],
            workspaces: [.init(name: "1", layoutType: .niri, monitor: monitor)]
        )
        let workspace = fixture.workspace("1")
        fixture.add([1, 2, 3], to: workspace)
        let token = fixture.token(2)
        XCTAssertNotNil(fixture.manager.entry(for: token))

        let (store, coordinator, root) = try applyWindowClaim(token: token, fixture: fixture)
        defer {
            coordinator.setEnabled(false)
            ExternalClaimGate.shared.install(.empty)
            try? FileManager.default.removeItem(at: root)
        }

        XCTAssertNil(fixture.manager.entry(for: token))
        XCTAssertNil(fixture.node(2, in: workspace))
        XCTAssertEqual(Set(fixture.layout(workspace).flatMap(\.self)), [1, 3])
        XCTAssertEqual(coordinator.heldWindow(for: token)?.originalState?.workspaceId, workspace)
        XCTAssertEqual(coordinator.heldWindowCount, 1)

        let eligibleMonitor = try XCTUnwrap(Monitor.current().first)
        let settledFrame = CGRect(
            x: eligibleMonitor.frame.midX - 50, y: eligibleMonitor.frame.midY - 50,
            width: 100, height: 100
        )
        var fakeTime: UInt64 = 10_000_000_000
        coordinator.adoptionClock = { fakeTime }
        coordinator.adoptionFrameReader = { _ in settledFrame }
        let claimFiles = try FileManager.default.contentsOfDirectory(
            at: store.claimPaths.claimsDirectory, includingPropertiesForKeys: nil
        )
        for file in claimFiles where file.pathExtension == "json" {
            ExternalClaimFiles.removeFile(file)
        }
        coordinator.applyAcceptedSnapshot(store.refreshNow())
        coordinator.restoreReleasedHeldWindowsIfNeeded()
        XCTAssertEqual(coordinator.heldWindowCount, 1)
        XCTAssertEqual(coordinator.pendingAdoptionCount, 1)
        XCTAssertNil(coordinator.restoreHint(for: token))

        fakeTime += 100_000_000
        coordinator.adoptReadyWindows()
        XCTAssertEqual(coordinator.heldWindowCount, 0)
        XCTAssertEqual(coordinator.pendingAdoptionCount, 0)
        XCTAssertEqual(coordinator.restoreHint(for: token)?.workspaceId, workspace)
        XCTAssertEqual(coordinator.restoreHint(for: token)?.mode, .tiling)
    }

    func testWindowOwnerReservationHoldsOnlyANewAdmission() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "OmniWMExternalClaimWithholdingTests/\(UUID().uuidString)/external-claims")
        let store = ExternalClaimStore(paths: ExternalClaimPaths(rootDirectory: root))
        let fixture = try NiriGatherFixture(
            prefix: "owner-reservation-hold",
            monitors: [NiriGatherFixture.monitor(displayId: 113)],
            workspaces: [.init(
                name: "1", layoutType: .niri,
                monitor: NiriGatherFixture.monitor(displayId: 113)
            )]
        )
        let coordinator = ExternalClaimCoordinator(controller: fixture.controller, store: store)
        coordinator.setEnabled(true)
        defer {
            coordinator.setEnabled(false)
            ExternalClaimGate.shared.install(.empty)
            try? FileManager.default.removeItem(at: root)
        }
        let owner = getpid()
        let session = try XCTUnwrap(coordinator.currentSession)
        let document = ExternalClaimDocument(
            session: session,
            producer: ExternalClaimProducerIdentity(
                id: UUID(),
                pid: owner,
                startTime: try XCTUnwrap(ExternalClaimStartTime.current(pid: owner)),
                name: "Owner Reservation Test"
            ),
            generation: 1,
            windowOwnerReservations: [
                ExternalClaimWindowOwnerReservation(token: UUID(), ownerPID: owner)
            ]
        )
        try ExternalClaimFiles.writeAtomically(
            JSONEncoder().encode(document),
            to: store.claimPaths.claim(producerID: document.producer.id)
        )
        coordinator.applyAcceptedSnapshot(store.refreshNow())
        let token = WindowToken(pid: owner, windowId: 999_999)
        let axRef = AXWindowRef(
            element: AXUIElementCreateApplication(owner), windowId: token.windowId
        )
        XCTAssertFalse(coordinator.holdIfClaimed(
            token: token, axRef: axRef, allowingOwnerReservation: false
        ))
        XCTAssertTrue(coordinator.holdIfClaimed(
            token: token, axRef: axRef, allowingOwnerReservation: true
        ))
        XCTAssertEqual(coordinator.heldWindowCount, 1)
    }

    func testOwnerReservationPreventsInactiveSpaceDeferralOfFirstWindow() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "OmniWMExternalClaimWithholdingTests/\(UUID().uuidString)/external-claims")
        let monitor = NiriGatherFixture.monitor(displayId: 114)
        let fixture = try NiriGatherFixture(
            prefix: "owner-reservation-inactive-space",
            monitors: [monitor],
            workspaces: [.init(name: "1", layoutType: .niri, monitor: monitor)]
        )
        let store = ExternalClaimStore(paths: ExternalClaimPaths(rootDirectory: root))
        let coordinator = ExternalClaimCoordinator(controller: fixture.controller, store: store)
        coordinator.setEnabled(true)
        defer {
            coordinator.setEnabled(false)
            ExternalClaimGate.shared.install(.empty)
            try? FileManager.default.removeItem(at: root)
        }
        let owner = getpid()
        let document = ExternalClaimDocument(
            session: try XCTUnwrap(coordinator.currentSession),
            producer: ExternalClaimProducerIdentity(
                id: UUID(), pid: owner,
                startTime: try XCTUnwrap(ExternalClaimStartTime.current(pid: owner)), name: "Test"
            ),
            generation: 1,
            windowOwnerReservations: [.init(token: UUID(), ownerPID: owner)]
        )
        try ExternalClaimFiles.writeAtomically(
            JSONEncoder().encode(document),
            to: store.claimPaths.claim(producerID: document.producer.id)
        )
        coordinator.applyAcceptedSnapshot(store.refreshNow())
        fixture.controller.externalClaimCoordinator = coordinator
        fixture.controller.workspaceManager.commitSpaceTopology(SpaceTopology(
            displays: [.init(
                displayIdentifier: "owner-reservation-test",
                spaceIds: [101, 102],
                currentSpaceId: 101
            )],
            activeSpaceId: 101
        ))
        let reservedWindow = WindowServerInfo(id: 999_999, pid: owner, level: 0, frame: .zero)
        XCTAssertTrue(fixture.controller.axEventHandler.shouldDeferCreateForInactiveNativeSpace(102))
        XCTAssertTrue(coordinator.claimsNewWindowAdmission(windowId: 999_999, ownerPID: owner))
        XCTAssertFalse(fixture.controller.axEventHandler.shouldDeferNewWindowForInactiveNativeSpace(
            999_999, spaceId: 102, windowInfo: reservedWindow
        ))
        let otherWindow = WindowServerInfo(id: 999_998, pid: owner + 1, level: 0, frame: .zero)
        XCTAssertTrue(fixture.controller.axEventHandler.shouldDeferNewWindowForInactiveNativeSpace(
            999_998, spaceId: 102, windowInfo: otherWindow
        ))
    }

    func testClaimedDwindleWindowLeavesLayoutAndWorkspaceModel() throws {
        let monitor = NiriGatherFixture.monitor(displayId: 112)
        let fixture = try NiriGatherFixture(
            prefix: "external-claim-hold-dwindle",
            monitors: [monitor],
            workspaces: [.init(name: "1", layoutType: .dwindle, monitor: monitor)]
        )
        let workspace = fixture.workspace("1")
        fixture.add([1, 2, 3], to: workspace)
        let token = fixture.token(2)
        XCTAssertNotNil(fixture.manager.entry(for: token))

        let (_, coordinator, root) = try applyWindowClaim(token: token, fixture: fixture)
        defer {
            coordinator.setEnabled(false)
            ExternalClaimGate.shared.install(.empty)
            try? FileManager.default.removeItem(at: root)
        }

        XCTAssertNil(fixture.manager.entry(for: token))
        XCTAssertNil(fixture.controller.dwindleEngine?.findNode(for: token, in: workspace))
        XCTAssertEqual(Set(fixture.manager.allEntries().map(\.token)), [fixture.token(1), fixture.token(3)])
        XCTAssertEqual(coordinator.heldWindow(for: token)?.originalState?.workspaceId, workspace)
        XCTAssertEqual(coordinator.heldWindowCount, 1)
    }
}
