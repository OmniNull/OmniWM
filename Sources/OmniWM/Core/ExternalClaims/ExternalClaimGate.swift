// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import CoreGraphics
import Dispatch
import Foundation
import OmniWMExternalClaims

struct ExternalClaimParkingObstacle: Equatable, Sendable {
    let id: Monitor.ID
    let frame: CGRect
}

struct ExternalClaimWindowKey: Hashable, Sendable {
    let id: UInt32
    let ownerPID: pid_t
}

private struct PendingSkyLightMove {
    let origin: CGPoint
    let recordedAt: UInt64
}

// The synchronous read barrier for claim-sensitive decisions. The store
// remains the source of truth; this gate only publishes an immutable snapshot.
final class ExternalClaimGate: @unchecked Sendable {
    static let shared = ExternalClaimGate()

    private let lock = NSLock()
    private var snapshotValue: ExternalClaimSnapshot = .empty
    private var reservedDisplayClaims: [ExternalClaimDisplay] = []
    private var parkingObstacles: [ExternalClaimParkingObstacle] = []
    private var boundWindows: [ExternalClaimWindowKey: AXWindowRef] = [:]
    private var pendingWindowKeys: Set<ExternalClaimWindowKey> = []
    /// Windows held on first admission by an owner reservation. The owner
    /// reservation stays here until its snapshot disappears, then an explicit
    /// window claim, or release like any other held window.
    private var ownerReservedWindowKeys: Set<ExternalClaimWindowKey> = []
    private var usesResolvedWindows = false
    private var pendingSkyLightMoves: [UInt32: [PendingSkyLightMove]] = [:]

    func install(
        _ snapshot: ExternalClaimSnapshot,
        reservedDisplays: [ExternalClaimDisplay] = [],
        parkingObstacles: [ExternalClaimParkingObstacle] = [],
        windowBindings: [ExternalClaimWindowKey: AXWindowRef]? = nil,
        pendingWindowKeys: Set<ExternalClaimWindowKey>? = nil
    ) {
        lock.lock()
        snapshotValue = snapshot
        let reservedOwners = Set(snapshot.windowOwnerReservations.map(\.ownerPID))
        ownerReservedWindowKeys = ownerReservedWindowKeys.filter {
            reservedOwners.contains($0.ownerPID)
        }
        reservedDisplayClaims = reservedDisplays
        self.parkingObstacles = parkingObstacles
        if let windowBindings {
            usesResolvedWindows = true
            boundWindows = windowBindings
            self.pendingWindowKeys = pendingWindowKeys ?? []
        } else {
            usesResolvedWindows = false
            boundWindows = [:]
            self.pendingWindowKeys = []
        }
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
        lock.lock()
        defer { lock.unlock() }
        let key = ExternalClaimWindowKey(id: windowID, ownerPID: ownerPID)
        if ownerReservedWindowKeys.contains(key) {
            return true
        }
        if usesResolvedWindows {
            return boundWindows[key] != nil || pendingWindowKeys.contains(key)
        }
        return snapshotValue.claims(windowID: windowID, ownerPID: ownerPID)
    }

