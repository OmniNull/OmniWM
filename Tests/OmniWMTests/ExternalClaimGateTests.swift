// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import OmniWMExternalClaims
import Synchronization
import XCTest

final class ExternalClaimGateTests: XCTestCase {
    private func snapshot(
        displays: [ExternalClaimDisplay] = [],
        windows: [ExternalClaimWindow] = [],
        windowOwnerReservations: [ExternalClaimWindowOwnerReservation] = []
    ) -> ExternalClaimSnapshot {
        let producer = ExternalClaimProducerState(
            identity: ExternalClaimProducerIdentity(
                id: UUID(),
                pid: getpid(),
                startTime: ExternalClaimStartTime(seconds: 1, microseconds: 2)
            ),
            generation: 1,
            displayReservations: [],
            displays: displays,
            windows: windows,
            windowOwnerReservations: windowOwnerReservations
        )
        return ExternalClaimSnapshot(revision: 1, producers: [producer])
    }

    func testDisplayClaimsMatchUUIDAndNeverExcludeMainDisplay() {
        let uuid = UUID()
        let gate = ExternalClaimGate()
        gate.install(snapshot(displays: [ExternalClaimDisplay(id: 42, uuid: uuid)]))

        XCTAssertTrue(gate.claims(displayID: 42, uuid: uuid, mainDisplayID: 1))
        XCTAssertFalse(gate.claims(displayID: 42, uuid: nil, mainDisplayID: 1))
        XCTAssertFalse(gate.claims(displayID: 42, uuid: UUID(), mainDisplayID: 1))
        XCTAssertFalse(gate.claims(displayID: 43, uuid: uuid, mainDisplayID: 1))
        XCTAssertFalse(gate.claims(displayID: 42, uuid: uuid, mainDisplayID: 42))
    }

    func testOmittedDisplayUUIDDoesNotMatchAKnownUUID() {
        let gate = ExternalClaimGate()
        gate.install(snapshot(displays: [ExternalClaimDisplay(id: 42)]))

        XCTAssertFalse(gate.claims(displayID: 42, uuid: UUID(), mainDisplayID: 1))
        XCTAssertTrue(gate.claims(displayID: 42, uuid: nil, mainDisplayID: 1))
    }

    func testWindowClaimsRequireMatchingOwner() {
        let gate = ExternalClaimGate()
        gate.install(snapshot(windows: [ExternalClaimWindow(id: 9001, ownerPID: 8123)]))

        XCTAssertTrue(gate.claims(windowID: 9001, ownerPID: 8123))
        XCTAssertFalse(gate.claims(windowID: 9001, ownerPID: 8124))
        XCTAssertFalse(gate.claims(windowID: 9002, ownerPID: 8123))
        XCTAssertTrue(gate.claimsAnyWindow(windowID: 9001))
        XCTAssertTrue(gate.hasWindowClaims(ownerPID: 8123))
        XCTAssertFalse(gate.hasWindowClaims(ownerPID: 8124))
    }

    func testInstallingEmptySnapshotClearsGuards() {
        let gate = ExternalClaimGate()
        gate.install(snapshot(windows: [ExternalClaimWindow(id: 1, ownerPID: 2)]))
        XCTAssertTrue(gate.claims(windowID: 1, ownerPID: 2))
        gate.install(.empty)
        XCTAssertFalse(gate.claims(windowID: 1, ownerPID: 2))
        XCTAssertFalse(gate.claimsAnyWindow(windowID: 1))
        XCTAssertFalse(gate.hasWindowClaims(ownerPID: 2))
    }

