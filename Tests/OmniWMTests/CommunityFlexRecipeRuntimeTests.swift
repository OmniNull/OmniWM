// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import XCTest

extension CommunityCatalogTests {
    private var recipeName: String {
        "focus-keys"
    }

    func testTurnOnShowsTheEvaluatedRecipeAndTurnOffRemovesItsCommands() async throws {
        let runtime = try await recipeRuntime()
        let command = "Hello from a recipe"
        let package = try publishRecipe(firstVersion, command: command, in: runtime.context)
        let catalog = try await runtime.catalog([package])
        let listing = CommunityListing.catalog(package)
        await catalog.installConfirmed(listing)
        XCTAssertFalse(catalog.isActive(listing))

        await catalog.requestTurnOn(listing)
        let confirmation = try XCTUnwrap(catalog.confirmingRecipe)
        XCTAssertEqual(confirmation.prepared.preview.commands, [command])
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), [])
        await catalog.confirmRecipe(confirmation)

        XCTAssertNil(catalog.notice)
        XCTAssertTrue(catalog.isActive(listing))
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), [command])
        await catalog.turnOff(listing)
        XCTAssertFalse(catalog.isActive(listing))
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), [])
    }

    func testCancellingTheTurnOnSheetReleasesThePreparedRecipe() async throws {
        let runtime = try await recipeRuntime()
        let package = try publishRecipe(firstVersion, command: "Cancelled", in: runtime.context)
        let catalog = try await runtime.catalog([package])
        let listing = CommunityListing.catalog(package)
        await catalog.installConfirmed(listing)

        await catalog.requestTurnOn(listing)
        XCTAssertNotNil(catalog.confirmingRecipe)
        catalog.cancelRecipe()
        XCTAssertNil(catalog.confirmingRecipe)
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), [])

        await catalog.requestTurnOn(listing)
        XCTAssertNil(catalog.notice)
        XCTAssertNotNil(catalog.confirmingRecipe)
    }

    func testUpdatingARecipeThatIsOnSwitchesAfterTheSheetAndBacksUpTheOldVersion() async throws {
        let runtime = try await recipeRuntime()
        let first = "First command", second = "Second command"
        let installed = try publishRecipe(firstVersion, command: first, in: runtime.context)
        let catalog = try await runtime.catalog([installed])
        await catalog.installConfirmed(.catalog(installed))
        await catalog.requestTurnOn(.catalog(installed))
        await catalog.confirmRecipe(try XCTUnwrap(catalog.confirmingRecipe))
        let before = try XCTUnwrap(runtime.store.recipes.first)

        let next = try publishRecipe(secondVersion, command: second, in: runtime.context)
        try writeIndex([next], in: runtime.context)
        await catalog.reload()
        await catalog.requestUpdate(.catalog(next))
        let confirmation = try XCTUnwrap(catalog.confirmingRecipe)
        XCTAssertEqual(confirmation.prepared.preview.commands, [second])
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), [first])
        await catalog.confirmRecipe(confirmation)

        let after = try XCTUnwrap(runtime.store.recipes.first)
        XCTAssertEqual(after.version, secondVersion)
        XCTAssertTrue(after.enabled)
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), [second])
        XCTAssertFalse(FileManager.default.fileExists(atPath: before.folder.path))
        XCTAssertTrue(try XCTUnwrap(catalog.notice).contains(ShellStyleInstaller.backupsFolder))
    }

    func testAnUpdateWithdrawnBeforeItIsConfirmedIsCancelled() async throws {
        let runtime = try await recipeRuntime()
        let installed = try publishRecipe(firstVersion, command: "Kept", in: runtime.context)
        let catalog = try await runtime.catalog([installed])
        await catalog.installConfirmed(.catalog(installed))
        await catalog.requestTurnOn(.catalog(installed))
        await catalog.confirmRecipe(try XCTUnwrap(catalog.confirmingRecipe))
        let next = try publishRecipe(secondVersion, command: "Withdrawn", in: runtime.context)
        try writeIndex([next], in: runtime.context)
        await catalog.reload()
        await catalog.requestUpdate(.catalog(next))
        let confirmation = try XCTUnwrap(catalog.confirmingRecipe)

        try writeIndex([installed], in: runtime.context)
        await catalog.reload()
        await catalog.confirmRecipe(confirmation)

        XCTAssertNil(catalog.confirmingRecipe)
        XCTAssertEqual(runtime.store.recipes.first?.version, firstVersion)
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), ["Kept"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: confirmation.prepared.recipe.folder.path))
        XCTAssertNotNil(catalog.notice)
    }

    func testRemovingARecipeThatIsOnTurnsItOffFirst() async throws {
        let runtime = try await recipeRuntime()
        let package = try publishRecipe(firstVersion, command: "Removed", in: runtime.context)
        let catalog = try await runtime.catalog([package])
        let listing = CommunityListing.catalog(package)
        await catalog.installConfirmed(listing)
        await catalog.requestTurnOn(listing)
        await catalog.confirmRecipe(try XCTUnwrap(catalog.confirmingRecipe))

        await catalog.remove(listing)

        XCTAssertEqual(runtime.store.recipes, [])
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), [])
        XCTAssertEqual(catalog.status(of: listing), .available)
    }

    @MainActor
    private struct RecipeRuntime {
        let context: Context
        let controller: WMController
        let script: ConfigScriptController
        let test: CommunityCatalogTests

        var store: FlexRecipeStore {
            controller.flexRecipeStore
        }

        func catalog(_ packages: [CatalogPackage]) async throws -> CommunityCatalog {
            let catalog = try await test.load(packages, in: context, flexRecipes: store)
            catalog.flexRuntime = .running(in: controller)
            return catalog
        }
    }

    private func recipeRuntime() async throws -> RecipeRuntime {
        let context = try await context()
        let controller = InputControllerTestSupport.controller(for: self)
        let settings = controller.settings
        settings.hotkeyBindings = []
        let directory = settings.settingsFileURL.deletingLastPathComponent()
        let script = ConfigScriptController(
            fileURL: directory.appending(path: ConfigScriptController.fileName), settings: settings,
            loader: ConfigScriptLoader(store: ConfigScriptStore(fileURL: directory.appending(path: "user-store.json"))),
            wmController: controller, recipeStore: controller.flexRecipeStore
        ) { [weak controller] resolution in
            controller?.updateHotkeyBindings(settings.hotkeyBindings, scriptResolution: resolution)
        }
        controller.configScript = script
        let mask = settings.hyperKeyModifiers.carbonMask
        let empty = try await script.loader.evaluate(Data(), hyperMask: mask)
        XCTAssertTrue(script.apply(.init(versions: [:], result: .success(empty)), hyperMask: mask))
        return RecipeRuntime(context: context, controller: controller, script: script, test: self)
    }

    private func publishRecipe(_ version: String, command: String, in context: Context) throws -> CatalogPackage {
        try publish(kind: .flex, name: recipeName, version: version, files: [
            CatalogPayloadFile(path: FlexRecipeStore.manifestName, data: Data("""
            return { format = 1, api = \(CatalogPackage.defaultAPI), name = "\(recipeName)", version = "\(version)",
                     title = "Focus keys", license = "MIT", category = "\(CatalogCategory.shortcutsAndModes.rawValue)" }
            """.utf8)),
            CatalogPayloadFile(
                path: FlexRecipeStore.entryName, data: Data("omniwm.command('\(command)', function() end)".utf8)
            )
        ], in: context)
    }
}
