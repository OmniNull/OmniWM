// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Synchronization

enum SyntheticClickAcknowledgement {
    private static let namespace: Int64 = 0x4F6D_574D << 32
    private static let issued = Atomic<Int64>(0)
    private static let pending = Atomic<Int>(0)
    private static let waiters = Mutex<[Int64: CheckedContinuation<Bool, Never>]>([:])

    static func tag() -> Int64 {
        namespace | (issued.add(1, ordering: .relaxed).newValue & 0xFFFF_FFFF)
    }

    static func observe(_ event: CGEvent) {
        guard pending.load(ordering: .acquiring) > 0 else { return }
        let tag = event.getIntegerValueField(.eventSourceUserData)
        guard tag & ~0xFFFF_FFFF == namespace else { return }
        resolve(tag, delivered: true)
    }

    @MainActor
    static func deliver(
        _ tag: Int64,
        until expired: @escaping @Sendable () async -> Void,
        post: () -> Void
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            waiters.withLock { $0[tag] = continuation }
            pending.add(1, ordering: .releasing)
            post()
            Task {
                await expired()
                resolve(tag, delivered: false)
            }
        }
    }

    private static func resolve(_ tag: Int64, delivered: Bool) {
        guard let continuation = waiters.withLock({ $0.removeValue(forKey: tag) }) else { return }
        pending.subtract(1, ordering: .releasing)
        continuation.resume(returning: delivered)
    }
}
