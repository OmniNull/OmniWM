// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreLocation
import notify

@MainActor
final class PrivacyAccessWatch: NSObject, CLLocationManagerDelegate {
    private let changed: @MainActor () -> Void
    private let location = CLLocationManager()
    private var tokens: [Int32] = []

    init(_ changed: @escaping @MainActor () -> Void) {
        self.changed = changed
        super.init()
        location.delegate = self
        let services = [
            PrivacyAccess.listening, PrivacyAccess.screenCapture, PrivacyAccess.audioCapture, PrivacyAccess.bluetooth,
            "kTCCServiceCalendar", PrivacyAccess.allFiles
        ]
        for name in ["com.apple.tcc.access.changed"] + services.map({ "com.apple.TCC.\($0).authorization.changed" }) {
            var token = NOTIFY_TOKEN_INVALID
            notify_register_dispatch(name, &token, .main) { _ in MainActor.assumeIsolated(changed) }
            tokens.append(token)
        }
    }

    isolated deinit {
        location.delegate = nil
        for token in tokens where token != NOTIFY_TOKEN_INVALID { notify_cancel(token) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_: CLLocationManager) {
        MainActor.assumeIsolated { changed() }
    }
}
