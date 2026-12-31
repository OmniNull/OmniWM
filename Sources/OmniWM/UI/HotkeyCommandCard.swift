// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct HotkeyCommandCard: View {
    let context: SettingsControlContext
    let item: HotkeyIndex.Entry
    let modeFailure: KeyboardModeKeyFailure?
    let hasLeader: Bool
    @Binding var recordRequest: String?
    @Binding var finding: Bool
    @State private var recorder: SettingsShortcutRecorder?

    private var binding: HotkeyBinding {
        item.binding
    }

    private var controller: WMController {
        context.controller
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "command.square").font(.title).foregroundStyle(SettingsTint.purple.color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(binding.command.displayName).font(.system(size: 18, weight: .semibold))
                    Text(binding.command.shortcutExplanation ?? item.scope)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .modifier(SettingsPinnable(block: .shortcut(binding.id), display: nil))
            if let recorder {
                HotkeyEditRow(recorder: recorder, binding: binding, label: item.label)
                    .settingsField(.hotkeys, row: binding.id, leaf: "binding")
                if let conflict = recorder.conflict {
                    conflictNotice(recorder, conflict)
                }
                if let message = recorder.rejection {
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if !binding.command.isPresentationLocal, let chord = binding.binding.chordBinding,
                   chord.modifiers != 0
                {
                    Divider()
                    HotkeyModifierSide(chord: chord, recorder: recorder)
                }
                if KeyboardModeTable.isEligible(binding.command), hasLeader || binding.modeKey != nil {
                    Divider()
                    HotkeyEditRow(recorder: recorder, binding: binding, mode: true)
                        .settingsField(.hotkeys, row: binding.id, leaf: "modeKey")
                }
                notes
                Divider()
                HStack {
                    Button("Use Default") { recorder.reset() }
                        .settingsField(.hotkeys, row: binding.id)
                    Spacer()
                    if item.paused {
                        Label("Pauses for passwords", systemImage: "lock").foregroundStyle(.orange).font(.callout)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsPanel(tint: .purple)
        .onAppear {
            let editor = SettingsShortcutRecorder(
                id: binding.id,
                context: context.withUndoName(binding.command.displayName)
            )
            recorder = editor
            if recordRequest == binding.id {
                editor.start()
                recordRequest = nil
            }
        }
        .onChange(of: recordRequest) {
            if recordRequest == binding.id {
                recorder?.start()
                recordRequest = nil
            }
        }
        .onChange(of: finding) {
            if finding, recorder?.isRecording == true {
                recorder?.stop()
                controller.setHotkeyRecordingActive(true)
            }
        }
        .onChange(of: recorder?.isRecording) {
            if recorder?.isRecording == true { finding = false }
        }
        .onDisappear { recorder?.stop() }
    }

    private func conflictNotice(_ recorder: SettingsShortcutRecorder, _ alert: ConflictAlert) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                "Already used by " + alert.conflictingCommands.formatted(.list(type: .and)),
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.headline).foregroundStyle(SettingsTint.orange.color)
            Text(
                "Replacing it removes that shortcut from the other command\(alert.conflictingCommands.count == 1 ? "" : "s")."
            )
            HStack {
                Spacer()
                Button("Cancel") { recorder.conflict = nil }
                Button("Replace", role: .destructive) { recorder.replaceConflict(alert) }
            }
        }
        .padding(13)
        .background(SettingsTint.orange.color.opacity(0.11), in: .rect(cornerRadius: 13))
    }

    @ViewBuilder private var notes: some View {
        if let failure = controller.hotkeyRegistrationFailures[binding.command] {
            Label(Self.failureMessage(for: failure), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
        if let modeFailure {
            Label(Self.modeKeyFailureMessage(modeFailure), systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
        ForEach(context.settings.configScriptShortcutConflicts?.overrides.compactMap {
            $0.bindingID == binding.id ? $0.field : nil
        } ?? [], id: \.self) { field in
            SettingsCaption(
                field == .shortcut ? "Shortcut overridden by init.luau" :
                    "Mode key overridden by init.luau"
            )
        }
        ForEach(
            controller.presentationShortcuts().notes(
                for: binding,
                globalBindings: controller.hotkeys.configuration.bindings
            ),
            id: \.self
        ) {
            SettingsCaption($0)
        }
    }
}

struct HotkeyEditRow: View {
    let recorder: SettingsShortcutRecorder
    let binding: HotkeyBinding
    var label = ""
    var mode = false

    private var target: SettingsShortcutRecorder.Target {
        mode ? .mode : .shortcut
    }

    private var current: HotkeyTrigger {
        mode ? binding.modeKey.map(HotkeyTrigger.chord) ?? .unassigned : binding.binding
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(mode ? "Mode key" : "Shortcut").fontWeight(.medium)
                Spacer()
                if !current.isUnassigned {
                    Button { recorder.start(target) } label: {
                        if !label.isEmpty { Text(label).font(.headline) }
                        else { SettingsKeyRow(trigger: current, size: 30) }
                    }.buttonStyle(.plain)
                    Button("Clear") { recorder.clear(mode: mode) }
                }
            }
            if recorder.target == target {
                HStack {
                    KeyRecorderView(
                        accessibilityLabel: "Recording shortcut for \(binding.command.displayName)",
                        allowsBareKeys: mode || binding.command.isPresentationLocal,
                        allowsMouseButtons:!mode && !binding.command.isPresentationLocal,
                        isHyperActive: { recorder.controller.isHyperTriggerActive },
                        onCapture: recorder.capture, onCancel: { if recorder.target == target { recorder.stop() } }
                    ).frame(height: 34)
                    Button("Cancel") { recorder.stop() }
                }
            } else if !mode, let conflict = recorder.conflict {
                HStack {
                    SettingsKeyRow(trigger: conflict.newTrigger, size: 30)
                    Spacer(minLength: 4)
                    Button("Record again") { recorder.start() }
                }
            } else {
                Button { recorder.start(target) } label: {
                    Label(mode ? "Record mode key" : "Record shortcut", systemImage: "record.circle")
                }
            }
        }
        .onDisappear { if recorder.target == target { recorder.stop() } }
    }
}

struct HotkeyModifierSide: View {
    let chord: KeyBinding
    let recorder: SettingsShortcutRecorder

    var body: some View {
        Picker("Modifier side", selection: Binding(get: { chord.side }, set: recorder.setSide)) {
            Text("Either").tag(ModifierSide.either)
            Text("Left").tag(ModifierSide.left)
            Text("Right").tag(ModifierSide.right)
        }.pickerStyle(.segmented)
    }
}

extension HotkeyCommandCard {
    static func failureMessage(for reason: HotkeyRegistrationFailureReason) -> String {
        switch reason {
        case .duplicateBinding:
            return "Failed to register: this key combination is already assigned to another OmniWM command"
        case .systemReserved:
            return "Failed to register: this key combination may be reserved by the system"
        case .eventTapUnavailable:
            return "OmniWM couldn’t capture input. Retry in Troubleshooting."
        }
    }

    static func modeKeyFailureMessage(_ failure: KeyboardModeKeyFailure) -> String {
        switch failure {
        case .duplicateKey:
            "Another command has the same mode key"
        case .overlapsShortcut:
            "A shortcut already uses this key"
        case .unsupportedKey:
            "A mode key is a single key, optionally with Shift. Escape always leaves the mode."
        }
    }
}
