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

private struct OwnerReservationProcess: Hashable, Sendable {
    let ownerPID: pid_t
    let startTime: ExternalClaimStartTime
}

// The synchronous read barrier for claim-sensitive decisions. The store
// remains the source of truth; this gate only publishes an immutable snapshot.
final class ExternalClaimGate: @unchecked Sendable {
    static let shared = ExternalClaimGate()

    private let lock = NSLock()
    private let processStartTime: @Sendable (pid_t) -> ExternalClaimStartTime?
    private var snapshotValue: ExternalClaimSnapshot = .empty
    private var reservedDisplayClaims: [ExternalClaimDisplay] = []
    private var parkingObstacles: [ExternalClaimParkingObstacle] = []
    private var boundWindows: [ExternalClaimWindowKey: AXWindowRef] = [:]
    private var pendingWindowKeys: Set<ExternalClaimWindowKey> = []
    /// Windows held on first admission by an owner reservation. Each key keeps
    /// the application launch it was admitted for so a reused PID cannot
    /// inherit the hold.
    private var ownerReservedWindows: [ExternalClaimWindowKey: OwnerReservationProcess] = [:]
    private var ownerReservationProcesses: [UUID: OwnerReservationProcess] = [:]
    private var observedOwnerReservationPIDs: [UUID: pid_t] = [:]
    private var usesResolvedWindows = false
    private var pendingSkyLightMoves: [UInt32: [PendingSkyLightMove]] = [:]

    init(
        processStartTime: @escaping @Sendable (pid_t) -> ExternalClaimStartTime? = {
            ExternalClaimStartTime.current(pid: $0)
        }
    ) {
        self.processStartTime = processStartTime
    }

    func install(
        _ snapshot: ExternalClaimSnapshot,
        reservedDisplays: [ExternalClaimDisplay] = [],
        parkingObstacles: [ExternalClaimParkingObstacle] = [],
        windowBindings: [ExternalClaimWindowKey: AXWindowRef]? = nil,
        pendingWindowKeys: Set<ExternalClaimWindowKey>? = nil
    ) {
        lock.lock()
        snapshotValue = snapshot
        let liveReservationTokens = Set(snapshot.windowOwnerReservations.map(\.token))
        observedOwnerReservationPIDs = observedOwnerReservationPIDs.filter {
            liveReservationTokens.contains($0.key)
        }
        var nextReservationProcesses: [UUID: OwnerReservationProcess] = [:]
        for reservation in snapshot.windowOwnerReservations {
            if let existing = ownerReservationProcesses[reservation.token],
               existing.ownerPID == reservation.ownerPID
            {
                nextReservationProcesses[reservation.token] = existing
            } else if observedOwnerReservationPIDs[reservation.token] != reservation.ownerPID {
                observedOwnerReservationPIDs[reservation.token] = reservation.ownerPID
                if let startTime = processStartTime(reservation.ownerPID) {
                    nextReservationProcesses[reservation.token] = OwnerReservationProcess(
                        ownerPID: reservation.ownerPID, startTime: startTime
                    )
                }
            }
        }
        ownerReservationProcesses = nextReservationProcesses
        let explicitWindowKeys = Set(snapshot.windows.map {
            ExternalClaimWindowKey(id: $0.id, ownerPID: $0.ownerPID)
        })
        ownerReservedWindows = ownerReservedWindows.filter { key, reserved in
            !explicitWindowKeys.contains(key)
                && nextReservationProcesses.values.contains(reserved)
                && processStartTime(reserved.ownerPID) == reserved.startTime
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
        if ownerReservedWindowIsActiveLocked(key) {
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
                || ownerReservedWindows.keys.contains {
                    $0.id == windowID && ownerReservedWindowIsActiveLocked($0)
                }
        }
        return snapshotValue.windows.contains { $0.id == windowID }
            || ownerReservedWindows.keys.contains {
                $0.id == windowID && ownerReservedWindowIsActiveLocked($0)
            }
    }

    func hasWindowClaims(ownerPID: pid_t) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if usesResolvedWindows {
            return boundWindows.keys.contains { $0.ownerPID == ownerPID }
                || pendingWindowKeys.contains { $0.ownerPID == ownerPID }
                || ownerReservedWindows.keys.contains {
                    $0.ownerPID == ownerPID && ownerReservedWindowIsActiveLocked($0)
                }
        }
        return snapshotValue.windows.contains { $0.ownerPID == ownerPID }
            || ownerReservedWindows.keys.contains {
                $0.ownerPID == ownerPID && ownerReservedWindowIsActiveLocked($0)
            }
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
            || ownerReservedWindows.keys.contains(where: ownerReservedWindowIsActiveLocked)
        guard hasWindowClaims else { return false }
        var ownerPID: pid_t = 0
        guard AXUIElementGetPid(window.element, &ownerPID) == .success else { return true }
        if usesResolvedWindows {
            let key = ExternalClaimWindowKey(id: UInt32(window.windowId), ownerPID: ownerPID)
            if let bound = boundWindows[key] {
                return sameAXWindowIdentity(bound, window)
            }
            return pendingWindowKeys.contains(key) || ownerReservedWindowIsActiveLocked(key)
        }
        return snapshotValue.claims(windowID: UInt32(window.windowId), ownerPID: ownerPID)
            || ownerReservedWindowIsActiveLocked(
                ExternalClaimWindowKey(id: UInt32(window.windowId), ownerPID: ownerPID)
            )
    }

