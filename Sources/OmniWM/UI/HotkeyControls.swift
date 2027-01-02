// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension SettingsControlKey {
    static let keyboard: [Self: Info] = [
        .shortcuts: Info(
            title: "Keyboard shortcuts",
            icon: "keyboard",
            undo: "Keyboard Shortcuts",
            anchors: ["Keyboard Shortcuts"],
            words: ["hotkeys", "turn off", "disable"],
            section: .hotkeys,
            tint: .blue
        ),
        .hyperTrigger: Info(
            title: "Hyper key",
            icon: "keyboard",
            undo: "Hyper Key",
            anchors: ["System Hyper Trigger"],
            words: ["Caps Lock", "mouse button"],
            section: .hotkeys,
            tint: .mint
        ),
        .capsLockTap: Info(
            title: "Toggle Caps Lock on Tap",
            icon: "capslock",
            undo: "Caps Lock on Tap",
            anchors: ["Toggle Caps Lock on Tap"],
            words: ["hyper", "capitalization"],
            caption: "When Caps Lock is the Hyper key, turn this off to ignore solo taps. Hyper shortcuts still work immediately.",
            section: .hotkeys,
            tint: .mint
        ),
        .hyperModifiers: Info(
            title: "Hyper modifiers",
            icon: "command",
            undo: "Hyper Modifiers",
            anchors: ["Hyper Key Modifiers"],
            section: .hotkeys,
            tint: .mint
        ),
        .pauseTimeout: Info(
            title: "Resume shortcuts",
            icon: "timer",
            undo: "Shortcut Pause",
            anchors: ["Pause Timeout", "Keyboard Modes"],
            words: ["prefix", "pause", "window mode"],
            section: .hotkeys,
            tint: .purple
        ),
        .pausePaste: Info(
            title: "Pause pasting from the palette",
            short: "Pause palette paste",
            icon: "lock",
            undo: "Palette Paste",
            anchors: ["Pause Palette Paste During Secure Input"],
            words: ["passwords"],
            section: .hotkeys,
            tint: .orange
        ),
        .explainSecure: Info(
            title: "Explain when shortcuts pause",
            short: "Explain Secure Input",
            icon: "info.circle",
            undo: "Secure Input Explanation",
            anchors: ["Automatically Show Secure Input Explanation"],
            words: ["passwords"],
            section: .hotkeys,
            tint: .orange
        )
    ]
}

struct HotkeyConfiguration: Equatable {
    let set: HotkeySet?
    var trigger: SystemHyperTrigger
    let modifiers: HyperKeyModifiers
    let bindings: [HotkeyBinding]
    let overviewButton: Int64?
}

extension SettingsControlContext {
    func keyboard(_ key: SettingsControlKey) -> SettingsControlValue {
        switch key {
        case .shortcuts: return .toggle(everywhere(
                settings,
                \.hotkeysEnabled,
                field: .init(.generalHotkeysEnabled)
            ) { controller.setHotkeysEnabled(settings.hotkeysEnabled) })
        case .pausePaste: return .toggle(everywhere(
                settings,
                \.pausePalettePasteDuringSecureInput,
                field: .init(.generalPausePalettePasteDuringSecureInput)
            ))
        case .explainSecure: return .toggle(everywhere(
                settings,
                \.showSecureInputExplanation,
                field: .init(.generalShowSecureInputExplanation)
            ))
        case .pauseTimeout:
            let field = everywhere(
                settings.keyboardModes,
                \.pauseTimeoutSeconds,
                field: .init(.keyboardModesPauseTimeoutSeconds)
            ) { controller.updateKeyboardModeSettings() }
            let choices = HotkeySettingsView.pauseTimeoutChoices(including: field.value)
            return .choices(field, [nil] + choices.map(Optional.some)) { seconds in
                guard let seconds else { return "Manually" }
                return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
            }
        case .hyperTrigger:
            let taken = OverviewInputSettingsValidation.hotkeyMouseButtons(settings.hotkeyBindings)
            let allowed = SystemHyperTrigger.selectableMouseButtons
                .filter { settings.overview.mouseButton != $0 && !taken.contains($0) }
            let choices = [.none] + SystemHyperTrigger.selectableKeyCodes.map(SystemHyperTrigger.key) + allowed
                .map(SystemHyperTrigger.mouseButton)
            let field = hotkeyConfiguration(field: .init(.generalSystemHyperTrigger)).map(\.trigger)
            return .choices(field, choices) { trigger in
                if case let .key(code) = trigger { return KeySymbolMapper.keyName(code) }
                return trigger.humanReadableString
            }
        case .capsLockTap:
            let field = everywhere(
                settings,
                \.capsLockTapEnabled,
                field: .init(.generalCapsLockTapEnabled)
            ) { controller.updateHotkeyBindings(settings.hotkeyBindings) }
            return .toggle(SettingsField(
                read: field.read,
                isShared: field.isShared,
                isAvailable: settings.systemHyperTrigger.requiresCapsLockRemap,
                mark: field.mark,
                write: field.write,
                capture: field.capture
            ))
        case .hyperModifiers:
            let choices = HyperKeyModifiers.allModifierFlags
                .reduce([UInt32(0)]) { masks, flag in masks + masks.map { $0 | flag } }
                .compactMap(HyperKeyModifiers.init(carbonMask:))
            return .choices(hyperModifiers, choices) { $0.symbolsString }
        default: return .nothing
        }
    }

