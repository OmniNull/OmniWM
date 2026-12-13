// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

extension ConfigScriptRecipeTests {
    func testCopiedConfigKeepsRecipesWaitingUntilThisMacReviewsThem() async throws {
        let original = Fixture(test: self)
        let command = "Copied command"
        let recipe = try original.install([FlexRecipeStore.entryName: "omniwm.command('\(command)', function() end)"])
        try original.script.turnOnRecipe(await original.script.prepareRecipe(recipe))

        let copy = Fixture(test: self)
        defer { copy.script.stop() }
        try FileManager.default.copyItem(at: original.store.root, to: copy.store.root)
        copy.script.startRecipesAfterUserLoad()
        let copied = try XCTUnwrap(copy.store.enabled.first)
        XCTAssertEqual(copy.script.recipeState(copied.name), FlexRecipeState(awaitingReview: true))
        XCTAssertEqual(copy.script.recipeAttention, .flexRecipesAwaitingReview(count: 1))
        XCTAssertTrue(copy.script.acceptedCommands.isEmpty)
        XCTAssertNil(copy.script.recipeRuntime.startup)

        try copy.script.turnOnRecipe(await copy.script.prepareRecipe(copied))
        XCTAssertEqual(copy.script.acceptedCommands.map(\.name), [command])
        XCTAssertTrue(copy.store.isApproved(copied))
        XCTAssertNil(copy.script.recipeAttention)
        XCTAssertEqual(original.script.acceptedCommands.map(\.name), [command])
    }

    func testKeepOffWritesOffForARecipeWaitingForReview() throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let recipe = try fixture.install([FlexRecipeStore.entryName: "omniwm.command('Waiting', function() end)"])
        try fixture.store.setEnabled(recipe.name, true)
        fixture.script.startRecipesAfterUserLoad()
        XCTAssertTrue(fixture.script.recipeState(recipe.name).awaitingReview)