    func testWindowOwnerReservationHoldsAFirstAdmissionOnly() {
        let owner = getpid()
        let reservation = ExternalClaimWindowOwnerReservation(token: UUID(), ownerPID: owner)
        let gate = ExternalClaimGate()
        gate.install(
            snapshot(windowOwnerReservations: [reservation]),
            windowBindings: [:],
            pendingWindowKeys: []
        )
        let window = AXWindowRef(
            element: AXUIElementCreateApplication(owner), windowId: 101
        )
        XCTAssertTrue(gate.hasOwnerReservation(ownerPID: owner))
        XCTAssertFalse(gate.hasOwnerReservation(ownerPID: owner + 1))
        // An already-tracked window is not swept into a reservation.
        XCTAssertFalse(gate.claims(window: window))
        XCTAssertFalse(gate.reserveNewWindowForOwner(window, ownerPID: owner + 1))
        XCTAssertTrue(gate.reserveNewWindowForOwner(window, ownerPID: owner))
        XCTAssertTrue(gate.claims(window: window))
        XCTAssertTrue(gate.claims(windowID: 101, ownerPID: owner))
        XCTAssertTrue(gate.claimsAnyWindow(windowID: 101))
        XCTAssertTrue(gate.hasWindowClaims(ownerPID: owner))
        XCTAssertFalse(gate.claims(windowID: 102, ownerPID: owner))

        gate.install(
            snapshot(windowOwnerReservations: [reservation]),
            windowBindings: [:],
            pendingWindowKeys: []
        )
        XCTAssertTrue(gate.claims(windowID: 101, ownerPID: owner))
        gate.install(.empty, windowBindings: [:], pendingWindowKeys: [])
        XCTAssertFalse(gate.claims(windowID: 101, ownerPID: owner))
        XCTAssertFalse(gate.claimsAnyWindow(windowID: 101))
        XCTAssertFalse(gate.hasWindowClaims(ownerPID: owner))
        XCTAssertFalse(gate.hasOwnerReservation(ownerPID: owner))
    }

    func testOwnerReservationDoesNotSurviveApplicationPIDReuse() {
        let owner = getpid()
        let startTime = Mutex(ExternalClaimStartTime(seconds: 1, microseconds: 2))
        let gate = ExternalClaimGate { _ in startTime.withLock { $0 } }
        let reservation = ExternalClaimWindowOwnerReservation(token: UUID(), ownerPID: owner)
        gate.install(
            snapshot(windowOwnerReservations: [reservation]),
            windowBindings: [:], pendingWindowKeys: []
        )
        let window = AXWindowRef(
            element: AXUIElementCreateApplication(owner), windowId: 101
        )
        XCTAssertTrue(gate.reserveNewWindowForOwner(window, ownerPID: owner))
        XCTAssertTrue(gate.claims(window: window))

        startTime.withLock { $0 = ExternalClaimStartTime(seconds: 1, microseconds: 3) }
        XCTAssertFalse(gate.hasOwnerReservation(ownerPID: owner))
        XCTAssertFalse(gate.claims(window: window))
        XCTAssertFalse(gate.claims(windowID: 101, ownerPID: owner))
        XCTAssertFalse(gate.claimsAnyWindow(windowID: 101))
        XCTAssertFalse(gate.hasWindowClaims(ownerPID: owner))
        XCTAssertFalse(gate.reserveNewWindowForOwner(
            AXWindowRef(element: AXUIElementCreateApplication(owner), windowId: 102),
            ownerPID: owner
        ))
        XCTAssertEqual(
            gate.unresolvedOwnerReservationReason(token: reservation.token),
            "ownerInstanceUnavailable"
        )
    }

    func testOwnerReservationDoesNotBindAProcessThatStartsAfterItWasRefused() {
        let owner = getpid()
        let startTime = Mutex<ExternalClaimStartTime?>(nil)
        let gate = ExternalClaimGate { _ in startTime.withLock { $0 } }
        let reservation = ExternalClaimWindowOwnerReservation(token: UUID(), ownerPID: owner)
        let claim = snapshot(windowOwnerReservations: [reservation])
        gate.install(claim, windowBindings: [:], pendingWindowKeys: [])
        XCTAssertFalse(gate.hasOwnerReservation(ownerPID: owner))
        XCTAssertEqual(
            gate.unresolvedOwnerReservationReason(token: reservation.token),
            "ownerInstanceUnavailable"
        )

        startTime.withLock { $0 = ExternalClaimStartTime(seconds: 1, microseconds: 2) }
        gate.install(claim, windowBindings: [:], pendingWindowKeys: [])
        XCTAssertFalse(gate.hasOwnerReservation(ownerPID: owner))
        XCTAssertFalse(gate.reserveNewWindowForOwner(
            AXWindowRef(element: AXUIElementCreateApplication(owner), windowId: 101),
            ownerPID: owner
        ))
    }

