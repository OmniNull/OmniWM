// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMExternalClaims

/// The synchronous read barrier for claim-sensitive decisions. The store
/// remains the source of truth; this gate only publishes an immutable snapshot.
final class ExternalClaimGate: @unchecked Sendable {
    static let shared = ExternalClaimGate()

    private let lock = NSLock()
    private var snapshotValue: ExternalClaimSnapshot = .empty

    func install(_ snapshot: ExternalClaimSnapshot) {
        lock.lock()
        snapshotValue = snapshot
        lock.unlock()
    }

    func snapshot() -> ExternalClaimSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return snapshotValue
    }

    func claims(displayID: UInt32, uuid: UUID?, mainDisplayID: UInt32?) -> Bool {
        guard displayID != mainDisplayID else { return false }
        return snapshot().claims(displayID: displayID, uuid: uuid)
    }

    func claims(windowID: UInt32, ownerPID: Int32) -> Bool {
        snapshot().claims(windowID: windowID, ownerPID: ownerPID)
    }
}
