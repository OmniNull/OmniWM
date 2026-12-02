// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct RulePassThroughSection: View {
    @Binding var draft: AppRuleDraft
    var row: String?
    let controller: WMController

    @State private var isRecording = false
    @State private var captureRejected = false

    var body: some View {
        Section("Pass Through Shortcuts") {
            let chords = draft.passThroughShortcuts
            ForEach(chords.indices, id: \.self) { index in
                let chord = chords[index]
                HStack {
                    Text(verbatim: displayString(for: chord))
                        .accessibilityLabel(chord)
                    Spacer()
                    Button {
                        draft.removePassThroughShortcut(at: index)
                    } label: {
                        Label("Remove \(chord)", systemImage: "xmark.circle")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                }
            }

            Group {
                if isRecording {
                    HStack {
                        KeyRecorderView(
                            accessibilityLabel: String(localized: "Recording a pass-through shortcut"),
                            allowsBareKeys: true,
                            allowsMouseButtons: false,
                            isHyperActive: { controller.isHyperTriggerActive },
                            onCapture: capture,
                            onCancel: stopRecording
                        )
                        .frame(minWidth: 180, minHeight: 34)
                        .onDisappear(perform: stopRecording)

                        Button("Cancel", action: stopRecording)
                    }
                } else {
                    Button("Add Shortcut", systemImage: "plus", action: startRecording)
                        .disabled(!draft.canAddPassThroughShortcut)
                }
            }
            .settingsField(.appRules, row: row, leaf: "passThrough")

            if captureRejected {
                Text("This key combination cannot be used as a shortcut.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            SettingsCaption(localized: "Send these shortcuts to the app when a matching window is focused.")
        }
    }

    private func displayString(for chord: String) -> String {
        let hyperMask = controller.settings.hyperKeyModifiers.carbonMask
        return KeySymbolMapper.fromHumanReadable(chord, hyperMask: hyperMask)?.displayString ?? chord
    }

    private func startRecording() {
        controller.setHotkeyRecordingActive(true)
        captureRejected = false
        isRecording = true
    }

    private func capture(_ trigger: HotkeyTrigger) {
        captureRejected = !draft.addPassThroughShortcut(trigger)
        stopRecording()
    }

    private func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        controller.setHotkeyRecordingActive(false)
    }
}
