// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import notify

@MainActor
final class PrivacyAccessWatch {
    private var token = NOTIFY_TOKEN_INVALID

    init(_ changed: @escaping @MainActor () -> Void) {
        notify_register_dispatch("com.apple.tcc.access.changed", &token, .main) { _ in
            MainActor.assumeIsolated(changed)
        }
    }

    isolated deinit {
        if token != NOTIFY_TOKEN_INVALID { notify_cancel(token) }
    }
}
