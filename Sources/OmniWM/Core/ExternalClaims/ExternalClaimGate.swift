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

struct ExternalClaimWindowKey: Hashable, Sendable {
    let id: UInt32
    let ownerPID: pid_t
}

/// The synchronous read barrier for claim-sensitive decisions. The store
/// remains the source of truth; this gate only publishes an immutable snapshot.
final class ExternalClaimGate: @unchecked Sendable {
    static let shared = ExternalClaimGate()

    private let lock = NSLock()
    private var snapshotValue: ExternalClaimSnapshot = .empty
    private var reservedDisplayClaims: [ExternalClaimDisplay] = []
    private var parkingObstacles: [ExternalClaimParkingObstacle] = []
    private var boundWindows: [ExternalClaimWindowKey: AXWindowRef] = [:]
    private var pendingWindowKeys: Set<ExternalClaimWindowKey> = []
    private var usesResolvedWindows = false

    func install(
        _ snapshot: ExternalClaimSnapshot,
        reservedDisplays: [ExternalClaimDisplay] = [],
        parkingObstacles: [ExternalClaimParkingObstacle] = [],
        windowBindings: [ExternalClaimWindowKey: AXWindowRef]? = nil,
        pendingWindowKeys: Set<ExternalClaimWindowKey>? = nil
    ) {
        lock.lock()
        snapshotValue = snapshot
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
        if usesResolvedWindows {
            let key = ExternalClaimWindowKey(id: windowID, ownerPID: ownerPID)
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
        }
        return snapshotValue.windows.contains { $0.id == windowID }
    }

    func hasWindowClaims(ownerPID: pid_t) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if usesResolvedWindows {
            return boundWindows.keys.contains { $0.ownerPID == ownerPID }
                || pendingWindowKeys.contains { $0.ownerPID == ownerPID }
        }
        return snapshotValue.windows.contains { $0.ownerPID == ownerPID }
    }

    func parkingObstacles(excluding excludedID: Monitor.ID? = nil) -> [ExternalClaimParkingObstacle] {
        lock.lock()
        defer { lock.unlock() }
        return parkingObstacles.filter { $0.id != excludedID }
    }

    func claims(window: AXWindowRef) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let hasWindowClaims = usesResolvedWindows
            ? !boundWindows.isEmpty || !pendingWindowKeys.isEmpty
            : !snapshotValue.windows.isEmpty
        guard hasWindowClaims else { return false }
        var ownerPID: pid_t = 0
        guard AXUIElementGetPid(window.element, &ownerPID) == .success else { return true }
        if usesResolvedWindows {
            let key = ExternalClaimWindowKey(id: UInt32(window.windowId), ownerPID: ownerPID)
            if let bound = boundWindows[key] {
                return sameAXWindowIdentity(bound, window)
            }
            return pendingWindowKeys.contains(key)
        }
        return snapshotValue.claims(windowID: UInt32(window.windowId), ownerPID: ownerPID)
    }

    func claims(element: AXUIElement) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let hasWindowClaims = usesResolvedWindows
            ? !boundWindows.isEmpty || !pendingWindowKeys.isEmpty
            : !snapshotValue.windows.isEmpty
        guard hasWindowClaims else { return false }
        var windowID: CGWindowID = 0
        guard _AXUIElementGetWindow(element, &windowID) == .success else { return true }
        var ownerPID: pid_t = 0
        guard AXUIElementGetPid(element, &ownerPID) == .success else { return true }
        if usesResolvedWindows {
            let key = ExternalClaimWindowKey(id: windowID, ownerPID: ownerPID)
            if let bound = boundWindows[key] {
                return sameAXWindowIdentity(
                    bound,
                    AXWindowRef(element: element, windowId: Int(windowID))
                )
            }
            return pendingWindowKeys.contains(key)
        }
        return snapshotValue.claims(windowID: windowID, ownerPID: ownerPID)
    }
}
