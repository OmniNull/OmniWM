// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
import OmniWMIPC

enum HotkeyBindingRegistry {
    private static let defaultBindings = DefaultHotkeyBindings.all()
    private static let bindingsByID = Dictionary(
        defaultBindings.map { ($0.id, $0) },
        uniquingKeysWith: { first, _ in first }
    )

    static func defaults(in set: HotkeySet? = nil) -> [HotkeyBinding] {
        set.map { set in defaultBindings.map { binding($0, in: set) } } ?? defaultBindings
    }

    private static func binding(_ original: HotkeyBinding, in set: HotkeySet) -> HotkeyBinding {
        guard !original.command.isPresentationLocal else { return original }
        return HotkeyBinding(id: original.id, command: original.command, trigger: set.trigger(for: original.id))
    }

    static func command(for id: String) -> HotkeyCommand? {
        defaultBinding(for: id)?.command
    }

    static func defaultBinding(for id: String, in set: HotkeySet? = nil) -> HotkeyBinding? {
        if let original = bindingsByID[id] { return set.map { binding(original, in: $0) } ?? original }
        guard let spec = ActionCatalog.dynamicSpec(for: id) else { return nil }
        return HotkeyBinding(id: id, command: spec.command, binding: spec.defaultBinding)
    }

    static func makeBinding(id: String, binding: KeyBinding) -> HotkeyBinding? {
        guard let command = command(for: id) else { return nil }
        return HotkeyBinding(id: id, command: command, binding: binding)
    }

    static func makeBinding(id: String, trigger: HotkeyTrigger, modeKey: KeyBinding? = nil) -> HotkeyBinding? {
        guard let command = command(for: id) else { return nil }
        return HotkeyBinding(id: id, command: command, trigger: trigger, modeKey: modeKey)
    }