    func testExplicitClaimEndsTheReservationDerivedHoldOnly() {
        let owner = getpid()
        let reservation = ExternalClaimWindowOwnerReservation(token: UUID(), ownerPID: owner)
        let window = AXWindowRef(
            element: AXUIElementCreateApplication(owner), windowId: 101
        )
        let key = ExternalClaimWindowKey(id: 101, ownerPID: owner)
        let gate = ExternalClaimGate()
        gate.install(
            snapshot(windowOwnerReservations: [reservation]),
            windowBindings: [:], pendingWindowKeys: []
        )
        XCTAssertTrue(gate.reserveNewWindowForOwner(window, ownerPID: owner))

        gate.install(
            snapshot(
                windows: [ExternalClaimWindow(id: 101, ownerPID: owner)],
                windowOwnerReservations: [reservation]
            ),
            windowBindings: [key: window], pendingWindowKeys: []
        )
        gate.install(
            snapshot(windowOwnerReservations: [reservation]),
            windowBindings: [:], pendingWindowKeys: []
        )

        XCTAssertFalse(gate.claims(windowID: 101, ownerPID: owner))
        XCTAssertTrue(gate.hasOwnerReservation(ownerPID: owner))
        XCTAssertTrue(gate.reserveNewWindowForOwner(
            AXWindowRef(element: AXUIElementCreateApplication(owner), windowId: 102),
            ownerPID: owner
        ))
    }

    func testResolvedWindowBindingsAndPendingKeysControlTheGate() {
        let key = ExternalClaimWindowKey(id: 42, ownerPID: getpid())
        let element = AXUIElementCreateApplication(getpid())
        let bound = AXWindowRef(element: element, windowId: 42)
        let gate = ExternalClaimGate()
        gate.install(
            snapshot(windows: [ExternalClaimWindow(id: 42, ownerPID: getpid())]),
            windowBindings: [key: bound],
            pendingWindowKeys: []
        )
        XCTAssertTrue(gate.claims(windowID: 42, ownerPID: getpid()))
        XCTAssertFalse(gate.claims(windowID: 43, ownerPID: getpid()))

        gate.install(.empty, windowBindings: [:], pendingWindowKeys: [key])
        XCTAssertTrue(gate.claims(windowID: 42, ownerPID: getpid()))
        XCTAssertTrue(gate.claimsAnyWindow(windowID: 42))

        gate.install(.empty, windowBindings: [:], pendingWindowKeys: [])
        XCTAssertFalse(gate.claims(windowID: 42, ownerPID: getpid()))
        XCTAssertFalse(gate.claimsAnyWindow(windowID: 42))
    }

    func testResolvedReservationDisplaysParticipateInTheGate() {
        let uuid = UUID()
        let gate = ExternalClaimGate()
        gate.install(.empty, reservedDisplays: [ExternalClaimDisplay(id: 42, uuid: uuid)])
        XCTAssertTrue(gate.claims(displayID: 42, uuid: uuid, mainDisplayID: 1))
        XCTAssertFalse(gate.claims(displayID: 42, uuid: uuid, mainDisplayID: 42))
        gate.install(.empty)
        XCTAssertFalse(gate.claims(displayID: 42, uuid: uuid, mainDisplayID: 1))
    }

    func testExternalClaimsSettingDefaultsOffAndRoundTrips() throws {
        var export = SettingsExport.defaults()
        XCTAssertFalse(export.externalClaimsEnabled)
        export.externalClaimsEnabled = true
        let data = try SettingsLuauDocument.initialSource(export)
        XCTAssertEqual(try SettingsLuauFixture.decode(data).externalClaimsEnabled, true)
    }

