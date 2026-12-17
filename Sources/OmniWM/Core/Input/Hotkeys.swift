// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@preconcurrency import AppKit
import Carbon
import Foundation
import IOKit.hidsystem

@MainActor
final class HotkeyCenter {
    var onCommand: ((HotkeyInvocation) -> Void)?
    var isMouseButtonCaptured: ((Int64) -> Bool)?
    var onWindowSwitcherAction: ((WindowSwitcherAction, UInt64) -> Void)?
    var onKeyboardModeChange: ((KeyboardModeKind) -> Void)?
    var isKeyboardModeArmingBlocked: (() -> Bool)?
    var windowSwitcherEnabled = false
    var windowSwitcherInput = WindowSwitcherInput()
    var keyboardModeInput = KeyboardModeInput()
    var keyboardModeTable = KeyboardModeTable()
    var namedKeyModes = NamedKeyModes()
    var keyboardModeTimer: Task<Void, Never>?
    var keyboardModeGeneration: UInt64 = 0
    var pauseTimeout: Duration?
    let keyboardModeSleep: @MainActor (Duration) async throws -> Void
    let keyboardModeNow: () -> TimeInterval
    let tapOverride: HotkeyTapOperations?
    let tapRecovery = InputTapRecovery()

    init(
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        tapOverride: HotkeyTapOperations? = nil
    ) {
        keyboardModeSleep = sleep
        keyboardModeNow = now
        self.tapOverride = tapOverride
        tapRecovery.ownerAllowsRetry = { [weak self] in self?.canRetryKeyboardTap == true }
    }

    let carbonRegistrations = CarbonHotkeyRegistration()
    private(set) var isRunning = false
    private(set) var commandHotkeysSuspended = false

    private(set) var configuration = HotkeyRuntimeConfiguration()
    private var registrationPlan = HotkeyRegistrationPlan(registrations: [], failures: [:])
    var commandRegistrationPlan: HotkeyRegistrationPlan {
        _read { yield registrationPlan }
    }

    var sideSpecificDispatch: [CommandHotkeyTapMatcher.Entry] = [] {
        didSet { retireRemovedSidedHolds() }
    }

    var heldTapKeys = HeldTapKeys()
    var mouseButtonDispatch: [MouseButtonBinding: HotkeyCommand] = [:]
    var paletteShortcutChords: [KeyBinding] = []
    var overviewShortcutChords: [KeyBinding] = []
    var presentationShortcutChords: [KeyBinding] = []
    var ruleShortcutChords: [KeyBinding] = []
    var hyperTriggerTap: CFMachPort?
    var hyperTriggerRunLoopSource: CFRunLoopSource?
    var externalWindowSwitcherTap: CFMachPort?
    var externalWindowSwitcherRunLoopSource: CFRunLoopSource?
    var hyperTrigger = HyperTriggerStateMachine(trigger: .none, capsLockRemapped: false)
    private let capsLockHyperRemapper = CapsLockHyperRemapper()
    private var capsLockToggler = CapsLockToggler()
    private(set) var capsLockHyperRemapActive = false

    var registrationFailures: [HotkeyCommand: HotkeyRegistrationFailureReason] = [:]
    private(set) var systemHyperTriggerFailure: SystemHyperTriggerFailure?

    private static var hyperFlagMask: UInt64 {
        ModifierFlagMask.independentFlags(carbon: KeySymbolMapper.hyperModifiers)
    }

    var isHyperTriggerActive: Bool {
        hyperTrigger.isActive
    }

    isolated deinit {
        keyboardModeTimer?.cancel()
        carbonRegistrations.unregister()
        stopHyperTriggerTap()
        restoreCapsLockHyperRemap()
        carbonRegistrations.removeEventHandler()
    }