    func claimsAnyWindow(windowID: UInt32) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if usesResolvedWindows {
            return boundWindows.keys.contains { $0.id == windowID }
                || pendingWindowKeys.contains { $0.id == windowID }
                || ownerReservedWindowKeys.contains { $0.id == windowID }
        }
        return snapshotValue.windows.contains { $0.id == windowID }
            || ownerReservedWindowKeys.contains { $0.id == windowID }
    }

    func hasWindowClaims(ownerPID: pid_t) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if usesResolvedWindows {
            return boundWindows.keys.contains { $0.ownerPID == ownerPID }
                || pendingWindowKeys.contains { $0.ownerPID == ownerPID }
                || ownerReservedWindowKeys.contains { $0.ownerPID == ownerPID }
        }
        return snapshotValue.windows.contains { $0.ownerPID == ownerPID }
            || ownerReservedWindowKeys.contains { $0.ownerPID == ownerPID }
    }

    func parkingObstacles(excluding excludedID: Monitor.ID? = nil) -> [ExternalClaimParkingObstacle] {
        lock.lock()
        defer { lock.unlock() }
        return parkingObstacles.filter { $0.id != excludedID }
    }

    func claims(window: AXWindowRef) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let hasWindowClaims = (usesResolvedWindows
            ? !boundWindows.isEmpty || !pendingWindowKeys.isEmpty
            : !snapshotValue.windows.isEmpty)
            || !ownerReservedWindowKeys.isEmpty
        guard hasWindowClaims else { return false }
        var ownerPID: pid_t = 0
        guard AXUIElementGetPid(window.element, &ownerPID) == .success else { return true }
        if usesResolvedWindows {
            let key = ExternalClaimWindowKey(id: UInt32(window.windowId), ownerPID: ownerPID)
            if let bound = boundWindows[key] {
                return sameAXWindowIdentity(bound, window)
            }
            return pendingWindowKeys.contains(key) || ownerReservedWindowKeys.contains(key)
        }
        return snapshotValue.claims(windowID: UInt32(window.windowId), ownerPID: ownerPID)
            || ownerReservedWindowKeys.contains(
                ExternalClaimWindowKey(id: UInt32(window.windowId), ownerPID: ownerPID)
            )
    }

    func claims(element: AXUIElement) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let hasWindowClaims = (usesResolvedWindows
            ? !boundWindows.isEmpty || !pendingWindowKeys.isEmpty
            : !snapshotValue.windows.isEmpty)
            || !ownerReservedWindowKeys.isEmpty
        guard hasWindowClaims else { return false }
        var windowID: CGWindowID = 0
        guard _AXUIElementGetWindow(element, &windowID) == .success else { return true }
        var ownerPID: pid_t = 0
        guard AXUIElementGetPid(element, &ownerPID) == .success else { return true }
        let key = ExternalClaimWindowKey(id: windowID, ownerPID: ownerPID)
        if usesResolvedWindows {
            if let bound = boundWindows[key] {
                return sameAXWindowIdentity(
                    bound,
                    AXWindowRef(element: element, windowId: Int(windowID))
                )
            }
            return pendingWindowKeys.contains(key) || ownerReservedWindowKeys.contains(key)
        }
        return snapshotValue.claims(windowID: windowID, ownerPID: ownerPID)
            || ownerReservedWindowKeys.contains(key)
    }

    func hasOwnerReservation(ownerPID: pid_t) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return snapshotValue.windowOwnerReservations.contains { $0.matches(ownerPID: ownerPID) }
    }

    /// Hold the first admission of a window whose owner has an active owner
    /// reservation. Existing tracked windows are handled by their explicit
    /// claims, not by an owner reservation.
    func reserveNewWindowForOwner(_ window: AXWindowRef, ownerPID: pid_t) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard snapshotValue.windowOwnerReservations.contains(where: { $0.matches(ownerPID: ownerPID) })
        else { return false }
        ownerReservedWindowKeys.insert(
            ExternalClaimWindowKey(id: UInt32(window.windowId), ownerPID: ownerPID)
        )
        return true
    }

    func noteSkyLightMove(windowID: UInt32, targetOrigin: CGPoint) {
        lock.lock()
        let now = DispatchTime.now().uptimeNanoseconds
        pruneSkyLightMovesLocked(now: now)
        pendingSkyLightMoves[windowID, default: []].append(
            PendingSkyLightMove(origin: targetOrigin, recordedAt: now)
        )
        lock.unlock()
    }

    func skyLightMoveIsSettled(windowID: UInt32, observedBounds: CGRect?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        pruneSkyLightMovesLocked(now: DispatchTime.now().uptimeNanoseconds)
        guard var targets = pendingSkyLightMoves[windowID], !targets.isEmpty else { return true }
        if let observedBounds {
            targets.removeAll {
                abs($0.origin.x - observedBounds.minX) <= 1
                    && abs($0.origin.y - observedBounds.minY) <= 1
            }
            if targets.isEmpty {
                pendingSkyLightMoves.removeValue(forKey: windowID)
                return true
            }
            pendingSkyLightMoves[windowID] = targets
        }
        return false
    }

    private func pruneSkyLightMovesLocked(now: UInt64) {
        pendingSkyLightMoves = pendingSkyLightMoves.compactMapValues { moves in
            let fresh = moves.filter { now &- $0.recordedAt <= 5_000_000_000 }
            return fresh.isEmpty ? nil : fresh
        }
    }
}
