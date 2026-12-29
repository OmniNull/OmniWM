// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct LayoutHistoryHotkeyRow: View {
    let actionId: String
    let anchor: String
    let settings: SettingsStore
    let controller: WMController
    @Environment(SettingsNavigationModel.self) private var navigation
    @State private var recorder: SettingsShortcutRecorder?

    var body: some View {
        Group {
            if let binding = settings.hotkeyBindings.first(where: { $0.id == actionId }), let recorder {
                row(binding, recorder: recorder)
            }
        }
        .id(anchor)
        .onAppear {
            recorder = SettingsShortcutRecorder(
                id: actionId, context: SettingsControlContext(
                    settings: settings, controller: controller, undo: navigation.undo, undoName: anchor + " Shortcut"
                )
            )
        }
        .onDisappear { recorder?.stop() }
    }

    private func row(_ binding: HotkeyBinding, recorder: SettingsShortcutRecorder) -> some View {
        @Bindable var recorder = recorder
        return LabeledContent {
            if recorder.isRecording {
                KeyRecorderView(
                    accessibilityLabel: "Record \(anchor)", isHyperActive: { controller.isHyperTriggerActive },
                    onCapture: recorder.capture, onCancel: recorder.stop
                ).frame(width: 190, height: 32)
            } else {
                HStack {
                    Button { recorder.start() } label: {
                        Text(HotkeySettingsDisplayModel.displayString(for: binding.binding))
                    }
                    if !binding.binding.isUnassigned {
                        Button { recorder.clear() } label: { Image(systemName: "xmark.circle") }.help("Clear shortcut")
                    }
                    if let chord = binding.binding.chordBinding, chord.modifiers != 0 {
                        HotkeyModifierSide(chord: chord, recorder: recorder).labelsHidden().fixedSize()
                    }
                    ResetIconButton(title: "Reset \(anchor) to default", action: recorder.reset)
                }
            }
        } label: {
            VStack(alignment: .leading) {
                Text(binding.command.displayName)
                if SecureInputShortcutRisk.isPaused(
                    binding.binding,
                    hyperTriggerConfigured: settings.systemHyperTrigger != .none,
                    hyperModifiers: settings.hyperKeyModifiers.carbonMask,
                    shiftedCharacters: SecureInputShortcutRisk.currentLayoutShiftedCharacters()
                ) {
                    SettingsCaption("Pauses during Secure Input")
                }
                if let failure = controller.hotkeyRegistrationFailures[binding.command] {
                    SettingsCaption(HotkeyCommandCard.failureMessage(for: failure))
                }
            }
        }
        .settingsField(.hotkeys, row: actionId)
        .modifier(HotkeyConflictAlerts(
            conflictAlert: $recorder.conflict,
            captureRejection: $recorder.rejection,
            onReplace: recorder.replaceConflict,
            onCancelled: recorder.stop
        ))
    }
}