        try fixture.script.turnOffRecipe(recipe.name)
        XCTAssertEqual(fixture.script.recipeState(recipe.name), FlexRecipeState())
        XCTAssertNil(fixture.script.recipeAttention)
        XCTAssertEqual(reopen(fixture.store).enabled, [])
    }

    func testRegistryEditsApplyLiveAndOwnWritesAreNotReapplied() async throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let command = "Live command"
        let recipe = try fixture.install([FlexRecipeStore.entryName: "omniwm.command('\(command)', function() end)"])
        fixture.script.startRecipesAfterUserLoad()
        try fixture.script.turnOnRecipe(await fixture.script.prepareRecipe(recipe))
        let revision = fixture.script.recipeRuntime.registryRevision
        fixture.script.recipeRegistryMayHaveChanged()
        XCTAssertEqual(fixture.script.recipeRuntime.registryRevision, revision)

        let outside = reopen(fixture.store)
        try outside.setEnabled(recipe.name, false)
        fixture.script.recipeRegistryMayHaveChanged()
        XCTAssertTrue(fixture.script.acceptedCommands.isEmpty)
        XCTAssertFalse(fixture.script.recipeState(recipe.name).running)

        try outside.setEnabled(recipe.name, true)
        fixture.script.recipeRegistryMayHaveChanged()
        await fixture.script.recipeRuntime.startup?.value
        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), [command])
    }

    func testAVersionChangeRetiresTheRunningVersionAndWaitsForReviewOfTheNewOne() async throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let installed = try fixture.install([FlexRecipeStore.entryName: "omniwm.command('First', function() end)"])
        fixture.script.startRecipesAfterUserLoad()
        try fixture.script.turnOnRecipe(await fixture.script.prepareRecipe(installed))
        var next = try fixture.stage(
            [FlexRecipeStore.entryName: "omniwm.command('Second', function() end)"], version: "1.1.0"
        )
        next.enabled = true

        let outside = reopen(fixture.store)
        try outside.replace(next)
        fixture.script.recipeRegistryMayHaveChanged()

        XCTAssertTrue(fixture.script.acceptedCommands.isEmpty)
        XCTAssertEqual(fixture.script.recipeState(installed.name), FlexRecipeState(awaitingReview: true))
        XCTAssertEqual(fixture.store.enabled.map(\.version), [next.version])
    }

    func testAnUnreadableRegistryKeepsTheRunningRecipesUntilItIsFixed() async throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let command = "Kept command"
        let recipe = try fixture.install([FlexRecipeStore.entryName: "omniwm.command('\(command)', function() end)"])
        fixture.script.startRecipesAfterUserLoad()
        try fixture.script.turnOnRecipe(await fixture.script.prepareRecipe(recipe))
        let saved = try Data(contentsOf: fixture.store.registryURL)

        try Data("{".utf8).write(to: fixture.store.registryURL, options: .atomic)
        fixture.script.recipeRegistryMayHaveChanged()
        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), [command])
        guard case .flexRecipeRegistryFailed? = fixture.script.recipeAttention else {
            return XCTFail("The broken registry should be reported.")
        }

        try saved.write(to: fixture.store.registryURL, options: .atomic)
        fixture.script.recipeRegistryMayHaveChanged()
        XCTAssertNil(fixture.script.recipeAttention)
        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), [command])
    }

    func testAnUnresolvedRowSurvivesAnUnrelatedEditAndStartsWhenItsReceiptArrives() async throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let command = "Arrived command"
        let recipe = try fixture.install([FlexRecipeStore.entryName: "omniwm.command('\(command)', function() end)"])
        try fixture.store.approve(recipe)
        try fixture.store.setEnabled(recipe.name, true)
        let parked = fixture.store.stateDirectory.appending(path: "parked")
        try FileManager.default.createDirectory(at: fixture.store.stateDirectory, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: recipe.folder, to: parked)
        fixture.script.startRecipesAfterUserLoad()
        XCTAssertNotNil(fixture.store.problems[recipe.name])
        let registry = try Data(contentsOf: fixture.store.registryURL)

        await processRegistryEvent(in: fixture, until: { true }) {
            try Data("notes".utf8).write(to: recipe.folder.deletingLastPathComponent().appending(path: "notes.txt"))
        }
        XCTAssertEqual(fixture.store.rows.map(\.enabled), [true])
        XCTAssertNotNil(fixture.store.problems[recipe.name])

        await processRegistryEvent(in: fixture, until: { fixture.store.problems.isEmpty }) {
            try FileManager.default.moveItem(at: parked, to: recipe.folder)
        }
        await fixture.script.recipeRuntime.startup?.value
        XCTAssertEqual(try Data(contentsOf: fixture.store.registryURL), registry)
        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), [command])
    }

    func testANewerRevisionDuringAPreparationDiscardsTheStaleStart() async throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let recipe = try fixture.install([FlexRecipeStore.entryName: "omniwm.command('Stale', function() end)"])
        try fixture.store.approve(recipe)
        try fixture.store.setEnabled(recipe.name, true)
        let outside = reopen(fixture.store)
        fixture.script.onRecipePreparationStarted = { [weak script = fixture.script] _ in
            script?.onRecipePreparationStarted = nil
            do {
                try outside.setEnabled(recipe.name, false)
            } catch {
                XCTFail("The outside edit should save: \(error)")
            }
            script?.recipeRegistryMayHaveChanged()
        }

        fixture.script.startRecipesAfterUserLoad()
        let stale = try XCTUnwrap(fixture.script.recipeRuntime.startup)
        await stale.value

        XCTAssertTrue(fixture.script.acceptedCommands.isEmpty)
        XCTAssertNil(fixture.script.recipeRuntime.prepared)
        XCTAssertNil(fixture.script.recipeDiagnostics[recipe.name])
        XCTAssertEqual(fixture.store.enabled, [])
    }

    func testAPassWaitingForAnOpenPreviewResumesWhenThePreviewCloses() async throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let previewed = try fixture.install(
            [FlexRecipeStore.entryName: "omniwm.command('Previewed', function() end)"], name: "previewed"
        )
        let command = "Waiting command"
        let waiting = try fixture.install(
            [FlexRecipeStore.entryName: "omniwm.command('\(command)', function() end)"], name: "waiting"
        )
        try fixture.store.approve(waiting)
        fixture.script.startRecipesAfterUserLoad()
        let preview = try await fixture.script.prepareRecipe(previewed)

        let outside = reopen(fixture.store)
        try outside.setEnabled(waiting.name, true)
        fixture.script.recipeRegistryMayHaveChanged()
        await fixture.script.recipeRuntime.startup?.value
        XCTAssertTrue(fixture.script.recipeRuntime.resumesAfterPreparation)
        XCTAssertTrue(fixture.script.acceptedCommands.isEmpty)

        fixture.script.discardRecipe(preview)
        await fixture.script.recipeRuntime.startup?.value
        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), [command])
    }

    func testAStartCancelledByANewerRevisionResumesTheLatestPass() async throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let first = try fixture.install(
            [FlexRecipeStore.entryName: "omniwm.command('First', function() end)"], name: "first"
        )
        let second = try fixture.install(
            [FlexRecipeStore.entryName: "omniwm.command('Second', function() end)"], name: "second"
        )
        for recipe in [first, second] { try fixture.store.approve(recipe) }
        try fixture.store.setEnabled(first.name, true)
        let outside = reopen(fixture.store)
        fixture.script.onRecipePreparationStarted = { [weak script = fixture.script] _ in
            script?.onRecipePreparationStarted = nil
            do {
                try outside.setEnabled(second.name, true)
            } catch {
                XCTFail("The outside edit should save: \(error)")
            }
            script?.recipeRegistryMayHaveChanged()
        }

        fixture.script.startRecipesAfterUserLoad()
        let cancelled = try XCTUnwrap(fixture.script.recipeRuntime.startup)
        await cancelled.value
        await fixture.script.recipeRuntime.startup?.value

        XCTAssertEqual(Set(fixture.script.acceptedCommands.map(\.name)), ["First", "Second"])
        XCTAssertFalse(fixture.script.recipeRuntime.resumesAfterPreparation)
    }

    func testADanglingRegistryLinkKeepsTheRunningRecipesAndReportsIt() async throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let command = "Linked command"
        let recipe = try fixture.install([FlexRecipeStore.entryName: "omniwm.command('\(command)', function() end)"])
        fixture.script.startRecipesAfterUserLoad()
        try fixture.script.turnOnRecipe(await fixture.script.prepareRecipe(recipe))

        let missing = fixture.store.stateDirectory.appending(path: "missing-dotfiles/\(FlexRecipeStore.registryName)")
        try FileManager.default.removeItem(at: fixture.store.registryURL)
        try FileManager.default.createSymbolicLink(at: fixture.store.registryURL, withDestinationURL: missing)
        fixture.script.recipeRegistryMayHaveChanged()

        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), [command])
        XCTAssertEqual(fixture.store.enabled.map(\.name), [recipe.name])
        guard case .flexRecipeRegistryFailed? = fixture.script.recipeAttention else {
            return XCTFail("The dangling link should be reported.")
        }
        XCTAssertThrowsError(try fixture.script.turnOffRecipe(recipe.name))
    }

    func testARefusedConfirmationLeavesThisMacsApprovalsAndTheRunningSetAlone() async throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let copied = try fixture.install(
            [FlexRecipeStore.entryName: "omniwm.command('Copied', function() end)"], name: "copied"
        )
        let running = try fixture.install(
            [FlexRecipeStore.entryName: "omniwm.command('Running', function() end)"], name: "running"
        )
        try fixture.store.setEnabled(copied.name, true)
        fixture.script.startRecipesAfterUserLoad()
        try fixture.script.turnOnRecipe(await fixture.script.prepareRecipe(running))
        let review = try await fixture.script.prepareRecipe(try XCTUnwrap(fixture.store.enabled.first))
        try reopen(fixture.store).setEnabled(running.name, true)
        try touchRegistry(of: fixture.store)

        XCTAssertThrowsError(try fixture.script.turnOnRecipe(review))
        fixture.script.discardRecipe(review)
        let persisted = reopen(fixture.store)
        XCTAssertFalse(persisted.isApproved(try XCTUnwrap(persisted.recipes.first { $0.name == copied.name })))
        XCTAssertTrue(persisted.isApproved(try XCTUnwrap(persisted.recipes.first { $0.name == running.name })))
        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), ["Running"])
        XCTAssertTrue(fixture.script.recipeState(copied.name).awaitingReview)

        let next = try fixture.stage(
            [FlexRecipeStore.entryName: "omniwm.command('Running next', function() end)"],
            version: "1.1.0", name: running.name
        )
        let update = try await fixture.script.prepareRecipe(next)
        try touchRegistry(of: fixture.store)
        XCTAssertThrowsError(try fixture.script.switchRecipe(update))
        fixture.script.discardRecipe(update)
        XCTAssertTrue(
            reopen(fixture.store)
                .isApproved(try XCTUnwrap(fixture.store.enabled.first { $0.name == running.name }))
        )
        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), ["Running"])
    }

    func testReinstallingAMissingRecipeThatIsOnStartsTheReviewedVersionAndGatesANewOne() async throws {
        for (version, starts) in [("1.0.0", true), ("1.1.0", false)] {
            let fixture = Fixture(test: self)
            let command = "Reinstalled \(version)"
            let payload = ShellStylePayload(name: "restored", source: "catalog:omniwm-tests/restored", files: [
                ShellStyleFile(path: FlexRecipeStore.manifestName, data: Data("return {}".utf8), executable: false),
                ShellStyleFile(
                    path: FlexRecipeStore.entryName,
                    data: Data("omniwm.command('\(command)', function() end)".utf8), executable: false
                )
            ])
            let installed = try await fixture.store.install(payload, version: "1.0.0", catalog: nil)
            try fixture.store.approve(installed)
            try fixture.store.setEnabled(installed.name, true)
            let parked = fixture.store.stateDirectory.appending(path: "parked")
            try FileManager.default.moveItem(at: installed.folder.deletingLastPathComponent(), to: parked)
            fixture.script.startRecipesAfterUserLoad()
            XCTAssertNotNil(fixture.store.problems[installed.name])

            _ = try await fixture.store.install(payload, version: version, catalog: nil)
            await fixture.script.recipeRuntime.startup?.value
            XCTAssertEqual(fixture.script.recipeState(installed.name).running, starts, version)
            XCTAssertEqual(fixture.script.recipeState(installed.name).awaitingReview, !starts, version)
            fixture.script.stop()
        }
    }

    func testAReorderAloneRepublishesTheRecipeOrder() async throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let names = ["first", "second"]
        for name in names {
            let recipe = try fixture.install(
                [FlexRecipeStore.entryName: "omniwm.on('app.activated', function() end)"], name: name
            )
            try fixture.store.approve(recipe)
            try fixture.store.setEnabled(name, true)
        }
        fixture.script.startRecipesAfterUserLoad()
        await fixture.script.recipeRuntime.startup?.value
        XCTAssertEqual(names.map { fixture.script.recipeRuntime.accepted[$0]?.observer?.recipeOrder }, [0, 1])

        let registry = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.store.registryURL))
        var file = try XCTUnwrap(registry as? [String: Any])
        file["recipes"] = Array(try XCTUnwrap(file["recipes"] as? [Any]).reversed())
        try JSONSerialization.data(withJSONObject: file).write(to: fixture.store.registryURL, options: .atomic)
        fixture.script.recipeRegistryMayHaveChanged()

        XCTAssertEqual(fixture.store.rows.map(\.name), names.reversed())
        XCTAssertEqual(names.map { fixture.script.recipeRuntime.accepted[$0]?.observer?.recipeOrder }, [1, 0])
    }

    private func touchRegistry(of store: FlexRecipeStore) throws {
        let data = try Data(contentsOf: store.registryURL)
        try data.write(to: store.registryURL, options: .atomic)
    }

    func testAChangeBetweenTheStartupReadAndTheWatchesIsNotMissed() async throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let command = "Handoff command"
        let recipe = try fixture.install([FlexRecipeStore.entryName: "omniwm.command('\(command)', function() end)"])
        try fixture.store.approve(recipe)
        let outside = reopen(fixture.store)
        fixture.store.onChange = { [weak store = fixture.store] in
            store?.onChange = nil
            do {
                try outside.setEnabled(recipe.name, true)
            } catch {
                XCTFail("The outside edit should save: \(error)")
            }
        }

        fixture.script.startRecipesAfterUserLoad()
        await fixture.script.recipeRuntime.startup?.value
        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), [command])
    }

    private func reopen(_ store: FlexRecipeStore) -> FlexRecipeStore {
        let reopened = FlexRecipeStore(configDirectory: store.configDirectory, stateDirectory: store.stateDirectory)
        XCTAssertNoThrow(try reopened.load())
        return reopened
    }

    private func processRegistryEvent(
        in fixture: Fixture, until condition: @escaping @MainActor () -> Bool, after change: () throws -> Void
    ) async {
        let processed = expectation(description: "The recipe registry observation processes the change")
        processed.assertForOverFulfill = false
        fixture.script.onRecipeRegistryProcessed = {
            if condition() { processed.fulfill() }
        }
        XCTAssertNoThrow(try change())
        await fulfillment(of: [processed], timeout: failureBound)
        fixture.script.onRecipeRegistryProcessed = nil
    }
}
