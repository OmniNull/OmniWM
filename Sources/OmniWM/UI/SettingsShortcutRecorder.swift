// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

@MainActor
@Observable
final class SettingsShortcutRecorder {
    let id: String
    let controller: WMController
    private let context: SettingsControlContext

    enum Target { case shortcut, mode }
    private(set) var target: Target?
    var isRecording: Bool {
        target != nil
    }

    var conflict: ConflictAlert?
    var rejection: String?

    init(id: String, context: SettingsControlContext) {
        self.id = id
        self.context = context
        controller = context.controller
    }

    var allowsBareKeys: Bool {
        context.settings.hotkeyBindings.first { $0.id == id }?.command.isPresentationLocal == true
    }

    func start(_ target: Target = .shortcut) {
        conflict = nil
        rejection = nil
        self.target = target
        controller.setHotkeyRecordingActive(true)
    }

    func stop() {
        guard isRecording else { return }
        target = nil
        controller.setHotkeyRecordingActive(false)
    }

    func capture(_ trigger: HotkeyTrigger) {
        if target == .mode {
            apply(mode: true) { HotkeyBindingEditor.captureModeKey(trigger, for: id, settings: context.settings) }
        } else {
            setShortcut(HotkeyBindingEditor.triggerKeepingSide(trigger, for: id, settings: context.settings))
        }
    }

    func setSide(_ side: ModifierSide) {
        if let trigger = HotkeyBindingEditor.trigger(for: id, side: side, settings: context.settings) {
            setShortcut(trigger)
        }
    }

    func clear(mode: Bool = false) {
        change(mode: mode) {
            if mode { context.settings.updateModeKey(for: id, newModeKey: nil) }
            else { context.settings.clearBinding(for: id) }
        }
    }

    func reset() {
        change { context.settings.resetBindings(for: id) }
    }

    private func setShortcut(_ trigger: HotkeyTrigger) {
        apply { HotkeyBindingEditor.capture(trigger, for: id, settings: context.settings) }
    }

    private func apply(mode: Bool = false, _ capture: () -> HotkeyCaptureResult) {
        change(mode: mode) {
            switch capture() {
            case .applied: break
            case let .conflict(alert): conflict = alert
            case let .rejected(message): rejection = message
            }
        }
    }

    func replaceConflict(_ alert: ConflictAlert) {
        let settings = context.settings
        let conflicts = settings.findConflicts(for: alert.newTrigger, excluding: alert.targetActionId)
        guard alert.targetActionId == id, settings.hotkeyBindings.contains(where: { $0.id == id }),
              conflicts.map(\.command.displayName) == alert.conflictingCommands
        else {
            conflict = nil
            rejection = "The shortcuts changed. Record again to check for conflicts."
            return
        }
        do { try settings.validateHotkeyTrigger(alert.newTrigger) } catch {
            conflict = nil
            rejection = error.localizedDescription
            return
        }
        change { HotkeyBindingEditor.applyConflictResolution(alert, settings: settings) }
    }

    private func change(mode: Bool = false, _ edit: () -> Void) {
        stop()
        conflict = nil
        rejection = nil
        let settings = context.settings
        let field = context.hotkeyConfiguration(
            field: .init(.hotkeys, row: id, leaf: mode ? "modeKey" : "binding"), force: false
        )
        context.change(field) {
            settings.edit(edit)
            if field.read() != field.value { controller.updateHotkeyBindings(settings.hotkeyBindings) }
        }
    }
}
