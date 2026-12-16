// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation

struct AppAXEnhancedUITiming {
    let probeNs: UInt64
    var disableNs: UInt64
    var restoreNs: UInt64
}

struct AppAXEnhancedUIOperations: Sendable {
    static var enhancedUIKey: CFString {
        "AXEnhancedUserInterface" as CFString
    }

    let read: @Sendable (AXUIElement, CFString) -> Bool?
    let write: @Sendable (AXUIElement, CFString, Bool) -> AXError

    static let live = Self(
        read: { axApp, key in
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, key, &value) == .success else {
                return nil
            }
            return value as? Bool
        },
        write: { axApp, key, enabled in
            AXUIElementSetAttributeValue(
                axApp,
                key,
                enabled ? kCFBooleanTrue : kCFBooleanFalse
            )
        }
    )
}

final class AppAXEnhancedUISession {
    struct Acquisition {
        let wasEnabled: Bool
        var timing: AppAXEnhancedUITiming
    }

    let element: AXUIElement
    private let cache: LockedEnhancedUIStateMap
    private let operations: AppAXEnhancedUIOperations
    private var disabledAtActivation: UInt64?
    private var owesRestore = false

    init(
        _ element: AXUIElement,
        cache: LockedEnhancedUIStateMap = .shared,
        operations: AppAXEnhancedUIOperations = .live
    ) {
        self.element = element
        self.cache = cache
        self.operations = operations
    }

    func acquire(pid: pid_t, tracing: Bool, confirming: Bool = true) -> Acquisition {
        let start = tracing ? DispatchTime.now().uptimeNanoseconds : 0
        let observation = cache.observation(for: pid)
        let enabled: Bool
        if owesRestore {
            enabled = true
        } else if let cached = observation.enabled {
            enabled = cached
        } else if let value = read() {
            cache.store(value, for: pid, observedAt: observation.activation)
            enabled = value
        } else {
            enabled = false
        }
        let probed = tracing ? DispatchTime.now().uptimeNanoseconds : 0
        var timing = AppAXEnhancedUITiming(
            probeNs: AppAXFrameWriteTrace.elapsedNanoseconds(from: start, to: probed),
            disableNs: 0,
            restoreNs: 0
        )
        if enabled, disabledAtActivation != observation.activation {
            owesRestore = true
            disabledAtActivation = write(false, confirming: confirming) ? observation.activation : nil
            if tracing {
                timing.disableNs = AppAXFrameWriteTrace.elapsedNanoseconds(
                    from: probed, to: DispatchTime.now().uptimeNanoseconds
                )
            }
        }
        return Acquisition(wasEnabled: enabled, timing: timing)
    }

    @discardableResult
    func restoreNow(confirming: Bool = true) -> Bool {
        guard owesRestore else { return false }
        disabledAtActivation = nil
        guard write(true, confirming: confirming) else { return false }
        owesRestore = false
        return true
    }

    private func read() -> Bool? {
        AppAXContextRuntimeMetrics.shared.noteEnhancedUICalls(1)
        return operations.read(element, AppAXEnhancedUIOperations.enhancedUIKey)
    }

    private func write(_ enabled: Bool, confirming: Bool) -> Bool {
        AppAXContextRuntimeMetrics.shared.noteEnhancedUICalls(1)
        switch operations.write(element, AppAXEnhancedUIOperations.enhancedUIKey, enabled) {
        case .success:
            return true
        case .cannotComplete:
            return false
        default:
            return confirming && read() == enabled
        }
    }
}
