// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation

struct AppAXEnhancedUITiming {
    let probeNs: UInt64
    let disableNs: UInt64
    let restoreNs: UInt64
}

struct AppAXEnhancedUIOperations: Sendable {
    static var enhancedUIKey: CFString {
        "AXEnhancedUserInterface" as CFString
    }

    let read: @Sendable (AXUIElement, CFString) -> Bool?
    let write: @Sendable (AXUIElement, CFString, Bool) -> Bool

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
            ) == .success
        }
    )
}

final class AppAXEnhancedUISession: @unchecked Sendable {
    struct Acquisition {
        let wasEnabled: Bool
        let timing: AppAXEnhancedUITiming
    }

    private enum AcquireAction {
        case probe
        case reuseSuppressed
        case reassertSuppressed(activationEpoch: UInt64)
    }

    static let idleRestoreDelay: Duration = .milliseconds(250)

    private let cache: LockedEnhancedUIStateMap
    private let operations: AppAXEnhancedUIOperations
    private let lock = NSLock()
    private var suppressed = false
    private var burstGeneration: UInt64 = 0
    private var activationEpoch: UInt64 = 0
    private var suppressedAtActivationEpoch: UInt64 = 0

    init(
        cache: LockedEnhancedUIStateMap = .shared,
        operations: AppAXEnhancedUIOperations = .live
    ) {
        self.cache = cache
        self.operations = operations
    }

    var isSuppressed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return suppressed
    }

    var currentGeneration: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return burstGeneration
    }

    func noteExternalActivation() {
        lock.lock()
        activationEpoch &+= 1
        lock.unlock()
    }

    func acquire(axApp: AXUIElement, pid: pid_t, tracing: Bool) -> Acquisition {
        switch beginAcquireLocked() {
        case .reuseSuppressed:
            return Acquisition(
                wasEnabled: true,
                timing: AppAXEnhancedUITiming(probeNs: 0, disableNs: 0, restoreNs: 0)
            )
        case let .reassertSuppressed(epoch):
            return reassertSuppressed(axApp: axApp, activationEpoch: epoch, tracing: tracing)
        case .probe:
            return probeAndDisableIfNeeded(axApp: axApp, pid: pid, tracing: tracing)
        }
    }

    @discardableResult
    func restoreIfCurrent(expectedGeneration: UInt64, axApp: AXUIElement) -> Bool {
        guard canRestoreIfCurrentLocked(expectedGeneration: expectedGeneration) else { return false }
        guard performRestore(axApp: axApp) else { return false }
        completeRestoreLocked(expectedGeneration: expectedGeneration)
        return true
    }

    @discardableResult
    func restoreNow(axApp: AXUIElement) -> Bool {
        guard let generation = currentSuppressedGenerationLocked() else { return false }
        guard performRestore(axApp: axApp) else { return false }
        completeRestoreLocked(expectedGeneration: generation)
        return true
    }

    private func beginAcquireLocked() -> AcquireAction {
        lock.lock()
        defer { lock.unlock() }
        guard suppressed else { return .probe }
        burstGeneration &+= 1
        if suppressedAtActivationEpoch != activationEpoch {
            return .reassertSuppressed(activationEpoch: activationEpoch)
        }
        return .reuseSuppressed
    }

    private func currentActivationEpoch() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return activationEpoch
    }

    private func markSuppressed(atActivationEpoch epoch: UInt64) {
        lock.lock()
        suppressed = true
        suppressedAtActivationEpoch = epoch
        burstGeneration &+= 1
        lock.unlock()
    }

    private func recordReasserted(atActivationEpoch epoch: UInt64) {
        lock.lock()
        if suppressed {
            suppressedAtActivationEpoch = epoch
        }
        lock.unlock()
    }

    private func reassertSuppressed(
        axApp: AXUIElement,
        activationEpoch: UInt64,
        tracing: Bool
    ) -> Acquisition {
        let disableStartNs = tracing ? DispatchTime.now().uptimeNanoseconds : 0
        AppAXContextRuntimeMetrics.shared.noteEnhancedUICalls(1)
        if operations.write(axApp, AppAXEnhancedUIOperations.enhancedUIKey, false) {
            recordReasserted(atActivationEpoch: activationEpoch)
        }
        let disableEndNs = tracing ? DispatchTime.now().uptimeNanoseconds : 0
        return Acquisition(
            wasEnabled: true,
            timing: AppAXEnhancedUITiming(
                probeNs: 0,
                disableNs: AppAXFrameWriteTrace.elapsedNanoseconds(from: disableStartNs, to: disableEndNs),
                restoreNs: 0
            )
        )
    }

    private func probeAndDisableIfNeeded(
        axApp: AXUIElement,
        pid: pid_t,
        tracing: Bool
    ) -> Acquisition {
        var enabled = false
        let probeStartNs = tracing ? DispatchTime.now().uptimeNanoseconds : 0
        if let cached = cache.state(for: pid) {
            enabled = cached
        } else {
            AppAXContextRuntimeMetrics.shared.noteEnhancedUICalls(1)
            if let boolValue = operations.read(axApp, AppAXEnhancedUIOperations.enhancedUIKey) {
                enabled = boolValue
                cache.store(boolValue, for: pid)
            }
        }
        let probeEndNs = tracing ? DispatchTime.now().uptimeNanoseconds : 0

        let disableStartNs = tracing && enabled ? DispatchTime.now().uptimeNanoseconds : 0
        if enabled {
            let epochBeforeDisable = currentActivationEpoch()
            AppAXContextRuntimeMetrics.shared.noteEnhancedUICalls(1)
            if operations.write(axApp, AppAXEnhancedUIOperations.enhancedUIKey, false) {
                markSuppressed(atActivationEpoch: epochBeforeDisable)
            }
        }
        let disableEndNs = tracing && enabled ? DispatchTime.now().uptimeNanoseconds : 0
        return Acquisition(
            wasEnabled: enabled,
            timing: AppAXEnhancedUITiming(
                probeNs: AppAXFrameWriteTrace.elapsedNanoseconds(from: probeStartNs, to: probeEndNs),
                disableNs: AppAXFrameWriteTrace.elapsedNanoseconds(from: disableStartNs, to: disableEndNs),
                restoreNs: 0
            )
        )
    }

    private func canRestoreIfCurrentLocked(expectedGeneration: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return suppressed && burstGeneration == expectedGeneration
    }

    private func currentSuppressedGenerationLocked() -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        return suppressed ? burstGeneration : nil
    }

    private func completeRestoreLocked(expectedGeneration: UInt64) {
        lock.lock()
        if suppressed, burstGeneration == expectedGeneration {
            suppressed = false
            burstGeneration &+= 1
        }
        lock.unlock()
    }

    private func performRestore(axApp: AXUIElement) -> Bool {
        AppAXContextRuntimeMetrics.shared.noteEnhancedUICalls(1)
        return operations.write(axApp, AppAXEnhancedUIOperations.enhancedUIKey, true)
    }
}