    func testParkingAvoidsClaimedRawDisplayRemovedFromEligibleMonitors() {
        let laptop = HiddenPlacementMonitorContext(
            id: Monitor.ID(displayId: 901),
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 760)
        )
        let claimed = HiddenPlacementMonitorContext(
            id: Monitor.ID(displayId: 902),
            frame: CGRect(x: 1200, y: 0, width: 1200, height: 800),
            visibleFrame: CGRect(x: 1200, y: 0, width: 1200, height: 760)
        )
        let gate = ExternalClaimGate.shared
        gate.install(.empty, parkingObstacles: [
            ExternalClaimParkingObstacle(id: claimed.id, frame: claimed.frame)
        ])
        defer { gate.install(.empty) }
        let size = CGSize(width: 400, height: 500)
        let placement = HiddenWindowPlacementResolver(monitor: laptop, monitors: [laptop]).placement(
            for: size,
            requestedEdge: .maximum,
            orthogonalOrigin: 100,
            baseReveal: 1,
            orientation: .horizontal
        )
        XCTAssertFalse(placement.frame(for: size).intersects(claimed.frame))
    }

    func testLowestAXMutationPrimitivesSuppressAClaimedWindow() {
        let pid = getpid()
        let token = WindowToken(pid: pid, windowId: 999)
        let axRef = AXWindowRef(
            element: AXUIElementCreateApplication(pid), windowId: token.windowId
        )
        let gate = ExternalClaimGate.shared
        gate.install(.empty, windowBindings: [
            ExternalClaimWindowKey(id: UInt32(token.windowId), ownerPID: pid): axRef
        ], pendingWindowKeys: [])
        defer { gate.install(.empty) }

        let result = AXWindowService.setFrame(axRef, frame: .zero, verify: false)
        XCTAssertEqual(result.failureReason, .suppressed)
        XCTAssertFalse(AXWindowService.unminimize(axRef))
        XCTAssertFalse(AXWindowService.setNativeFullscreen(axRef, fullscreen: true))
        XCTAssertFalse(deactivateSameAppWindow(pid: pid, windowId: UInt32(token.windowId)))
        XCTAssertFalse(activateAndFocusSameAppWindow(
            pid: pid, windowId: UInt32(token.windowId), windowRef: axRef.element
        ))
        focusWindow(pid: pid, windowId: UInt32(token.windowId))
    }

    func testSubmittedSkyLightMoveWaitsForMatchingObservedBounds() {
        let gate = ExternalClaimGate()
        gate.noteSkyLightMove(windowID: 42, targetOrigin: CGPoint(x: 10, y: 20))
        XCTAssertFalse(gate.skyLightMoveIsSettled(windowID: 42, observedBounds: nil))
        XCTAssertFalse(gate.skyLightMoveIsSettled(
            windowID: 42, observedBounds: CGRect(x: 0, y: 0, width: 100, height: 100)
        ))
        XCTAssertTrue(gate.skyLightMoveIsSettled(
            windowID: 42, observedBounds: CGRect(x: 10.4, y: 20.4, width: 100, height: 100)
        ))
        XCTAssertTrue(gate.skyLightMoveIsSettled(windowID: 42, observedBounds: nil))
    }

    func testNewerSkyLightTargetSupersedesAnUnobservedMove() {
        let gate = ExternalClaimGate()
        gate.noteSkyLightMove(windowID: 42, targetOrigin: CGPoint(x: 10, y: 20))
        gate.noteSkyLightMove(windowID: 42, targetOrigin: CGPoint(x: 30, y: 40))

        XCTAssertFalse(gate.skyLightMoveIsSettled(
            windowID: 42, observedBounds: CGRect(x: 10, y: 20, width: 100, height: 100)
        ))
        XCTAssertTrue(gate.skyLightMoveIsSettled(
            windowID: 42, observedBounds: CGRect(x: 30, y: 40, width: 100, height: 100)
        ))
    }
}