    var hyperModifiers: SettingsField<HyperKeyModifiers> {
        let field = hotkeyConfiguration(field: .init(.generalHyperKeyModifiers))
        return SettingsField(
            read: { settings.hyperKeyModifiers }, mark: field.mark,
            write: { next in
                let before = settings.hyperKeyModifiers
                settings.edit { settings.hyperKeyModifiers = next }
                if settings.hyperKeyModifiers != before {
                    controller.updateHotkeyBindings(settings.hotkeyBindings, force: true)
                }
            },
            capture: field.capture
        )
    }

    func hotkeyConfiguration(
        field mark: SettingsFieldMark, force: Bool = true
    ) -> SettingsField<HotkeyConfiguration> {
        everywhere(read: {
            HotkeyConfiguration(
                set: settings.hotkeySet,
                trigger: settings.systemHyperTrigger,
                modifiers: settings.hyperKeyModifiers,
                bindings: settings.hotkeyBindings,
                overviewButton: settings.overview.mouseButton
            )
        }, write: { next in
            if let button = next.trigger.mouseButtonNumber,
               button == settings.overview.mouseButton || next.bindings.contains(where: {
                   $0.binding.mouseButtonBinding?.button == button
               }) { return }
            settings.edit {
                if settings.hyperKeyModifiers != next.modifiers { settings.hyperKeyModifiers = next.modifiers }
                if settings.hotkeyBindings != next.bindings { settings.hotkeyBindings = next.bindings }
                if settings.hotkeySet != next.set { settings.hotkeySet = next.set }
                if settings.systemHyperTrigger != next.trigger { settings.systemHyperTrigger = next.trigger }
            }
        }, field: mark, apply: { controller.updateHotkeyBindings(settings.hotkeyBindings, force: force) })
    }

    func resetShortcuts() {
        let state = hotkeyConfiguration(field: .init(.hotkeys, .generalHyperKeyModifiers, .generalSystemHyperTrigger))
        withUndoName("Reset Shortcuts").change(state) {
            settings.edit { settings.resetHotkeysToDefaults() }
            controller.updateHotkeyBindings(settings.hotkeyBindings, force: true)
        }
    }
}

struct HotkeyOptions: View {
    let context: SettingsControlContext
    let pane: HotkeyPane?
    let open: (HotkeyPane) -> Void
    @State private var hearsKeys = true
    @State private var confirming = false

    private var settings: SettingsStore {
        context.settings
    }

