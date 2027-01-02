// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension SettingsStore {
    func forgetTriggersThatLeftHyper() {
        guard !triggersFollowingHyper.isEmpty else { return }
        for row in hotkeyBindings where triggersFollowingHyper[row.id] != row.binding {
            triggersFollowingHyper[row.id] = nil
        }
    }

    func applyHyperKeyModifiers(_ modifiers: HyperKeyModifiers) {
        guard modifiers != hyperKeyModifiersStorage else { return }
        let moved = HotkeyBindingRegistry.retargetingHyperChords(
            hotkeyBindings, in: hotkeySet, following: triggersFollowingHyper, to: modifiers
        )
        for (old, new) in zip(hotkeyBindings, moved) where old.binding != new.binding {
            triggersFollowingHyper[new.id] = new.binding
        }
        hyperKeyModifiersStorage = modifiers
        hotkeyBindings = moved
        scheduleSave()
    }

    func isCommandFeatureEnabled(_ command: HotkeyCommand) -> Bool {
        switch command {
        case .presentation(.overview): overview.enabled
        case .presentation(.quakeTerminal): quakeTerminal.enabled
        default: true
        }
    }

    func updateBinding(for commandId: String, newBinding: KeyBinding) {
        updateTrigger(for: commandId, newTrigger: newBinding.isUnassigned ? .unassigned : .chord(newBinding))
    }

    func updateTrigger(for commandId: String, newTrigger: HotkeyTrigger) {
        guard let index = hotkeyBindings.firstIndex(where: { $0.id == commandId }) else { return }
        hotkeyBindings[index] = HotkeyBinding(
            id: hotkeyBindings[index].id,
            command: hotkeyBindings[index].command,
            trigger: newTrigger,
            modeKey: hotkeyBindings[index].modeKey
        )
    }

    func updateModeKey(for commandId: String, newModeKey: KeyBinding?) {
        guard let index = hotkeyBindings.firstIndex(where: { $0.id == commandId }) else { return }
        guard !hotkeyBindings[index].command.isPresentationLocal else { return }
        hotkeyBindings[index].modeKey = HotkeyBindingRegistry.canonicalizeModeKey(newModeKey)
    }

    func clearBinding(for commandId: String) {
        updateBinding(for: commandId, newBinding: .unassigned)
    }

    func resetBindings(for commandId: String) {
        triggersFollowingHyper[commandId] = nil
        guard let defaultBinding = HotkeyBindingRegistry.defaultBinding(for: commandId, in: hotkeySet),
              let index = hotkeyBindings.firstIndex(where: { $0.id == commandId })
        else { return }
        hotkeyBindings[index] = defaultBinding
    }

    func findConflicts(for trigger: HotkeyTrigger, excluding commandId: String) -> [HotkeyBinding] {
        if let command = HotkeyBindingRegistry.command(for: commandId), command.isPresentationLocal {
            return PresentationShortcuts.overlappingLocals(for: trigger, command: command, in: hotkeyBindings)
        }
        return hotkeyBindings.filter { row in
            row.id != commandId && !row.command.isPresentationLocal && row.binding.conflicts(with: trigger)
        }
    }
}

struct DynamicHotkeyInputs: Equatable {
    let bindings: [HotkeyBinding]
    let workspaceNames: Set<String>
    let shellNames: Set<String>
    let bundleIDs: Set<String>
}

extension SettingsStore {
    func resetHotkeysToDefaults() {
        hyperKeyModifiers = SettingsStore.defaultExport.hyperKeyModifiers
        hotkeySet = hotkeySet?.printed(on: .now)
        hotkeyBindings = withDynamicHotkeys(HotkeyBindingRegistry.defaults(in: hotkeySet))
        triggersFollowingHyper = [:]
        systemHyperTrigger = SettingsStore.defaultExport.systemHyperTrigger
        capsLockTapEnabled = SettingsStore.defaultExport.capsLockTapEnabled
    }

    func withDynamicHotkeys(_ bindings: [HotkeyBinding]) -> [HotkeyBinding] {
        let workspaceNames = workspaces.configuredNames() + (liveWorkspaceNamesForHotkeys?() ?? [])
        let shellNames = liveShellNamesForHotkeys?() ?? []
        let bundleIDs = launcher.entries.compactMap(\.bundleIdentifier)
        let inputs = DynamicHotkeyInputs(
            bindings: bindings,
            workspaceNames: Set(workspaceNames),
            shellNames: Set(shellNames),
            bundleIDs: Set(bundleIDs)
        )
        if let lastDynamicHotkeys, lastDynamicHotkeys.inputs == inputs { return lastDynamicHotkeys.result }
        let result = HotkeyBindingRegistry.reconcilingOpenAppBindings(
            HotkeyBindingRegistry.reconcilingShellToggleBindings(
                HotkeyBindingRegistry.reconcilingWorkspaceNumberBindings(bindings, workspaceNames: workspaceNames),
                names: shellNames
            ),
            bundleIDs: bundleIDs
        )
        lastDynamicHotkeys = (inputs, result)
        return result
    }

    func workspacesDidChange(configuredNamesChanged: Bool) {
        if configuredNamesChanged { reconcileDynamicHotkeys() }
        scheduleSave()
    }

    func reconcileDynamicHotkeys() {
        let reconciled = withDynamicHotkeys(hotkeyBindings)
        if reconciled != hotkeyBindings {
            hotkeyBindings = reconciled
            if !isApplyingExport {
                onDynamicHotkeysChanged?()
            }
        }
    }
}
