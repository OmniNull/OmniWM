// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@preconcurrency import AppKit
import Carbon
import Foundation
import IOKit.hidsystem

@MainActor
final class CarbonHotkeyRegistration {
    private struct PressedHotKey: Hashable {
        let id: UInt32
        var onRelease = false
        var repeatWhileHeld = false

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(id)
        }
    }

    struct SyntheticRegistrationCounts {
        var registered = 0
        var unregistered = 0
    }

    private struct ActiveRegistration {
        let id: UInt32
        let reference: EventHotKeyRef?
    }

    var syntheticRegistrationCounts: SyntheticRegistrationCounts?
    private var activeByBinding: [KeyBinding: ActiveRegistration] = [:]
    private var handler: EventHandlerRef?
    private var idToRegistration: [UInt32: HotkeyPlannedRegistration] = [:]
    private var pressedHotKeys: Set<PressedHotKey> = []
    private var retiredHotKeyIds: Set<UInt32> = []
    private var nextId: UInt32 = 1
    private var dragEscapes: [ActiveRegistration] = []

    var count: Int {
        activeByBinding.count
    }

    var registeredCommands: Set<HotkeyCommand> {
        Set(idToRegistration.values.map(\.command))
    }

    func hasBinding(keyCode: UInt32, rawFlags: UInt64) -> Bool {
        let modifiers = ModifierFlagMask.carbonModifiers(independent: rawFlags)
        return activeByBinding[KeyBinding(keyCode: keyCode, modifiers: modifiers)] != nil
    }

    func installEventHandler(center: HotkeyCenter) {
        guard syntheticRegistrationCounts == nil else { return }
        var eventSpecs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let callback: EventHandlerUPP = { _, event, userData in
            guard let userData, let event else { return noErr }
            let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
            var hotKeyID = EventHotKeyID()
            GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            MainActor.assumeIsolated {
                center.handleCarbonHotkey(id: hotKeyID.id, kind: GetEventKind(event))
            }
            return noErr
        }
        let selfPtr = Unmanaged.passUnretained(center).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), callback, 2, &eventSpecs, selfPtr, &handler)
    }

    func reserveCapacity(_ count: Int) {
        activeByBinding.reserveCapacity(count)
        idToRegistration.reserveCapacity(count)
    }

    func register(
        _ registration: borrowing HotkeyPlannedRegistration,
        failures: inout [HotkeyCommand: HotkeyRegistrationFailureReason]
    ) {
        guard failures[registration.command] == nil else { return }
        let id = nextId
        nextId &+= 1
        var reference: EventHotKeyRef?
        if syntheticRegistrationCounts != nil {
            syntheticRegistrationCounts?.registered += 1
        } else {
            reference = Self.reference(for: registration.binding, id: id)
            guard reference != nil else {
                failures[registration.command] = .systemReserved
                FallbackFiringRecorder.shared.note(.input, "hotkeyRegistrationFailed")
                return
            }
        }
        activeByBinding[registration.binding] = ActiveRegistration(id: id, reference: reference)
        recordRegistration(registration, id: id)
    }

    private static func reference(for binding: borrowing KeyBinding, id: UInt32) -> EventHotKeyRef? {
        var reference: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4F4D_4E49), id: id)
        let status = RegisterEventHotKey(
            binding.keyCode, binding.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &reference
        )
        return status == noErr ? reference : nil
    }

    func registerDragEscape(modifiers: UInt32) {
        let binding = KeyBinding(keyCode: UInt32(kVK_Escape), modifiers: modifiers)
        if let shortcut = activeByBinding[binding] {
            dragEscapes.append(ActiveRegistration(id: shortcut.id, reference: nil))
            return
        }
        let id = nextId
        nextId &+= 1
        if syntheticRegistrationCounts != nil {
            dragEscapes.append(ActiveRegistration(id: id, reference: nil))
        } else if let reference = Self.reference(for: binding, id: id) {
            dragEscapes.append(ActiveRegistration(id: id, reference: reference))
        }
    }

    func unregisterDragEscapes() {
        for escape in dragEscapes {
            if let reference = escape.reference { UnregisterEventHotKey(reference) }
        }
        dragEscapes.removeAll()
    }

    func isDragEscape(_ id: UInt32) -> Bool {
        for index in dragEscapes.indices where dragEscapes[index].id == id { return true }
        return false
    }

    var dragEscapeIds: [UInt32] {
        dragEscapes.map(\.id)
    }

    func recordRegistration(_ registration: HotkeyPlannedRegistration, id: UInt32) {
        idToRegistration[id] = registration
    }

    func invocation(id: UInt32, kind: UInt32) -> HotkeyInvocation? {
        if kind == UInt32(kEventHotKeyReleased) {
            let pressed = pressedHotKeys.remove(PressedHotKey(id: id))
            if !retiredHotKeyIds.isEmpty, retiredHotKeyIds.remove(id) != nil { return nil }
            guard pressed?.onRelease == true, let registration = idToRegistration[id]
            else { return nil }
            return invocation(registration, isRepeat: false)
        }

        guard let registration = idToRegistration[id] else { return nil }
        let pressed = PressedHotKey(
            id: id,
            onRelease: registration.onRelease,
            repeatWhileHeld: registration.repeatWhileHeld
        )
        let isRepeat = !pressedHotKeys.insert(pressed).inserted
        guard !registration.onRelease else { return nil }
        if !retiredHotKeyIds.isEmpty {
            if isRepeat {
                guard !retiredHotKeyIds.contains(id) else { return nil }
            } else {
                retiredHotKeyIds.remove(id)
            }
        }
        return invocation(registration, isRepeat: isRepeat)
    }

    func retireHeldBindings() {
        for pressed in pressedHotKeys where pressed.onRelease || pressed.repeatWhileHeld {
            retiredHotKeyIds.insert(pressed.id)
        }
    }

    func retireHeldBindings(where isRetiring: (HotkeyPlannedRegistration) -> Bool) {
        for pressed in pressedHotKeys {
            guard let registration = idToRegistration[pressed.id], isRetiring(registration) else { continue }
            retiredHotKeyIds.insert(pressed.id)
        }
    }

    func keepRegistration(for registration: HotkeyPlannedRegistration) -> Bool {
        guard let active = activeByBinding[registration.binding] else { return false }
        if idToRegistration[active.id] != registration {
            if pressedHotKeys.contains(PressedHotKey(id: active.id)) { retiredHotKeyIds.insert(active.id) }
            recordRegistration(registration, id: active.id)
        }
        return true
    }

    func unregister(keeping isKept: (HotkeyPlannedRegistration) -> Bool = { _ in false }) {
        for (binding, active) in activeByBinding where !(idToRegistration[active.id].map(isKept) ?? false) {
            unregister(binding)
        }
    }

    func unregister(_ binding: KeyBinding) {
        guard let active = activeByBinding.removeValue(forKey: binding) else { return }
        if let reference = active.reference {
            UnregisterEventHotKey(reference)
        } else {
            syntheticRegistrationCounts?.unregistered += 1
        }
        idToRegistration[active.id] = nil
        pressedHotKeys.remove(PressedHotKey(id: active.id))
        if !retiredHotKeyIds.isEmpty { retiredHotKeyIds.remove(active.id) }
    }

    func removeEventHandler() {
        if let handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
    }

    private func invocation(_ registration: HotkeyPlannedRegistration, isRepeat: Bool) -> HotkeyInvocation {
        InputTrace.record("hotkey.carbon cmd=\(registration.command.displayName)")
        return HotkeyInvocation(
            command: registration.command,
            trigger: PhysicalHotkeyTrigger(
                keyCode: registration.binding.keyCode,
                modifiers: registration.binding.modifiers,
                isRepeat: isRepeat
            )
        )
    }
}
