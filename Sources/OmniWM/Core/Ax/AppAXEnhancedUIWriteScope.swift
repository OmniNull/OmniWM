// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
import Synchronization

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

final class AppAXEnhancedUIRestore: Sendable {
    private let owed = Atomic(false)

    var isOwed: Bool {
        owed.load(ordering: .relaxed)
    }

    fileprivate func setOwed(_ value: Bool) {
        owed.store(value, ordering: .relaxed)
    }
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
    private var holdingDisabledAnswer = false
    let restore: AppAXEnhancedUIRestore

    init(
        _ element: AXUIElement,
        restore: AppAXEnhancedUIRestore = AppAXEnhancedUIRestore(),
        cache: LockedEnhancedUIStateMap = .shared,
        operations: AppAXEnhancedUIOperations = .live
    ) {
        self.element = element
        self.restore = restore
        self.cache = cache
        self.operations = operations
    }

    func acquire(pid: pid_t, tracing: Bool, holding: Bool = false) -> Acquisition {
        let start = tracing ? DispatchTime.now().uptimeNanoseconds : 0
        let observation = cache.observation(for: pid, continuingDisabledHold: holding && holdingDisabledAnswer)
        let enabled: Bool
        if restore.isOwed {
            enabled = true
        } else if let cached = observation.enabled {
            enabled = cached
        } else if let value = read() {
            cache.store(value, for: pid, observedAt: observation.activation)
            enabled = value
        } else {
            enabled = false
        }
        holdingDisabledAnswer = holding && !enabled
        let probed = tracing ? DispatchTime.now().uptimeNanoseconds : 0
        var timing = AppAXEnhancedUITiming(
            probeNs: AppAXFrameWriteTrace.elapsedNanoseconds(from: start, to: probed),
            disableNs: 0,
            restoreNs: 0
        )
        if enabled, disabledAtActivation != observation.activation {
            restore.setOwed(true)
            disabledAtActivation = write(false, confirming: holding) ? observation.activation : nil
            if tracing {
                timing.disableNs = AppAXFrameWriteTrace.elapsedNanoseconds(
                    from: probed, to: DispatchTime.now().uptimeNanoseconds
                )
            }
        }
        return Acquisition(wasEnabled: enabled, timing: timing)
    }

    static func restoreIfOwed(in app: ThreadGuardedValue<AppAXEnhancedUISession>) {
        _ = app.valueIfExists?.restoreNow()
    }

    @discardableResult
    func restoreNow(confirming: Bool = true) -> Bool {
        holdingDisabledAnswer = false
        guard restore.isOwed else { return false }
        return restoreEnabledState(confirming: confirming)
    }

    private func restoreEnabledState(confirming: Bool) -> Bool {
        disabledAtActivation = nil
        guard write(true, confirming: confirming) else { return false }
        restore.setOwed(false)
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
