// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum AudioCapturePermission {
    private typealias Request = @convention(c) (
        CFString,
        CFDictionary?,
        @escaping @convention(block) @Sendable (Bool) -> Void
    )
        -> Void

    private static let library = "/System/Library/PrivateFrameworks/TCC.framework/TCC"

    private static let requestAccess: Request? = dlopen(library, RTLD_LAZY)
        .flatMap { dlsym($0, "TCCAccessRequest") }
        .map { unsafeBitCast($0, to: Request.self) }

    static var status: AppVolumeAccess? {
        switch PrivacyAccess.current(for: PrivacyAccess.audioCapture) {
        case .granted: .granted
        case .denied: .denied
        case .unknown: .unknown
        case nil: nil
        }
    }

    static func request(_ answered: @escaping @Sendable (Bool) -> Void) -> Bool {
        guard let requestAccess else { return false }
        requestAccess(PrivacyAccess.audioCapture as CFString, nil, answered)
        return true
    }
}
