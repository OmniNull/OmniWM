// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

final class PreparedFlexRecipe: Sendable {
    struct Mode: Equatable, Sendable {
        let name: String
        let keys: [String]
    }

    struct Preview: Equatable, Sendable {
        let shortcuts: [String]
        let modes: [Mode]
        let ruleCount: Int
        let ruleBundles: [String]
        let placementCount: Int
        let focusPolicyCount: Int
        let commands: [String]
        let events: [ConfigScriptEventKind]
        let timerCount: Int
    }

    let recipe: FlexRecipe
    let installed: FlexRecipe
    let evaluation: ConfigScriptEvaluation
    let versions: [URL: ConfigScriptFileVersion]
    let hyperMask: UInt32
    let store: ConfigScriptStore

    init(
        recipe: FlexRecipe, installed: FlexRecipe, evaluation: ConfigScriptEvaluation,
        versions: [URL: ConfigScriptFileVersion], hyperMask: UInt32, store: ConfigScriptStore
    ) {
        self.recipe = recipe
        self.installed = installed
        self.evaluation = evaluation
        self.versions = versions
        self.hyperMask = hyperMask
        self.store = store
    }

    var preview: Preview {
        Preview(
            shortcuts: evaluation.bindings.filter { $0.mode == nil }.flatMap { binding in
                let chord = binding.chord.humanReadableString
                guard let modeKey = binding.modeKey else { return [chord] }
                return [chord, "\(modeKey.humanReadableString) (mode key)"]
            },
            modes: evaluation.namedModes.map { mode in
                Mode(
                    name: mode.name,
                    keys: evaluation.bindings.filter { $0.mode == mode.id }.map { $0.chord.humanReadableString }
                )
            },
            ruleCount: evaluation.rules.count,
            ruleBundles: Array(Set(evaluation.rules.map(\.rule.bundleId).filter { !$0.isEmpty })).sorted(),
            placementCount: evaluation.placements.count,
            focusPolicyCount: evaluation.focusPolicies.count,
            commands: evaluation.namedCommands.map(\.name),
            events: Set(evaluation.events.map(\.kind)).sorted { $0.rawValue < $1.rawValue },
            timerCount: evaluation.timers.count
        )
    }

    func failure(_ message: String, source: String = FlexRecipeStore.entryName, line: Int? = nil)
        -> FlexRecipeStore.Failure
    {
        let file = source.hasPrefix("/") ? source : recipe.folder.appending(path: source).path
        let location = line.map { ":\($0)" } ?? ""
        return FlexRecipeStore.Failure("\(recipe.name): \(file)\(location): \(message)")
    }
}