    static func reconcilingWorkspaceNumberBindings(
        _ bindings: [HotkeyBinding],
        workspaceNames: [String]
    ) -> [HotkeyBinding] {
        let existing = Dictionary(bindings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let workspaceBindings = Set(workspaceNames.compactMap(WorkspaceIDPolicy.workspaceNumber(from:)))
            .sorted()
            .flatMap(ActionCatalog.workspaceNumberSpecs(forWorkspaceNumber:))
            .map { spec in
                existing[spec.id] ?? HotkeyBinding(id: spec.id, command: spec.command, binding: spec.defaultBinding)
            }
        var result = bindings.filter {
            bindingsByID[$0.id] != nil || ActionCatalog.shellToggleSpec(for: $0.id) != nil
                || ActionCatalog.openAppBundleID(for: $0.id) != nil
                || ActionCatalog.shellAppSpec(for: $0.id) != nil
        }
        let groups = Dictionary(grouping: workspaceBindings) { rowGroup(of: $0.id) }
        let insertions = groups.map { group, rows in
            (index: result.lastIndex { rowGroup(of: $0.id) == group }.map { $0 + 1 } ?? result.count, rows: rows)
        }
        for insertion in insertions.sorted(by: { $0.index > $1.index }) {
            result.insert(contentsOf: insertion.rows, at: insertion.index)
        }
        return result
    }

    static func reconcilingShellToggleBindings(_ bindings: [HotkeyBinding], names: [String]) -> [HotkeyBinding] {
        reconcilingDynamicBindings(
            bindings,
            specs: names.compactMap(ActionCatalog.shellToggleSpec(name:)),
            isMember: { ActionCatalog.shellToggleSpec(for: $0) != nil }
        )
    }

    static func reconcilingOpenAppBindings(_ bindings: [HotkeyBinding], bundleIDs: [String]) -> [HotkeyBinding] {
        reconcilingDynamicBindings(
            bindings,
            specs: bundleIDs.compactMap(ActionCatalog.openAppSpec(bundleID:)),
            isMember: { ActionCatalog.openAppBundleID(for: $0) != nil }
        )
    }

    private static func reconcilingDynamicBindings(
        _ bindings: [HotkeyBinding],
        specs: [ActionSpec],
        isMember: (String) -> Bool
    ) -> [HotkeyBinding] {
        let current = Set(specs.map(\.id))
        var rows = Dictionary(
            bindings
                .filter {
                    isMember($0.id) && (!$0.binding.isUnassigned || $0.modeKey != nil || current.contains($0.id))
                }
                .map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for spec in specs where rows[spec.id] == nil {
            rows[spec.id] = HotkeyBinding(id: spec.id, command: spec.command, binding: spec.defaultBinding)
        }
        return bindings.filter { !isMember($0.id) } + rows.keys.sorted().compactMap { rows[$0] }
    }

    private static func rowGroup(of id: String) -> WorkspaceNumberActionKind? {
        WorkspaceNumberActionKind.parse(id)?.kind.rowGroup
    }

    static func resolve(_ persisted: [PersistedHotkeyBinding]) throws -> [HotkeyBinding] {
        var overrides: [String: PersistedHotkeyBinding] = [:]
        for entry in persisted {
            guard let command = command(for: entry.id) else {
                if ActionCatalog.visibility(for: entry.id) == .unassignable {
                    throw HotkeyBindingResolutionError.unassignableActionID(entry.id)
                }
                throw HotkeyBindingResolutionError.unknownActionID(entry.id)
            }
            guard overrides[entry.id] == nil else {
                throw HotkeyBindingResolutionError.duplicateActionID(entry.id)
            }
            try validateSavedTrigger(entry.binding, modeKey: entry.modeKey, command: command, id: entry.id)
            overrides[entry.id] = entry
        }
        let takenTriggers = persisted.compactMap { entry in
            command(for: entry.id)?.isPresentationLocal == false ? entry.binding : nil
        }
        let staticBindings = defaultBindings.map { binding in
            HotkeyBinding(
                id: binding.id,
                command: binding.command,
                trigger: overrides[binding.id]?.binding ?? triggerForMissingEntry(binding, taken: takenTriggers),
                modeKey: overrides[binding.id]?.modeKey
            )
        }
        let workspaceNumberBindings = persisted
            .filter { bindingsByID[$0.id] == nil }
            .compactMap { makeBinding(id: $0.id, trigger: $0.binding, modeKey: $0.modeKey) }
        return staticBindings + workspaceNumberBindings
    }

    static let idsGivenTheirDefaultWhenMissing: Set<String> = ["undo", "redo"]

    private static func triggerForMissingEntry(_ binding: HotkeyBinding, taken: [HotkeyTrigger]) -> HotkeyTrigger {
        if binding.command.isPresentationLocal { return binding.binding }
        guard idsGivenTheirDefaultWhenMissing.contains(binding.id),
              !taken.contains(where: { $0.conflicts(with: binding.binding) })
        else { return .unassigned }
        return binding.binding
    }

    static func validateSavedTrigger(
        _ trigger: HotkeyTrigger, modeKey: KeyBinding?, command: HotkeyCommand, id: String
    ) throws {
        if command.isPresentationLocal {
            guard modeKey == nil, PresentationShortcuts.isValidLocalTrigger(trigger, for: command)
            else { throw HotkeyBindingResolutionError.invalidPresentationShortcut(id) }
        } else if trigger == .presentationDefault {
            throw HotkeyBindingResolutionError.invalidPresentationShortcut(id)
        }
    }

    static func canonicalizeSavedID(_ id: String) -> String {
        id == "centerColumn" ? "alignColumn.center" : id
    }

    static func canonicalizeTrigger(_ trigger: HotkeyTrigger) -> HotkeyTrigger {
        switch trigger {
        case .unassigned,
             .presentationDefault:
            return trigger
        case let .chord(binding):
            return binding.isUnassigned ? .unassigned : .chord(binding)
        case .mouseButton:
            return trigger
        }
    }

    static func canonicalizeModeKey(_ modeKey: KeyBinding?) -> KeyBinding? {
        guard let modeKey, !modeKey.isUnassigned else { return nil }
        return modeKey
    }

    static func retargetingHyperChords(
        _ bindings: [HotkeyBinding],
        in set: HotkeySet? = nil,
        following: [String: HotkeyTrigger] = [:],
        to composition: HyperKeyModifiers
    ) -> [HotkeyBinding] {
        let encoded = bindings.map { ($0, $0.binding.humanReadableString) }
        KeySymbolMapper.setHyperKeyModifiers(composition)
        return encoded.map { binding, string in
            guard !binding.binding.isUnassigned,
                  binding.binding == following[binding.id]
                  || binding.binding != defaultBinding(for: binding.id, in: set)?.binding,
                  let trigger = HotkeyTrigger.fromHumanReadable(string)
            else { return binding }
            return HotkeyBinding(id: binding.id, command: binding.command, trigger: trigger, modeKey: binding.modeKey)
        }
    }
}