    func handleCarbonHotkey(id: UInt32, kind: UInt32) {
        if let invocation = carbonRegistrations.invocation(id: id, kind: kind) {
            routeHotkeyInvocation(invocation)
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true

        carbonRegistrations.installEventHandler(center: self)

        refreshCommandHotkeyRegistrations()
        DiagnosticsEventRecorder.shared.recordLifecycle(name: "hotkeys.start")
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        tapRecovery.clear()
        setKeyboardMode(.normal)
        carbonRegistrations.unregister()
        stopHyperTriggerTap()
        restoreCapsLockHyperRemap()
        carbonRegistrations.removeEventHandler()
        DiagnosticsEventRecorder.shared.recordLifecycle(name: "hotkeys.stop")
    }

    func setCommandHotkeysSuspended(_ suspended: Bool) {
        guard commandHotkeysSuspended != suspended else { return }
        commandHotkeysSuspended = suspended
        resetTransientInputState(keepHeldKeySuppression: true)
        if isRunning {
            refreshCommandHotkeyRegistrations()
        }
    }

    func updateBindings(
        _ newBindings: [HotkeyBinding],
        systemHyperTrigger newSystemHyperTrigger: SystemHyperTrigger = .default,
        namedModes: NamedKeyModes? = nil,
        force: Bool = false,
        preservingRegistrations: Bool = false
    ) {
        let nextConfiguration = HotkeyRuntimeConfiguration(
            bindings: newBindings,
            systemHyperTrigger: newSystemHyperTrigger
        )
        let preserve = preservingRegistrations && !force && configuration.systemHyperTrigger == newSystemHyperTrigger
        let bindingsChanged = force || nextConfiguration != configuration
        if bindingsChanged {
            configuration = nextConfiguration
            keyboardModeTable = KeyboardModeTable(bindings: newBindings)
            registrationPlan = Self.registrationPlan(for: newBindings)
            retireRemovedLegacyHolds()
        }
        var modePresenceChanged = false
        if let namedModes {
            modePresenceChanged = namedKeyModes.isEmpty != namedModes.isEmpty
            updateNamedKeyModes(namedModes, refreshRegistrations: false)
        }
        if isRunning, bindingsChanged || modePresenceChanged {
            refreshCommandHotkeyRegistrations(preservingRegistrations: preserve)
        }
    }

    private func reconcileEventTap(needsSidedTap: Bool = false) -> Bool {
        resetTapBoundInputState()
        tearDownHyperTriggerTap()
        restoreCapsLockHyperRemap()
        systemHyperTriggerFailure = nil
        hyperTrigger = HyperTriggerStateMachine(trigger: .none, capsLockRemapped: false)

        let hyperEnabled = configuration.systemHyperTrigger.isEnabled
        guard needsSidedTap || keyboardTapRequiredOutsideModes || !keyboardModeTable.isEmpty || !namedKeyModes.isEmpty
            || heldTapKeys.hasSuppressedKeys
        else {
            releaseKeyboardModeCapture()
            return true
        }

        if hyperEnabled {
            if activateCapsLockHyperRemapIfNeeded() {
                hyperTrigger = HyperTriggerStateMachine(
                    trigger: configuration.systemHyperTrigger,
                    capsLockRemapped: capsLockHyperRemapActive
                )
            } else {
                systemHyperTriggerFailure = .capsLockRemapUnavailable
                DiagnosticsEventRecorder.shared.recordLifecycle(name: "hotkeys.capsLockRemap.failed")
                FallbackFiringRecorder.shared.note(.input, "capsLockHyperRemapFailed")
            }
        }

        let installed = setupHyperTriggerTapIfNeeded()
        if installed {
            DiagnosticsEventRecorder.shared.recordLifecycle(name: "hotkeys.hyperTap.installed")
        } else {
            if hyperEnabled {
                systemHyperTriggerFailure = .eventTapUnavailable
            }
            DiagnosticsEventRecorder.shared.recordLifecycle(name: "hotkeys.hyperTap.failed")
            FallbackFiringRecorder.shared.note(.input, "hyperTapSetupFailed")
            restoreCapsLockHyperRemap()
            hyperTrigger = HyperTriggerStateMachine(trigger: .none, capsLockRemapped: false)
            heldTapKeys.clear()
            releaseKeyboardModeCapture()
        }
        updateEventTapEnablement()
        return installed
    }

    func refreshCommandHotkeyRegistrations(preservingRegistrations: Bool = false) {
        var tapReady = true
        defer { updateTapRecovery(tapReady: tapReady) }
        let plan = commandRegistrationPlan
        registrationFailures = plan.failures
        if preservingRegistrations, !commandHotkeysSuspended {
            let bindings = Set(plan.registrations.lazy.filter {
                !self.yieldsCommandShortcut($0.binding)
            }.map(\.binding))
            carbonRegistrations.unregister { bindings.contains($0.binding) }
        } else {
            carbonRegistrations.unregister()
        }

        guard !commandHotkeysSuspended else {
            sideSpecificDispatch = []
            mouseButtonDispatch = [:]
            tapReady = reconcileEventTap()
            DiagnosticsEventRecorder.shared.recordLifecycle(name: "hotkeys.suspended")
            return
        }

        carbonRegistrations.reserveCapacity(plan.registrations.count)
        for registration in plan.registrations where !yieldsCommandShortcut(registration.binding) {
            if preservingRegistrations, carbonRegistrations.keepRegistration(for: registration) { continue }
            carbonRegistrations.register(registration, failures: &registrationFailures)
        }

        sideSpecificDispatch = plan.sideSpecificRegistrations.compactMap { registration in
            yieldsCommandShortcut(registration.binding) ? nil : registration.tapEntry
        }
        mouseButtonDispatch = plan.mouseButtonRegistrations
        if !preservingRegistrations || hyperTriggerTap == nil {
            tapReady = reconcileEventTap(needsSidedTap: !plan.sideSpecificRegistrations.isEmpty)
        }
        if hyperTriggerTap == nil {
            for registration in plan.sideSpecificRegistrations {
                registrationFailures[registration.command] = .eventTapUnavailable
            }
            sideSpecificDispatch = []
        } else if !plan.sideSpecificRegistrations.isEmpty {
            sideSpecificDispatch.reserveCapacity(plan.sideSpecificRegistrations.count)
        }
        applyRegistrationFilters()
        updateEventTapEnablement()
        DiagnosticsEventRecorder.shared.recordLifecycle(
            name: "hotkeys.registered registered=\(carbonRegistrations.count) "
                + "failures=\(registrationFailures.count) sided=\(sideSpecificDispatch.count) "
                + "mouse=\(mouseButtonDispatch.count)"
        )
    }

    private func activateCapsLockHyperRemapIfNeeded() -> Bool {
        guard configuration.systemHyperTrigger.requiresCapsLockRemap else { return true }
        guard !capsLockHyperRemapActive else { return true }
        guard capsLockHyperRemapper.apply() else { return false }
        capsLockHyperRemapActive = true
        return true
    }

    private func restoreCapsLockHyperRemap() {
        guard capsLockHyperRemapActive else { return }
        capsLockHyperRemapper.restore()
        capsLockHyperRemapActive = false
    }

    private func setupHyperTriggerTapIfNeeded() -> Bool {
        if hyperTriggerTap != nil { return true }
        let eventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.otherMouseUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let center = Unmanaged<HotkeyCenter>.fromOpaque(userInfo).takeUnretainedValue()
            return MainActor.assumeIsolated {
                center.handleHyperTriggerEvent(type: type, event: event)
            }
        }
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        hyperTriggerTap = if let tapOverride {
            tapOverride.create(CGEventMask(eventMask), callback, selfPtr)
        } else {
            CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: CGEventMask(eventMask),
                callback: callback,
                userInfo: selfPtr
            )
        }
        guard let tap = hyperTriggerTap else {
            FallbackFiringRecorder.shared.note(.input, "hyperTapCreateFailed")
            return false
        }
        hyperTriggerRunLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        guard let source = hyperTriggerRunLoopSource else {
            tearDownHyperTriggerTap()
            FallbackFiringRecorder.shared.note(.input, "hyperTapRunLoopSourceFailed")
            return false
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        setTap(tap, enabled: true)
        return true
    }