    var body: some View {
        switch pane {
        case .set: HotkeySetCard(context: context)
        case .hyper: hyper
        case .modes: modes
        case .secure: secure
        case .reset: reset
        default: EmptyView()
        }
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                SettingsCardTitle(title: "Keyboard", icon: "keyboard", tint: .mint)
                Spacer()
                Menu {
                    Button("Reset to Defaults…") { open(.reset) }
                } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            button(
                .set,
                "Shortcut set",
                !settings.hotkeysEnabled ? "Off" :
                    settings.hotkeySet.map { "\($0.directions.title), \($0.hold.title)" } ?? "Choose…"
            )
            Divider()
            button(
                .hyper,
                "Hyper key",
                settings.systemHyperTrigger == .none ? "None" :
                    settings.hyperKeyModifiers.symbolsString + "   " + settings.systemHyperTrigger.humanReadableString
            )
            Divider()
            button(.modes, "Keyboard modes", "Prefix and window")
            Divider()
            button(.secure, "Password entry", "Secure Input")
        }
        .padding(16)
        .settingsPanel(tint: .mint)
    }

    private func button(_ target: HotkeyPane, _ name: String, _ detail: String) -> some View {
        Button { open(target) } label: {
            HStack {
                Text(name).fontWeight(.medium).foregroundStyle(pane == target ? Color.accentColor : .primary)
                Spacer(minLength: 6)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.frame(minHeight: 31).contentShape(.rect)
        }.buttonStyle(.plain)
    }

    private func option(_ key: SettingsControlKey) -> some View {
        SettingsControlView(key: key, context: context).modifier(SettingsPinnable(block: .control(key), display: nil))
    }

    private var hyper: some View {
        SettingsCard(title: "Hold for Hyper", icon: "keyboard", tint: .purple) {
            option(.hyperTrigger)
            SettingsCaption(
                "Hold this key or mouse button to press the modifiers below together. Choose None for an external Hyper key."
            )
            if let failure = context.controller.systemHyperTriggerFailure {
                Text(
                    failure == .eventTapUnavailable ? "Input unavailable. Retry in Troubleshooting." :
                        "Caps Lock remapping failed."
                ).foregroundStyle(.orange)
            }
            Divider()
            option(.capsLockTap)
            Divider()
            Text("Hyper modifiers").fontWeight(.medium)
            let field = context.hyperModifiers
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), alignment: .leading)], alignment: .leading) {
                ForEach(HyperKeyModifiers.allModifierFlags, id: \.self) { flag in
                    let enabled = field.value.contains(flag)
                    Toggle(
                        KeySymbolMapper.modifierSymbols(flag) + " " + KeySymbolMapper.modifierNames(flag),
                        isOn: Binding(get: { enabled }, set: { on in
                            if let next = field.read().setting(flag, included: on) {
                                context.control(.hyperModifiers).choose(next, in: field)
                            }
                        })
                    ).disabled(enabled && field.value.modifierCount <= HyperKeyModifiers.minimumModifierCount)
                }
            }
            .modifier(SettingsPinnable(block: .control(.hyperModifiers), display: nil))
            .settingsField(field.mark)
            SettingsCaption("Choose at least two. Other modifiers can combine with Hyper.")
            permission
        }
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !hearsKeys {
                Divider()
                LabeledContent("macOS blocks OmniWM’s shortcuts") {
                    Button("Open System Settings", action: PrivacyPage.inputMonitoring.open)
                }
                SettingsCaption("Turn on OmniWM under \(PrivacyPage.inputMonitoring.name).")
            }
        }
        .onAppear(perform: listenAgain)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            listenAgain()
        }
    }

    private func listenAgain() {
        let now = HotkeyCenter.inputMonitoringAccess == .granted
        guard now != hearsKeys else { return }
        hearsKeys = now
        if now { context.controller.updateHotkeyBindings(settings.hotkeyBindings, force: true) }
    }

    private var modes: some View {
        SettingsCard(title: "Keyboard modes", icon: "command", tint: .purple) {
            SettingsCaption("Give Prefix or Window mode a shortcut, then choose a single mode key for each command.")
            ForEach(settings.hotkeyBindings.filter { if case .keyboardMode = $0.command { return true }
                return false
            }) { row in
                Button { open(.command(row.id)) } label: {
                    LabeledContent(
                        row.command.displayName,
                        value: HotkeySettingsDisplayModel.displayString(for: row.binding)
                    ).contentShape(.rect)
                }.buttonStyle(.plain).padding(.vertical, 4)
            }
            Divider()
            option(.pauseTimeout)
            SettingsCaption("While paused, only Pause or Resume Shortcuts and Leave Keyboard Mode work.")
            permission
        }
    }

    private var secure: some View {
        SettingsCard(title: "Password entry", icon: "lock", tint: .orange) {
            SettingsCaption(
                "When an app uses Secure Input, keyboard modes and shortcuts marked with a lock pause. Add Control or Command to a shortcut to keep it working."
            )
            option(.pausePaste)
            SettingsCaption(
                "Turn this off if an app keeps Secure Input on in the background. Locked shortcuts still pause."
            )
            Divider()
            option(.explainSecure)
        }
    }

    private var reset: some View {
        SettingsCard(title: "Reset shortcuts", icon: "arrow.counterclockwise", tint: .orange) {
            Text("Restore the standard shortcuts, mode keys and Hyper settings.")
            Button("Reset to Defaults…", role: .destructive) { confirming = true }
                .settingsField(.hotkeys)
                .confirmationDialog("Reset all shortcuts?", isPresented: $confirming) {
                    Button("Reset Shortcuts", role: .destructive) { context.resetShortcuts() }
                    Button("Cancel", role: .cancel) {}
                }
        }
    }
}
