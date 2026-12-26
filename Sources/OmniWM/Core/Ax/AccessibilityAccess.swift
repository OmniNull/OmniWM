// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@preconcurrency import ApplicationServices
import Foundation

enum AccessibilityAccess {
    static let allApps: (option: String, target: String)? = {
        guard let option = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let target = constant("kAXTrustedCheckTargetAllApplications")
        else { return nil }
        return (option, target)
    }()

    static var isGranted: Bool {
        AXIsProcessTrustedWithOptions(options(prompts: false))
    }

    static func request() {
        _ = AXIsProcessTrustedWithOptions(options(prompts: true))
    }

    static func options(prompts: Bool) -> CFDictionary {
        var options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompts]
        if let allApps { options[allApps.option] = allApps.target }
        return options as CFDictionary
    }

    private static func constant(_ name: String) -> String? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
            .map { $0.assumingMemoryBound(to: CFString.self).pointee as String }
    }
}
