// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

enum PrivacyAccess: Int32 {
    case granted
    case denied
    case unknown

    static let screenCapture = "kTCCServiceScreenCapture"
    static let audioCapture = "kTCCServiceAudioCapture"
    static let allFiles = "kTCCServiceSystemPolicyAllFiles"
    static let bluetooth = "kTCCServiceBluetoothAlways"
    static let listening = "kTCCServiceListenEvent"

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
    private typealias Listing = @convention(c) (CFString) -> UInt64
    private typealias CodeStatus = @convention(c) (pid_t, UInt32, UnsafeMutableRawPointer, Int) -> Int32

    private static let preflight = function("TCCAccessPreflight", as: Preflight.self)
    private static let listing = function("tcc_authorization_preflight", as: Listing.self)

    static let questionsAreBlocked: Bool = {
        let statusOperation: UInt32 = 0, platformBinary: UInt32 = 0x0400_0000
        var flags: UInt32 = 0
        guard let status = function("csops", as: CodeStatus.self),
              status(getpid(), statusOperation, &flags, MemoryLayout<UInt32>.size) == 0
        else { return false }
        return flags & platformBinary != 0
    }()

    static var allowsScreenCapture: Bool {
        (current(for: screenCapture).map { $0 == .granted } ?? CGPreflightScreenCaptureAccess())
            && listed(for: screenCapture) != .denied
    }

    static func current(for service: String) -> PrivacyAccess? {
        preflight.map { PrivacyAccess(rawValue: $0(service as CFString, nil)) ?? .unknown }
    }

    static func listed(for service: String) -> PrivacyAccess? {
        listing.map { ask in
            switch ask(service as CFString) {
            case 0: .denied
            case 2: .granted
            default: .unknown
            }
        }
    }

    private static func function<Function>(_ name: String, as _: Function.Type) -> Function? {
        dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY)
            .flatMap { dlsym($0, name) }
            .map { unsafeBitCast($0, to: Function.self) }
    }
}

enum PrivacyAnswer {
    case granted, denied, unknown, afterRestart

    init(here: PrivacyAccess, listed: PrivacyAccess?, comesFromSettings: Bool = true) {
        self = switch (here, listed) {
        case (.granted, .denied): .denied
        case (.granted, _): .granted
        case (.unknown, .granted) where !comesFromSettings: .granted
        case (.unknown, .denied) where !comesFromSettings: .denied
        case (_, .granted): .afterRestart
        case (.denied, _): .denied
        default: .unknown
        }
    }
}