    func claims(element: AXUIElement) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let hasWindowClaims = (usesResolvedWindows
            ? !boundWindows.isEmpty || !pendingWindowKeys.isEmpty
            : !snapshotValue.windows.isEmpty)
            || ownerReservedWindows.keys.contains(where: ownerReservedWindowIsActiveLocked)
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
            return pendingWindowKeys.contains(key) || ownerReservedWindowIsActiveLocked(key)
        }
        return snapshotValue.claims(windowID: windowID, ownerPID: ownerPID)
            || ownerReservedWindowIsActiveLocked(key)
    }

    func hasOwnerReservation(ownerPID: pid_t) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return ownerReservationProcessLocked(ownerPID: ownerPID) != nil
    }

    /// Hold the first admission of a window whose owner has an active owner
    /// reservation. Existing tracked windows are handled by their explicit
    /// claims, not by an owner reservation.
    func reserveNewWindowForOwner(_ window: AXWindowRef, ownerPID: pid_t) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let process = ownerReservationProcessLocked(ownerPID: ownerPID) else {
            return false
        }
        ownerReservedWindows[
            ExternalClaimWindowKey(id: UInt32(window.windowId), ownerPID: ownerPID)
        ] = process
        return true
    }

    func unresolvedOwnerReservationReason(token: UUID) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let reservation = snapshotValue.windowOwnerReservations.first(
            where: { $0.token == token }
        ) else { return nil }
        guard let reserved = ownerReservationProcesses[token],
              reserved.ownerPID == reservation.ownerPID,
              processStartTime(reservation.ownerPID) == reserved.startTime
        else {
            return "ownerInstanceUnavailable"
        }
        return nil
    }

    private func ownerReservationProcessLocked(ownerPID: pid_t) -> OwnerReservationProcess? {
        guard let current = processStartTime(ownerPID) else { return nil }
        return ownerReservationProcesses.values.first {
            $0.ownerPID == ownerPID && $0.startTime == current
        }
    }

    private func ownerReservedWindowIsActiveLocked(_ key: ExternalClaimWindowKey) -> Bool {
        guard let reserved = ownerReservedWindows[key],
              ownerReservationProcesses.values.contains(reserved)
        else { return false }
        return processStartTime(reserved.ownerPID) == reserved.startTime
    }

    func noteSkyLightMove(windowID: UInt32, targetOrigin: CGPoint) {
        lock.lock()
        let now = DispatchTime.now().uptimeNanoseconds
        pruneSkyLightMovesLocked(now: now)
        pendingSkyLightMoves[windowID] = [
            PendingSkyLightMove(origin: targetOrigin, recordedAt: now)
        ]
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
