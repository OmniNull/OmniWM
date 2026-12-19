// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import CoreGraphics
import Foundation
import OmniWMExternalClaims

struct ExternalClaimParkingObstacle: Equatable, Sendable {
    let id: Monitor.ID
    let frame: CGRect
}

/// The synchronous read barrier for claim-sensitive decisions. The store
/// remains the source of truth; this gate only publishes an immutable snapshot.
final class ExternalClaimGate: @unchecked Sendable {
    static let shared = ExternalClaimGate()

    private let lock = NSLock()
    private var snapshotValue: ExternalClaimSnapshot = .empty
    private var reservedDisplayClaims: [ExternalClaimDisplay] = []
    private var parkingObstacles: [ExternalClaimParkingObstacle] = []

    func install(
        _ snapshot: ExternalClaimSnapshot,
        reservedDisplays: [ExternalClaimDisplay] = [],
        parkingObstacles: [ExternalClaimParkingObstacle] = []
    ) {
        lock.lock()
        snapshotValue = snapshot
        reservedDisplayClaims = reservedDisplays
        self.parkingObstacles = parkingObstacles
        lock.unlock()
    }

    func snapshot() -> ExternalClaimSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return snapshotValue
    }

    func claims(displayID: UInt32, uuid: UUID?, mainDisplayID: UInt32?) -> Bool {
        guard displayID != mainDisplayID else { return false }
        lock.lock()
        defer { lock.unlock() }
        return snapshotValue.claims(displayID: displayID, uuid: uuid)
            || reservedDisplayClaims.contains { $0.matches(id: displayID, uuid: uuid) }
    }

    func claims(windowID: UInt32, ownerPID: Int32) -> Bool {
        snapshot().claims(windowID: windowID, ownerPID: ownerPID)
    }

    func claimsAnyWindow(windowID: UInt32) -> Bool {
        snapshot().windows.contains { $0.id == windowID }
    }

    func hasWindowClaims(ownerPID: pid_t) -> Bool {
        snapshot().windows.contains { $0.ownerPID == ownerPID }
    }

    func parkingObstacles(excluding excludedID: Monitor.ID? = nil) -> [ExternalClaimParkingObstacle] {
        lock.lock()
        defer { lock.unlock() }
        return parkingObstacles.filter { $0.id != excludedID }
    }

    func claims(window: AXWindowRef) -> Bool {
        claims(element: window.element)
    }

    func claims(element: AXUIElement) -> Bool {
        guard !snapshot().windows.isEmpty else { return false }
        var windowID: CGWindowID = 0
        guard _AXUIElementGetWindow(element, &windowID) == .success else { return true }
        var ownerPID: pid_t = 0
        guard AXUIElementGetPid(element, &ownerPID) == .success else { return true }
        return claims(windowID: windowID, ownerPID: ownerPID)
    }
}
