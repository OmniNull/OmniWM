// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import XCTest

extension CommunityCatalogTests {
    private var recipe: String {
        "focus-keys"
    }

    func testAnOmniFlexRecipeInstallsTurnedOffUpdatesAndIsRemovedToBackups() async throws {
        let context = try await context()
        let store = FlexRecipeStore(
            configDirectory: context.root.appendingPathComponent("config", isDirectory: true),
            stateDirectory: context.root.appendingPathComponent("state", isDirectory: true)
        )
        let first = try publish(
            kind: .flex, name: recipe, version: firstVersion, files: recipeFiles(firstVersion), in: context
        )
        let catalog = try await load([first], in: context, flexRecipes: store)
        XCTAssertTrue(
            CatalogPackage.capabilityLines(kind: .flex, capabilities: .init())
                .contains("Arrives turned off")
        )

        await catalog.installConfirmed(.catalog(first))

        XCTAssertNil(catalog.notice)
        XCTAssertEqual(catalog.status(of: .catalog(first)), .installed)
        let installed = try XCTUnwrap(store.recipes.first)
        XCTAssertEqual(installed.name, recipe)
        XCTAssertEqual(installed.version, firstVersion)
        XCTAssertFalse(installed.enabled)
        XCTAssertFalse(catalog.isActive(.catalog(first)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.entry.path))

        let second = try publish(
            kind: .flex, name: recipe, version: secondVersion, files: recipeFiles(secondVersion), in: context
        )
        try writeIndex([second], in: context)
        await catalog.reload()
        XCTAssertEqual(catalog.status(of: .catalog(second)), .update(installed: firstVersion))
        await catalog.requestUpdate(.catalog(second))
        XCTAssertNil(catalog.pendingUpdate)
        XCTAssertEqual(catalog.status(of: .catalog(second)), .installed)
        let updated = try XCTUnwrap(store.recipes.first)
        XCTAssertEqual(updated.version, secondVersion)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.folder.path))
        let backup = try XCTUnwrap(catalog.notice)
        XCTAssertTrue(backup.contains(ShellStyleInstaller.backupsFolder))

        await catalog.takeOrNote(.catalog(second))
        XCTAssertEqual(store.recipes, [])
        XCTAssertEqual(catalog.status(of: .catalog(second)), .available)
        XCTAssertFalse(FileManager.default.fileExists(atPath: updated.folder.path))
    }

    func testACatalogWithoutTheRecipeStoreRefusesToInstallARecipe() async throws {
        let context = try await context()
        let package = try publish(
            kind: .flex, name: recipe, version: firstVersion, files: recipeFiles(firstVersion), in: context
        )
        let catalog = try await load([package], in: context)
        let outcome = await catalog.installConfirmed(.catalog(package))
        XCTAssertEqual(catalog.status(of: .catalog(package)), .available)
        XCTAssertEqual(outcome, .failed("OmniFlex recipes aren't available here"))
    }

    private func recipeFiles(_ version: String) -> [CatalogPayloadFile] {
        [
            CatalogPayloadFile(path: FlexRecipeStore.manifestName, data: Data("""
            return { format = 1, api = \(CatalogPackage.defaultAPI), name = "\(recipe)", version = "\(version)",
                     title = "Focus keys", license = "MIT", category = "\(CatalogCategory.shortcutsAndModes.rawValue)" }
            """.utf8)),
            CatalogPayloadFile(path: FlexRecipeStore.entryName, data: Data("return {}".utf8))
        ]
    }
}
