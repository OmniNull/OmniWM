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

        let recipe = try XCTUnwrap(runtime.store.recipes.first)
        let removal = try await catalog.take(try XCTUnwrap(catalog.thing(listing)))

        XCTAssertEqual(runtime.store.recipes, [])
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), [])
        XCTAssertEqual(catalog.status(of: listing), .available)
        XCTAssertFalse(runtime.store.isApproved(recipe))

        try await catalog.putBack(removal)

        XCTAssertEqual(runtime.store.recipes, [recipe])
        XCTAssertTrue(runtime.store.isApproved(recipe))
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), ["Removed"])
        XCTAssertNil(catalog.confirmingRecipe)
    }

    func testAForeignEditOfTheRecipesFileLeavesNothingHalfDone() async throws {
        let runtime = try await recipeRuntime()
        defer { runtime.script.stop() }
        let package = try publishRecipe(firstVersion, command: "Steady", in: runtime.context)
        let catalog = try await runtime.catalog([package])
        let listing = CommunityListing.catalog(package)
        await catalog.installConfirmed(listing)
        await catalog.requestTurnOn(listing)
        await catalog.confirmRecipe(try XCTUnwrap(catalog.confirmingRecipe))
        let recipe = try XCTUnwrap(runtime.store.recipes.first)
        let registry = runtime.store.registryURL
        let edited = { try Data(contentsOf: registry) + Data("\n".utf8) }

        try edited().write(to: registry)
        do {
            _ = try await catalog.take(try XCTUnwrap(catalog.thing(listing)))
            XCTFail("Removed over a foreign edit")
        } catch {}
        XCTAssertEqual(runtime.store.recipes.map(\.name), [recipe.name])
        XCTAssertTrue(FileManager.default.fileExists(atPath: recipe.folder.path))

        try runtime.store.reload()
        let removal = try await catalog.take(try XCTUnwrap(catalog.thing(listing)))
        try edited().write(to: registry)
        try await catalog.putBack(removal)

        XCTAssertEqual(runtime.store.recipes.map(\.name), [recipe.name])
        XCTAssertTrue(FileManager.default.fileExists(atPath: recipe.folder.path))
    }

    func testARecipeThatCannotGoKeepsRunning() async throws {
        let runtime = try await recipeRuntime()
        defer { runtime.script.stop() }
        let package = try publishRecipe(firstVersion, command: "Stays", in: runtime.context)
        let catalog = try await runtime.catalog([package])
        let listing = CommunityListing.catalog(package)
        await catalog.installConfirmed(listing)
        await catalog.requestTurnOn(listing)
        await catalog.confirmRecipe(try XCTUnwrap(catalog.confirmingRecipe))
        let before = runtime.store.recipes, thing = try XCTUnwrap(catalog.thing(listing))
        let backups = runtime.store.root.appendingPathComponent(ShellStyleInstaller.backupsFolder)
        try Data().write(to: backups)

        do {
            _ = try await catalog.take(thing)
            XCTFail("Removed without a backup")
        } catch {}

        XCTAssertEqual(runtime.store.recipes, before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: before[0].folder.path))
        XCTAssertTrue(runtime.store.isApproved(before[0]))
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), ["Stays"])
    }

    func testARecipeThatWaitsForItsReviewKeepsWaiting() async throws {
        let runtime = try await recipeRuntime()
        defer { runtime.script.stop() }
        let package = try publishRecipe(firstVersion, command: "Waits", in: runtime.context)
        let catalog = try await runtime.catalog([package])
        let listing = CommunityListing.catalog(package)
        await catalog.installConfirmed(listing)
        try runtime.store.setEnabled(recipeName, true)
        func checkItWaits() throws {
            let recipe = try XCTUnwrap(runtime.store.recipes.first)
            XCTAssertTrue(recipe.enabled)
            XCTAssertFalse(runtime.store.isApproved(recipe))
            XCTAssertTrue(catalog.awaitsRecipeReview(listing))
            XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), [])
        }
        try checkItWaits()
        let thing = try XCTUnwrap(catalog.thing(listing))

        try await catalog.putBack(try await catalog.take(thing))
        try checkItWaits()

        let backups = runtime.store.root.appendingPathComponent(ShellStyleInstaller.backupsFolder)
        try FileManager.default.removeItem(at: backups)
        try Data().write(to: backups)
        do {
            _ = try await catalog.take(thing)
            XCTFail("Removed without a backup")
        } catch {}
        try checkItWaits()
    }

    func testARecipeThatWasOffComesBackTurnedOff() async throws {
        let runtime = try await recipeRuntime()
        defer { runtime.script.stop() }
        let package = try publishRecipe(firstVersion, command: "Quiet", in: runtime.context)
        let catalog = try await runtime.catalog([package])
        await catalog.installConfirmed(.catalog(package))
        let recipe = try XCTUnwrap(runtime.store.recipes.first)

        try await catalog.putBack(try await catalog.take(try XCTUnwrap(catalog.thing(.catalog(package)))))

        XCTAssertEqual(runtime.store.recipes, [recipe])
        XCTAssertFalse(recipe.enabled)
        XCTAssertFalse(runtime.store.isApproved(recipe))
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), [])
    }

    func testACopiedRecipeThatIsOnOffersReviewWithAndWithoutANewerListing() async throws {
        let runtime = try await recipeRuntime()
        defer { runtime.script.stop() }
        let command = "Copied command"
        let first = try publishRecipe(firstVersion, command: command, in: runtime.context)
        let catalog = try await runtime.catalog([first])
        await catalog.installConfirmed(.catalog(first))
        try runtime.store.setEnabled(recipeName, true)
        runtime.script.startRecipesAfterUserLoad()
        XCTAssertTrue(catalog.awaitsRecipeReview(.catalog(first)))
        XCTAssertEqual(catalog.status(of: .catalog(first)), .installed)

        let second = try publishRecipe(secondVersion, command: command, in: runtime.context)
        try writeIndex([second], in: runtime.context)
        await catalog.reload()
        let newer = CommunityListing.catalog(second)
        XCTAssertEqual(catalog.status(of: newer), .update(installed: firstVersion))
        XCTAssertTrue(catalog.awaitsRecipeReview(newer))
        await catalog.requestUpdate(newer)
        XCTAssertNil(catalog.confirmingRecipe)
        XCTAssertNotNil(catalog.notice)
        XCTAssertEqual(runtime.store.recipes.first?.version, firstVersion)

        await catalog.requestTurnOn(newer)
        await catalog.confirmRecipe(try XCTUnwrap(catalog.confirmingRecipe))
        XCTAssertFalse(catalog.awaitsRecipeReview(newer))
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), [command])
    }

    func testARecipeInstalledElsewhereShowsUpWithoutRescanningCommunity() async throws {
        let runtime = try await recipeRuntime()
        let package = try publishRecipe(firstVersion, command: "Arrived", in: runtime.context)
        let catalog = try await runtime.catalog([package])
        let listing = CommunityListing.catalog(package)
        XCTAssertEqual(catalog.status(of: listing), .available)
        let other = FlexRecipeStore(
            configDirectory: runtime.store.configDirectory, stateDirectory: runtime.store.stateDirectory
        )
        let otherCatalog = try await load([package], in: runtime.context, flexRecipes: other)
        await otherCatalog.installConfirmed(listing)

        XCTAssertTrue(try runtime.store.reload())
        XCTAssertEqual(catalog.status(of: listing), .installed)
    }

    func testARecipeTheCatalogNoLongerListsStaysInCommunity() async throws {
        let runtime = try await recipeRuntime()
        defer { runtime.script.stop() }
        let command = "Unlisted command"
        let package = try publishRecipe(firstVersion, command: command, in: runtime.context)
        let catalog = try await runtime.catalog([package])
        await catalog.installConfirmed(.catalog(package))
        try writeIndex([], in: runtime.context)
        await catalog.reload()

        let local = try XCTUnwrap(catalog.results.first { $0.kind == .flex })
        XCTAssertEqual(local.name, recipeName)
        XCTAssertEqual(catalog.status(of: local), .installed)
        await catalog.requestTurnOn(local)
        await catalog.confirmRecipe(try XCTUnwrap(catalog.confirmingRecipe))
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), [command])
    }

    func testALocalRecipeRowFollowsItsFilesWithoutReloadingCommunity() async throws {
        let runtime = try await recipeRuntime()
        let package = try publishRecipe(firstVersion, command: "Local", in: runtime.context)
        let catalog = try await runtime.catalog([package])
        await catalog.installConfirmed(.catalog(package))
        try writeIndex([], in: runtime.context)
        await catalog.reload()
        let installed = try XCTUnwrap(runtime.store.recipes.first)
        let parked = runtime.store.stateDirectory.appending(path: "parked")
        try FileManager.default.createDirectory(at: runtime.store.stateDirectory, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: installed.folder, to: parked)
        let missing = FlexRecipeStore(
            configDirectory: runtime.store.configDirectory, stateDirectory: runtime.store.stateDirectory
        )
        try missing.load()
        let unresolved = try await load([], in: runtime.context, flexRecipes: missing)
        XCTAssertEqual(unresolved.results.filter { $0.kind == .flex }.map { unresolved.status(of: $0) }, [.available])

        try FileManager.default.moveItem(at: parked, to: installed.folder)
        XCTAssertTrue(try missing.reload())
        XCTAssertEqual(unresolved.results.filter { $0.kind == .flex }.map { unresolved.status(of: $0) }, [.installed])
    }

    func testAnotherPublishersRecipeWithTheSameNameCannotReviewOrTurnOffTheInstalledOne() async throws {
        let runtime = try await recipeRuntime()
        defer { runtime.script.stop() }
        let mine = try publishRecipe(firstVersion, command: "Mine", in: runtime.context)
        let theirs = try publishRecipe(
            firstVersion, command: "Theirs", id: "someone-else/\(recipeName)", in: runtime.context
        )
        let catalog = try await runtime.catalog([mine, theirs])
        await catalog.installConfirmed(.catalog(mine))
        try runtime.store.setEnabled(recipeName, true)
        runtime.script.startRecipesAfterUserLoad()

        XCTAssertTrue(catalog.awaitsRecipeReview(.catalog(mine)))
        XCTAssertFalse(catalog.awaitsRecipeReview(.catalog(theirs)))
        await catalog.requestTurnOn(.catalog(theirs))
        XCTAssertNil(catalog.confirmingRecipe)
        await catalog.turnOff(.catalog(theirs))
        XCTAssertEqual(runtime.store.enabled.map(\.name), [recipeName])
    }

    func testARecipeTheCatalogRemovedIsListedAsRemovedNotAsALocalRecipe() async throws {
        let runtime = try await recipeRuntime()
        let package = try publishRecipe(firstVersion, command: "Removed", in: runtime.context)
        let catalog = try await runtime.catalog([package])
        await catalog.installConfirmed(.catalog(package))
        let removal = CatalogRemoval(id: package.id, reason: "Taken down by its author", critical: false)
        try writeIndex([], removed: [removal], in: runtime.context)
        await catalog.reload()

        XCTAssertFalse(catalog.results.contains { $0.kind == .flex })
        XCTAssertEqual(catalog.removedInstalled.map(\.name), [recipeName])
    }

    func testARefusedTurnOnFreesThePreviewForAWaitingRegistryChange() async throws {
        let runtime = try await recipeRuntime()
        defer { runtime.script.stop() }
        let previewed = try publishRecipe(firstVersion, command: "Previewed", in: runtime.context)
        let waitingCommand = "Waiting command"
        let waiting = try publishRecipe(firstVersion, command: waitingCommand, name: "waiting", in: runtime.context)
        let catalog = try await runtime.catalog([previewed, waiting])
        await catalog.installConfirmed(.catalog(previewed))
        await catalog.installConfirmed(.catalog(waiting))
        try runtime.store.approve(try XCTUnwrap(runtime.store.recipes.first { $0.name == "waiting" }))
        runtime.script.startRecipesAfterUserLoad()

        await catalog.requestTurnOn(.catalog(previewed))
        let confirmation = try XCTUnwrap(catalog.confirmingRecipe)
        let outside = FlexRecipeStore(
            configDirectory: runtime.store.configDirectory, stateDirectory: runtime.store.stateDirectory
        )
        try outside.load()
        try outside.setEnabled("waiting", true)
        runtime.script.recipeRegistryMayHaveChanged()
        await runtime.script.recipeRuntime.startup?.value
        XCTAssertTrue(runtime.script.recipeRuntime.resumesAfterPreparation)

        try Data("omniwm.command('Changed', function() end)".utf8)
            .write(to: confirmation.prepared.recipe.entry, options: .atomic)
        await catalog.confirmRecipe(confirmation)
        XCTAssertNotNil(catalog.notice)
        await runtime.script.recipeRuntime.startup?.value
        XCTAssertEqual(runtime.script.acceptedCommands.map(\.name), [waitingCommand])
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

    private func publishRecipe(
        _ version: String, command: String, name: String? = nil, id: String? = nil, in context: Context
    ) throws -> CatalogPackage {
        let name = name ?? recipeName
        return try publish(id: id, kind: .flex, name: name, version: version, files: [
            CatalogPayloadFile(path: FlexRecipeStore.manifestName, data: Data("""
            return { format = 1, api = \(CatalogPackage.defaultAPI), name = "\(name)", version = "\(version)",
                     title = "Focus keys", license = "MIT", category = "\(CatalogCategory.shortcutsAndModes.rawValue)" }
            """.utf8)),
            CatalogPayloadFile(
                path: FlexRecipeStore.entryName, data: Data("omniwm.command('\(command)', function() end)".utf8)
            )
        ], in: context)
    }
}