struct AppAXEnhancedUIWriteScope {
    private let axApp: AXUIElement
    private let key: CFString
    private let tracing: Bool
    let wasEnabled: Bool
    private let probeNs: UInt64
    private let disableNs: UInt64

    init(axApp: AXUIElement, pid: pid_t, tracing: Bool) {
        self.axApp = axApp
        self.tracing = tracing
        key = AppAXEnhancedUIOperations.enhancedUIKey
        var enabled = false
        let probeStartNs = tracing ? DispatchTime.now().uptimeNanoseconds : 0
        if let cached = LockedEnhancedUIStateMap.shared.state(for: pid) {
            enabled = cached
        } else {
            AppAXContextRuntimeMetrics.shared.noteEnhancedUICalls(1)
            if let boolValue = AppAXEnhancedUIOperations.live.read(axApp, key) {
                enabled = boolValue
                LockedEnhancedUIStateMap.shared.store(boolValue, for: pid)
            }
        }
        let probeEndNs = tracing ? DispatchTime.now().uptimeNanoseconds : 0
        wasEnabled = enabled
        let disableStartNs = tracing && enabled ? DispatchTime.now().uptimeNanoseconds : 0
        if enabled {
            AppAXContextRuntimeMetrics.shared.noteEnhancedUICalls(1)
            _ = AppAXEnhancedUIOperations.live.write(axApp, key, false)
        }
        let disableEndNs = tracing && enabled ? DispatchTime.now().uptimeNanoseconds : 0
        probeNs = AppAXFrameWriteTrace.elapsedNanoseconds(from: probeStartNs, to: probeEndNs)
        disableNs = AppAXFrameWriteTrace.elapsedNanoseconds(from: disableStartNs, to: disableEndNs)
    }

    func restore() -> AppAXEnhancedUITiming {
        let restoreStartNs = tracing && wasEnabled ? DispatchTime.now().uptimeNanoseconds : 0
        if wasEnabled {
            AppAXContextRuntimeMetrics.shared.noteEnhancedUICalls(1)
            _ = AppAXEnhancedUIOperations.live.write(axApp, key, true)
        }
        let restoreEndNs = tracing && wasEnabled ? DispatchTime.now().uptimeNanoseconds : 0
        return AppAXEnhancedUITiming(
            probeNs: probeNs,
            disableNs: disableNs,
            restoreNs: AppAXFrameWriteTrace.elapsedNanoseconds(from: restoreStartNs, to: restoreEndNs)
        )
    }
}
