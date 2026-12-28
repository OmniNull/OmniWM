// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
final class PowerStateListener {
    private let token: any NSObjectProtocol

    init(_ changed: @escaping @MainActor @Sendable () -> Void) {
        token = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated(changed) }
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(token)
    }
}