    func resetTransientInputState(reconcileTap: Bool = true, keepHeldKeySuppression: Bool = false) {
        resetTapBoundInputState()
        if keepHeldKeySuppression {
            retireHeldBindings()
        } else {
            heldTapKeys.clear()
        }
        releaseKeyboardModeCapture(reconcileTap: reconcileTap)
    }

    private func resetTapBoundInputState() {
        let wasActive = windowSwitcherInput.isActive
        windowSwitcherInput.reset()
        if wasActive { onWindowSwitcherAction?(.cancel, windowSwitcherInput.generation) }
        releaseExternalWindowSwitcherTapIfIdle()
        hyperTrigger.reset()
    }

    func stopHyperTriggerTap() {
        resetTransientInputState()
        tearDownHyperTriggerTap()
    }

    private func tearDownHyperTriggerTap() {
        EventTapTeardown.tearDown(
            tap: &hyperTriggerTap,
            runLoopSource: &hyperTriggerRunLoopSource,
            operations: tapOverride?.teardown ?? .live
        )
    }
}

extension HotkeyCenter {
    private func updateTapRecovery(tapReady: Bool) {
        if tapReady {
            tapRecovery.clear()
        } else {
            tapRecovery.failed { [weak self] in
                guard let self, isRunning else { return }
                refreshCommandHotkeyRegistrations(preservingRegistrations: true)
            }
        }
    }

