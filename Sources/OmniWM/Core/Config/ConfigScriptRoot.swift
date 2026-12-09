// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ConfigScriptRoot: Sendable {
    enum ID: Hashable, Sendable {
        case user
        case recipe(String)
    }

    let id: ID
    let entry: URL
    let packageRoot: URL?
    let chunkName: String
    let store: ConfigScriptStore
    let ruleNamespace: String?
    let fileDigests: [String: String]?

    var heapLimit: Int {
        packageRoot == nil ? ConfigScriptLoader.heapLimit : ConfigScriptLoader.recipeHeapLimit
    }

    init(user entry: URL, store: ConfigScriptStore) {
        id = .user
        self.entry = entry.standardizedFileURL
        packageRoot = nil
        chunkName = "@init.luau"
        self.store = store
        ruleNamespace = nil
        fileDigests = nil
    }

    init(recipe: FlexRecipe, store: ConfigScriptStore) throws {
        id = .recipe(recipe.name)
        entry = recipe.entry.standardizedFileURL
        packageRoot = try SettingsFileAccess.canonicalURL(for: recipe.folder)
        chunkName = "@flex/\(recipe.name)/\(FlexRecipeStore.entryName)"
        self.store = store
        fileDigests = recipe.receipt.files
        if let origin = recipe.receipt.origin {
            ruleNamespace = "\(origin.repository)/\(origin.kind)/\(origin.path)"
        } else {
            ruleNamespace = recipe.name
        }
    }
}
