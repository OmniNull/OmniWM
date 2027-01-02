// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMScriptHost

struct ConfigScriptRecipePublication {
    var shortcuts: ConfigScriptShortcutResolution
    var rules: [ConfigScriptRule]
    var commands: [ConfigScriptNamedCommand]
    var placements: [ConfigPlacementPolicy]
    var focusPolicies: [ConfigFocusPolicy] = []
    var bindings: [ConfigScriptBinding]
    var userMasked: Set<KeyBinding> = []
    var userError: ConfigScriptError?
    private var modeNames: Set<String>

    init(
        shortcuts: ConfigScriptShortcutResolution, user: ConfigScriptEvaluation?, preservingRegistrations: Bool
    ) {
        self.shortcuts = shortcuts
        self.shortcuts.preservingRegistrations = preservingRegistrations
        rules = user?.rules ?? []
        commands = user?.namedCommands ?? []
        placements = user?.placements ?? []
        focusPolicies = user?.focusPolicies ?? []
        bindings = user?.bindings ?? []
        modeNames = Set(user?.namedModes.map(\.name) ?? [])
    }

    @MainActor
    mutating func add(_ recipe: PreparedFlexRecipe, settings: SettingsStore, hyperMask: UInt32) throws {
        let evaluation = recipe.evaluation
        let validated = ConfigScriptValidatedShortcuts(
            evaluation.bindings, parsedWith: recipe.hyperMask, hyperMask: hyperMask, forceValidation: true
        )
        if let error = validated.error { throw recipe.failure(error.message, source: error.source, line: error.line) }
        try checkLimits(recipe)
        try checkShortcuts(
            validated.validatedBindings.filter { settings.isCommandFeatureEnabled($0.command) }, for: recipe
        )
        try checkDeclarations(recipe, settings: settings)
        let resolved = validated.resolve(base: [], modes: evaluation.namedModes, settings: settings)
        let recipeBindings = resolved.scriptBindings.map { Self.qualified($0, recipe: recipe.recipe.name) }
        let enabledIDs = Set(resolved.bindings.map(\.id))
        shortcuts.bindings += zip(resolved.scriptBindings, recipeBindings).compactMap {
            enabledIDs.contains($0.id) ? $1 : nil
        }
        shortcuts.scriptBindings += recipeBindings
        shortcuts.namedModes = NamedKeyModes(shortcuts.namedModes.modes + resolved.namedModes.modes)
        shortcuts.commandLabels.merge(resolved.commandLabels) { $1 }
        rules += evaluation.rules
        commands += evaluation.namedCommands
        placements += evaluation.placements
        focusPolicies += evaluation.focusPolicies
        bindings += evaluation.bindings
        modeNames.formUnion(evaluation.namedModes.map(\.name))
    }

    private func checkLimits(_ recipe: PreparedFlexRecipe) throws {
        let evaluation = recipe.evaluation
        let limit = Int(OMNI_CONFIG_DECLARATION_LIMIT)
        guard bindings.count + evaluation.bindings.count <= limit,
              rules.count + evaluation.rules.count <= limit,
              commands.count + evaluation.namedCommands.count <= limit,
              placements.count + evaluation.placements.count <= Int(OMNI_CONFIG_PLACEMENT_LIMIT),
              focusPolicies.count + evaluation.focusPolicies.count <= Int(OMNI_CONFIG_FOCUS_POLICY_LIMIT),
              modeNames.count + evaluation.namedModes.count <= NamedKeyModes.modeLimit
        else { throw recipe.failure("The joined OmniFlex config exceeds a declaration limit.") }
    }

    private func checkShortcuts(_ bindings: [ConfigScriptBinding], for recipe: PreparedFlexRecipe) throws {
        let ordinary = shortcuts.bindings.compactMap { $0.binding.chordBinding }
        let modeKeys = shortcuts.bindings.compactMap(\.modeKey)
        let named = shortcuts.namedModes.modes.flatMap { $0.entries.map(\.binding) }
        let ordinaryAndModes = ordinary + modeKeys
        let allKeys = ordinaryAndModes + named
        for row in bindings {
            let reserved = row.mode == nil ? allKeys : ordinary
            if reserved.contains(where: { $0.conflicts(with: row.chord) }) {
                throw recipe.failure(
                    "Shortcut '\(row.chord.humanReadableString)' is already in use.", source: row.source, line: row.line
                )
            }
            if let key = row.modeKey, ordinaryAndModes.contains(where: { $0.conflicts(with: key) }) {
                throw recipe.failure(
                    "Mode key '\(key.humanReadableString)' is already in use.", source: row.source, line: row.line
                )
            }
        }
    }

    @MainActor
    private func checkDeclarations(_ recipe: PreparedFlexRecipe, settings: SettingsStore) throws {
        let evaluation = recipe.evaluation
        if let mode = evaluation.namedModes.first(where: { modeNames.contains($0.name) }) {
            throw recipe.failure("Mode '\(mode.name)' is already declared.", source: mode.source, line: mode.line)
        }
        let names = Set(commands.map(\.name))
        if let command = evaluation.namedCommands.first(where: { names.contains($0.name) }) {
            throw recipe.failure(
                "Command '\(command.name)' is already declared.", source: command.source, line: command.line
            )
        }
        let ruleIDs = Set(rules.map(\.rule.id)).union(settings.appRules.map(\.id))
        if let rule = evaluation.rules.first(where: { ruleIDs.contains($0.rule.id) }) {
            throw recipe.failure(
                "Rule ID \(rule.rule.id) is already declared.", source: rule.source, line: rule.line
            )
        }
    }

    static func qualified(_ binding: HotkeyBinding, recipe: String) -> HotkeyBinding {
        HotkeyBinding(
            id: "recipe:\(recipe):\(binding.id)", command: binding.command, trigger: binding.binding,
            modeKey: binding.modeKey, repeatWhileHeld: binding.repeatWhileHeld, onRelease: binding.onRelease
        )
    }
}
