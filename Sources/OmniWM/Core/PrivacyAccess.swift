// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

enum PrivacyAccess: Int32 {
    case granted
    case denied
    case unknown

    private static let screenCapture = "kTCCServiceScreenCapture"
    static let audioCapture = "kTCCServiceAudioCapture"

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32

    private static let preflight: Preflight? = dlopen(
        "/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY
    )
    .flatMap { dlsym($0, "TCCAccessPreflight") }
    .map { unsafeBitCast($0, to: Preflight.self) }

    static var allowsScreenCapture: Bool {
        current(for: screenCapture).map { $0 == .granted } ?? CGPreflightScreenCaptureAccess()
    }

    static func current(for service: String) -> PrivacyAccess? {
        preflight.map { PrivacyAccess(rawValue: $0(service as CFString, nil)) ?? .unknown }
    }
}
