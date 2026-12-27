// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

enum VirtualDisplayDetector {
    private typealias CreateInfo = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?

    private static let appleVendor: UInt32 = 0x6161_706C

    private static let createInfo: CreateInfo? = dlopen(
        "/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY
    ).flatMap { dlsym($0, "CoreDisplay_DisplayCreateInfoDictionary") }.map {
        unsafeBitCast($0, to: CreateInfo.self)
    }

    static func isVirtual(_ displayId: CGDirectDisplayID) -> Bool {
        guard let info = createInfo?(displayId)?.takeRetainedValue() as? [String: Any] else { return false }
        return isVirtual(info: info, vendor: CGDisplayVendorNumber(displayId))
    }

    static func isVirtual(info: [String: Any], vendor: UInt32) -> Bool {
        info["kCGDisplayIsVirtualDevice"] as? Bool == true && info["kCGDisplayIsAirPlay"] as? Bool != true
            && vendor != appleVendor
    }
}