    func handleHyperTriggerEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .keyDown || type == .keyUp, isRunning, !heldTapKeys.isEmpty,
           heldTapKeys.contains(UInt32(event.getIntegerValueField(.keyboardEventKeycode)))
        {
            return handleHyperTriggerKeyEvent(type: type, event: event)
        }
        if handleWindowSwitcherEvent(type: type, event: event, source: .shortcut) { return nil }
        if type == .keyUp,
           windowSwitcherInput.ownsKeyUp(Int(event.getIntegerValueField(.keyboardEventKeycode)), source: .external)
        {
            return Unmanaged.passUnretained(event)
        }
        switch type {
        case .tapDisabledByTimeout:
            InputTapHealth.recordTapDisabled(mouse: false, byTimeout: true)
            if let tap = hyperTriggerTap {
                setTap(tap, enabled: true)
            }
            resetTransientInputState()
            return Unmanaged.passUnretained(event)
        case .tapDisabledByUserInput:
            InputTapHealth.recordTapDisabled(mouse: false, byTimeout: false)
            resetTransientInputState(reconcileTap: hyperTriggerTap.map { isTapEnabled($0) } == true)
            return Unmanaged.passUnretained(event)
        case _ where !isRunning:
            return Unmanaged.passUnretained(event)
        case .keyDown,
             .keyUp:
            return handleHyperTriggerKeyEvent(type: type, event: event)
        case .flagsChanged:
            return handleHyperTriggerFlagsChanged(event)
        case .otherMouseDown,
             .otherMouseUp:
            return handleHyperTriggerMouseEvent(type: type, event: event)
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func handleHyperTriggerKeyEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let keyCode = UInt32(event.getIntegerValueField(.keyboardEventKeycode))
        let timestamp = TimeInterval(event.timestamp) / 1_000_000_000
        switch type {
        case .keyDown:
            let decision = hyperTrigger.handleKeyDown(keyCode, timestamp: timestamp)
            recordHyperDecision("keyDown", decision)
            let extraFlags: UInt64
            switch decision {
            case .suppress:
                return nil
            case .toggleCapsLock:
                capsLockToggler.toggle()
                return nil
            case .inject:
                extraFlags = Self.hyperFlagMask
            case .passThrough:
                extraFlags = 0
            }
            if dispatchCommandKeyDown(
                keyCode: keyCode, rawFlags: event.flags.rawValue | extraFlags,
                isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            ) {
                return nil
            }
            if extraFlags != 0 { event.flags = hyperTrigger.addingModifiers(extraFlags, to: event.flags) }
            return Unmanaged.passUnretained(event)
        case .keyUp:
            if releaseSuppressedKey(keyCode) {
                return nil
            }
            return applyHyperTriggerDecision(
                hyperTrigger.handleKeyUp(keyCode, timestamp: timestamp),
                to: event
            )
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func handleHyperTriggerFlagsChanged(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let keyCode = UInt32(event.getIntegerValueField(.keyboardEventKeycode))
        let decision = hyperTrigger.handleFlagsChanged(keyCode: keyCode, rawFlags: event.flags.rawValue)
        if decision == .suppress, windowSwitcherInput.activeSource == .external {
            _ = handleWindowSwitcherEvent(type: .flagsChanged, event: event, source: .external)
        }
        return applyHyperTriggerDecision(decision, to: event)
    }

    private func handleHyperTriggerMouseEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        if isMouseButtonCaptured?(button) == true {
            return Unmanaged.passUnretained(event)
        }
        switch type {
        case .otherMouseDown:
            return applyHyperTriggerDecision(hyperTrigger.handleMouseDown(button), to: event)
        case .otherMouseUp:
            return applyHyperTriggerDecision(hyperTrigger.handleMouseUp(button), to: event)
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func applyHyperTriggerDecision(
        _ decision: HyperTriggerStateMachine.Decision,
        to event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        recordHyperDecision("apply", decision)
        switch decision {
        case .suppress:
            guard let keyCode = hyperTrigger.takeReleasedModifier(keeping: event.flags) else { return nil }
            event.type = .flagsChanged
            event.setIntegerValueField(.keyboardEventKeycode, value: Int64(keyCode))
            return Unmanaged.passUnretained(event)
        case .passThrough:
            return Unmanaged.passUnretained(event)
        case .inject:
            event.flags = hyperTrigger.addingModifiers(Self.hyperFlagMask, to: event.flags)
            return Unmanaged.passUnretained(event)
        case .toggleCapsLock:
            capsLockToggler.toggle()
            return nil
        }
    }

    private func recordHyperDecision(_ phase: String, _ decision: HyperTriggerStateMachine.Decision) {
        guard decision != .passThrough else { return }
        InputTrace.record("hyper \(phase) decision=\(Self.decisionLabel(decision))")
    }

    func dispatchMouseButton(_ button: Int64, flags: CGEventFlags) -> Bool {
        guard isRunning, !mouseButtonDispatch.isEmpty else { return false }
        var modifiers = ModifierFlagMask.carbonModifiers(independent: flags.rawValue)
        if hyperTrigger.isActive {
            modifiers |= KeySymbolMapper.hyperModifiers
        }
        guard let binding = MouseButtonBinding(button: button, modifiers: modifiers),
              let command = mouseButtonDispatch[binding]
        else { return false }
        if hyperTrigger.isActive {
            _ = hyperTrigger.handleMouseDown(button)
        }
        InputTrace.record("hotkey.mouse cmd=\(command.displayName)")
        routeHotkeyInvocation(HotkeyInvocation(command: command))
        return true
    }
}
