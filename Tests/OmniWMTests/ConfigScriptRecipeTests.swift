// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import Foundation
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ConfigScriptRecipeTests: XCTestCase {
    func testPreparingRetainsTheReviewedBytesAndRejectsAChangedModule() async throws {
        let fixture = Fixture(test: self)
        let original = "Reviewed command"
        let replacement = "Different command"
        let recipe = try fixture.install([
            FlexRecipeStore.entryName: "require('./commands')",
            "commands.luau": "omniwm.command('\(original)', function() end)\nreturn true"
        ])
        let prepared = try await fixture.script.prepareRecipe(recipe)
        XCTAssertEqual(prepared.preview.commands, [original])
        XCTAssertTrue(fixture.script.acceptedCommands.isEmpty)
        try Data("omniwm.command('\(replacement)', function() end)\nreturn true".utf8)
            .write(to: recipe.folder.appending(path: "commands.luau"), options: .atomic)

        XCTAssertThrowsError(try fixture.script.turnOnRecipe(prepared))
        XCTAssertTrue(fixture.script.acceptedCommands.isEmpty)
        XCTAssertTrue(fixture.store.enabled.isEmpty)
    }

    func testTurnOnRoutesBothRootsAndTurnOffPreservesTheUserQueue() async throws {
        let fixture = Fixture(test: self)
        let user = "User command"
        let recipeCommand = "Recipe command"
        try await fixture.applyUser("""
        omniwm.command('\(user)', function()
            assert(omniwm.store.get('seen') == nil)
        end)
        """)
        let userQueue = try XCTUnwrap(fixture.script.callbackQueue)
        await userQueue.waitUntilParked()
        let recipe = try fixture.install([
            FlexRecipeStore.entryName: """
            omniwm.on('config.reloaded', function() omniwm.store.set('seen', true) end)
            omniwm.command('\(recipeCommand)', function() assert(omniwm.store.get('seen') == true) end)
            """
        ])
        let prepared = try await fixture.script.prepareRecipe(recipe)
        XCTAssertEqual(prepared.preview.events, [.configReloaded])
        try fixture.script.turnOnRecipe(prepared)
        let recipeQueue = try XCTUnwrap(fixture.script.recipeCallbackQueue(recipe.name))
        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), [user, recipeCommand])
        let recipeFunction = try XCTUnwrap(fixture.script.acceptedCommands.last).function
        let userFunction = try XCTUnwrap(fixture.script.acceptedCommands.first).function
        XCTAssertEqual(fixture.controller.enqueueConfigFunction(recipeFunction), .executed)
        XCTAssertEqual(fixture.controller.enqueueConfigFunction(userFunction), .executed)
        await recipeQueue.waitUntilParked()
        await userQueue.waitUntilParked()
        XCTAssertNil(fixture.script.recipeDiagnostics[recipe.name])
        XCTAssertNil(fixture.script.diagnostic)

        try fixture.script.turnOffRecipe(recipe.name)
        XCTAssertTrue(userQueue === fixture.script.callbackQueue)
        XCTAssertNil(fixture.script.recipeCallbackQueue(recipe.name))
        XCTAssertEqual(fixture.controller.enqueueConfigFunction(recipeFunction), .notFound)
        XCTAssertTrue(fixture.store.enabled.isEmpty)
        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), [user])
    }

    func testASettingsClashRefusesPreparationAndALaterClashStopsTheRecipeButKeepsItOn() async throws {
        let fixture = Fixture(test: self)
        let chord = "Control+Option+J"
        let binding = HotkeyBinding(
            id: "focus.right", command: .focus(.right),
            binding: try XCTUnwrap(KeySymbolMapper.fromHumanReadable(chord))
        )
        let recipe = try fixture.install([
            FlexRecipeStore.entryName: "omniwm.keymap.set('\(chord)', omniwm.cmd.focus('left'))"
        ])
        fixture.settings.hotkeyBindings = [binding]
        do {
            _ = try await fixture.script.prepareRecipe(recipe)
            XCTFail("The recipe should be blocked by the saved shortcut.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(recipe.name))
        }
        fixture.settings.hotkeyBindings = []
        let prepared = try await fixture.script.prepareRecipe(recipe)
        try fixture.script.turnOnRecipe(prepared)
        fixture.settings.hotkeyBindings = [binding]
        let resolution = fixture.script.resolveBindings(for: [binding])
        XCTAssertEqual(resolution.bindings, [binding])
        XCTAssertTrue(fixture.script.recipeDiagnostics[recipe.name]?.contains("stopped on this Mac") == true)
        XCTAssertFalse(fixture.script.recipeState(recipe.name).running)
        let reopened = FlexRecipeStore(
            configDirectory: fixture.store.configDirectory, stateDirectory: fixture.store.stateDirectory
        )
        try reopened.load()
        XCTAssertEqual(reopened.enabled.map(\.name), [recipe.name])
    }

    func testAnEnabledUpdateChangesTheRegistryAndRoutesTogether() async throws {
        let fixture = Fixture(test: self)
        let first = "First command"
        let second = "Second command"
        let firstVersion = "1.0.0"
        let nextVersion = "1.1.0"
        let installed = try fixture.install([
            FlexRecipeStore.entryName: "omniwm.command('\(first)', function() end)"
        ], version: firstVersion)
        try fixture.script.turnOnRecipe(await fixture.script.prepareRecipe(installed))
        let oldFunction = try XCTUnwrap(fixture.script.acceptedCommands.first).function
        let next = try fixture.stage([
            FlexRecipeStore.entryName: "omniwm.command('\(second)', function() end)"
        ], version: nextVersion)
        let prepared = try await fixture.script.prepareRecipe(next)
        XCTAssertEqual(fixture.store.enabled.map(\.version), [firstVersion])
        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), [first])

        var seenVersions: [String]?
        var seenCommands: [String]?
        fixture.store.onChange = { [weak store = fixture.store, weak script = fixture.script] in
            seenVersions = store?.enabled.map(\.version)
            seenCommands = script?.acceptedCommands.map(\.name)
        }
        XCTAssertEqual(try fixture.script.switchRecipe(prepared), installed.folder)
        XCTAssertEqual(seenVersions, [nextVersion])
        XCTAssertEqual(seenCommands, [second])
        XCTAssertEqual(fixture.controller.enqueueConfigFunction(oldFunction), .notFound)
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.folder.path))
    }

    func testRecipeImportsCannotLeaveTheInstalledFolder() async throws {
        let fixture = Fixture(test: self)
        let module = "outside.luau"
        let recipe = try fixture.install([
            FlexRecipeStore.entryName: "require('../\(module)')"
        ])
        try Data("return true".utf8).write(to: recipe.folder.deletingLastPathComponent().appending(path: module))
        do {
            _ = try await fixture.script.prepareRecipe(recipe)
            XCTFail("The recipe should be blocked from importing the sibling file.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("outside"))
        }
        XCTAssertTrue(fixture.store.enabled.isEmpty)
    }

    func testStartupReservesTheUserChordBeforeRestoringRecipes() async throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let chord = "Control+Option+J"
        let recipe = try fixture.install([
            FlexRecipeStore.entryName: "omniwm.keymap.set('\(chord)', omniwm.cmd.focus('left'))"
        ])
        try fixture.store.approve(recipe)
        try fixture.store.setEnabled(recipe.name, true)
        let file = fixture.settings.settingsFileURL.deletingLastPathComponent()
            .appending(path: ConfigScriptController.fileName)
        let user = "omniwm.keymap.set('\(chord)', omniwm.cmd.focus('right'))"
        try Data(user.utf8).write(to: file)
        let loaded = expectation(description: "The user root loads before recipes restore")
        fixture.script.onReloadProcessed = { loaded.fulfill() }
        defer { fixture.script.onReloadProcessed = nil }

        fixture.script.start()
        await fulfillment(of: [loaded], timeout: failureBound)
        await fixture.script.recipeRuntime.startup?.value

        XCTAssertEqual(fixture.store.enabled.map(\.name), [recipe.name])
        XCTAssertFalse(fixture.script.recipeState(recipe.name).running)
        XCTAssertEqual(fixture.script.effectiveBindings.map(\.command), [.focus(.right)])
        XCTAssertTrue(fixture.script.recipeDiagnostics[recipe.name]?.contains("is already in use") == true)
    }

    func testRegistrySaveFailureKeepsThePreviousVersionPublished() async throws {
        let fixture = Fixture(test: self)
        let first = "Original command"
        let next = "Updated command"
        let installed = try fixture.install([
            FlexRecipeStore.entryName: "omniwm.command('\(first)', function() end)"
        ])
        try fixture.script.turnOnRecipe(await fixture.script.prepareRecipe(installed))
        let queue = try XCTUnwrap(fixture.script.recipeCallbackQueue(installed.name))
        let staged = try fixture.stage([
            FlexRecipeStore.entryName: "omniwm.command('\(next)', function() end)"
        ], version: "1.1.0")
        let prepared = try await fixture.script.prepareRecipe(staged)
        let registry = fixture.store.registryURL
        let original = fixture.store.root.appending(path: "saved-registry.json")
        try FileManager.default.moveItem(at: registry, to: original)
        try FileManager.default.createDirectory(at: registry, withIntermediateDirectories: false)

        XCTAssertThrowsError(try fixture.script.switchRecipe(prepared))
        XCTAssertEqual(fixture.store.enabled.map(\.version), [installed.version])
        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), [first])
        XCTAssertTrue(fixture.script.recipeCallbackQueue(installed.name) === queue)
    }

    @MainActor
    func testUserModesSurviveTheLastRecipeTurningOff() async throws {
        let fixture = Fixture(test: self)
        let installed = try fixture.install([FlexRecipeStore.entryName: "omniwm.command('Recipe', function() end)"])
        try fixture.script.turnOnRecipe(await fixture.script.prepareRecipe(installed))
        let mode = "user-mode"
        try await fixture.applyUser("""
        local enter = omniwm.keymap.mode('\(mode)')
        omniwm.keymap.set('Control+Option+Shift+M', enter)
        omniwm.keymap.set('H', omniwm.cmd.focus('left'), { mode = '\(mode)' })
        """)
        try fixture.script.turnOffRecipe(installed.name)

        let shortcut = HotkeyBinding(
            id: "probe", command: .focus(.down),
            binding: KeyBinding(keyCode: UInt32(kVK_ANSI_D), modifiers: UInt32(controlKey | optionKey))
        )
        let resolution = fixture.script.resolveBindings(for: [shortcut])

        XCTAssertEqual(resolution.namedModes.modes.map(\.name), [mode])
        XCTAssertEqual(resolution.namedModes.modes.first?.entries.count, 1)
    }

    func testTurningARecipeOffBeforeItsStartupRestoreKeepsItOff() async throws {
        let fixture = Fixture(test: self)
        let installed = try fixture.install([FlexRecipeStore.entryName: "omniwm.command('Restored', function() end)"])
        try fixture.store.approve(installed)
        try fixture.store.setEnabled(installed.name, true)

        fixture.script.startRecipesAfterUserLoad()
        try fixture.script.turnOffRecipe(installed.name)
        let restore = try XCTUnwrap(fixture.script.recipeRuntime.startup)
        await restore.value

        XCTAssertTrue(fixture.store.enabled.isEmpty)
        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), [])
        XCTAssertNil(fixture.script.recipeRuntime.prepared)
    }

    @MainActor
    struct Fixture {
        let controller: WMController
        let script: ConfigScriptController
        let store: FlexRecipeStore

        var settings: SettingsStore {
            controller.settings
        }

        init(test: XCTestCase) {
            let controller = InputControllerTestSupport.controller(for: test)
            let settings = controller.settings
            settings.hotkeyBindings = []
            let directory = settings.settingsFileURL.deletingLastPathComponent()
            let store = controller.flexRecipeStore
            let script = ConfigScriptController(
                fileURL: directory.appending(path: ConfigScriptController.fileName), settings: settings,
                loader: ConfigScriptLoader(store: ConfigScriptStore(
                    fileURL: directory
                        .appending(path: "user-store.json")
                )),
                wmController: controller, recipeStore: store
            ) { [weak controller] resolution in
                controller?.updateHotkeyBindings(settings.hotkeyBindings, scriptResolution: resolution)
            }
            controller.configScript = script
            self.controller = controller
            self.script = script
            self.store = store
        }

        func applyUser(_ source: String) async throws {
            let mask = settings.hyperKeyModifiers.carbonMask
            let evaluation = try await script.loader.evaluate(Data(source.utf8), hyperMask: mask)
            XCTAssertTrue(script.apply(.init(versions: [:], result: .success(evaluation)), hyperMask: mask))
        }

        func install(
            _ sources: [String: String], version: String = "1.0.0", name: String = "probe"
        ) throws -> FlexRecipe {
            let recipe = try stage(sources, version: version, name: name)
            try store.add(recipe)
            return recipe
        }

        func stage(_ sources: [String: String], version: String, name: String = "probe") throws -> FlexRecipe {
            let folder = store.folder(for: name, version: version)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let canonical = folder.resolvingSymlinksInPath().standardizedFileURL
            let files = try sources.map { path, source in
                let data = Data(source.utf8)
                try data.write(to: canonical.appending(path: path))
                return ShellStyleFile(path: path, data: data, executable: false)
            }
            let hashes = Dictionary(uniqueKeysWithValues: files.map { ($0.path, ShellStyleInstaller.digest($0.data)) })
            try ShellStyleInstaller.writeReceipt(
                for: ShellStylePayload(name: name, source: "catalog:omniwm-tests/\(name)", files: files),
                version: version, catalog: nil, hashes: hashes,
                to: canonical.appending(path: ShellStyleInstaller.receiptName)
            )
            let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: canonical))
            return FlexRecipe(name: name, version: version, folder: canonical, receipt: receipt, enabled: false)
        }
    }
}

extension ConfigScriptRecipeTests {
    func testTurningOffAfterAReloadRestoresDirectDeliveryAndPreservesIntake() async throws {
        let fixture = Fixture(test: self)
        let controller = fixture.controller
        let intake = controller.eventIntake
        intake.open(sink: controller.eventInterpreter)
        defer {
            intake.close()
            fixture.script.stop()
        }
        let kinds: [ConfigScriptEventKind] = [.keybindsSubmap, .appActivated, .windowMoved]
        let source = kinds.map { "omniwm.on('\($0.rawValue)', function() end)" }.joined(separator: "\n")
        try await fixture.applyUser(source)
        let carrier = try XCTUnwrap(controller.scriptModeObserver)
        let geometryGeneration = carrier.geometryGeneration
        let recipe = try fixture.install([FlexRecipeStore.entryName: source])
        try fixture.script.turnOnRecipe(await fixture.script.prepareRecipe(recipe))

        let application = ApplicationIntakeEvent.activated(pid: pid_t.max)
        let oldApplication = EventIntake.observeApplication(application, bundleId: nil, name: nil)
        try await fixture.applyUser(source)
        let reloaded = try XCTUnwrap(fixture.script.eventObservers)
        XCTAssertFalse(carrier === reloaded)
        let queryFloor = reloaded.geometryQueryFloor
        let pressFloor = reloaded.geometryPressFloor
        let applicationFloor = reloaded.applicationRegistrationFloor
        let pendingApplication = EventIntake.observeApplication(application, bundleId: nil, name: nil)

        try fixture.script.turnOffRecipe(recipe.name)
        let active = try XCTUnwrap(fixture.script.eventObservers)
        XCTAssertTrue(active === carrier)
        XCTAssertTrue(controller.scriptModeObserver === active)
        XCTAssertTrue(controller.scriptGeometryObserver === active)
        XCTAssertTrue(controller.scriptLifecycleObservers.application === active)
        XCTAssertEqual(active.geometryGeneration, geometryGeneration)
        XCTAssertEqual(active.geometryQueryFloor, queryFloor)
        XCTAssertEqual(active.geometryPressFloor, pressFloor)
        XCTAssertEqual(active.applicationRegistrationFloor, applicationFloor)

        let queue = try XCTUnwrap(fixture.script.callbackQueue)
        XCTAssertTrue(EventIntake.post(oldApplication))
        intake.drainNow()
        XCTAssertFalse(queue.hasPendingWork)

        let entries = omni_config_vm_entry_count()
        XCTAssertTrue(EventIntake.post(pendingApplication))
        intake.drainNow()
        ConfigScriptEventObservers.modeChanged(.normal, controller: controller)
        await queue.waitUntilParked()
        assertConfigVMEntries(UInt64(kinds.filter { $0 != .windowMoved }.count), since: entries)
        XCTAssertNil(fixture.script.diagnostic)
    }

    func testRecipeCannotReplaceAnAcceptedShortcutModeRuleOrCommand() async throws {
        let fixture = Fixture(test: self)
        let chord = "Control+Option+J"
        let chordText = try XCTUnwrap(KeySymbolMapper.fromHumanReadable(chord)).humanReadableString
        let mode = "arrange"
        let ruleID = UUID().uuidString
        let command = "Refresh arrangement"
        let modeDeclaration = """
        omniwm.keymap.mode('\(mode)')
        omniwm.keymap.set('H', omniwm.cmd.focus('left'), { mode = '\(mode)' })
        """
        let declarations = [
            ("shortcut", chordText, "omniwm.keymap.set('\(chord)', omniwm.cmd.focus('left'))"),
            ("mode", mode, modeDeclaration),
            ("rule", ruleID, "omniwm.rule { id = '\(ruleID)', bundleId = 'org.example.editor', layout = 'tile' }"),
            ("command", command, "omniwm.command('\(command)', function() end)")
        ]
        let accepted = try fixture.install([
            FlexRecipeStore.entryName: declarations.map { $0.2 }.joined(separator: "\n")
        ], name: "accepted")
        try fixture.script.turnOnRecipe(await fixture.script.prepareRecipe(accepted))
        let queue = try XCTUnwrap(fixture.script.recipeCallbackQueue(accepted.name))

        for (name, claim, declaration) in declarations {
            let conflicting = try fixture.install([FlexRecipeStore.entryName: declaration], name: name)
            do {
                _ = try await fixture.script.prepareRecipe(conflicting)
                XCTFail("The recipe should be blocked by the existing \(name).")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(conflicting.name + ":"))
                XCTAssertTrue(error.localizedDescription.contains("\(FlexRecipeStore.entryName):1:"))
                XCTAssertTrue(error.localizedDescription.contains(claim))
            }
        }

        XCTAssertTrue(fixture.script.recipeCallbackQueue(accepted.name) === queue)
        XCTAssertEqual(fixture.store.enabled.map(\.name), [accepted.name])
    }

    func testGeneratedRulesAreDistinctAndFollowRegistryOrder() async throws {
        let fixture = Fixture(test: self)
        let names = ["user", "first", "second"]
        let bundles = names.map { "org.example." + $0 }
        func rule(_ bundle: String) -> String {
            "omniwm.rule { bundleId = '\(bundle)', layout = 'tile' }"
        }
        try await fixture.applyUser(rule(bundles[0]))
        let first = try fixture.install([FlexRecipeStore.entryName: rule(bundles[1])], name: names[1])
        let second = try fixture.install([FlexRecipeStore.entryName: rule(bundles[2])], name: names[2])
        try fixture.script.turnOnRecipe(await fixture.script.prepareRecipe(second))
        try fixture.script.turnOnRecipe(await fixture.script.prepareRecipe(first))

        let rules = fixture.script.acceptedRules.map(\.rule)
        XCTAssertEqual(rules.map(\.bundleId), bundles)
        XCTAssertEqual(Set(rules.map(\.id)).count, bundles.count)
        try fixture.script.turnOffRecipe(first.name)
        XCTAssertEqual(
            fixture.script.acceptedRules.map(\.rule.id),
            rules.filter { $0.bundleId != bundles[1] }.map(\.id)
        )
    }

    func testFailedUserStartupStillRestoresRecipeAndABrokenRecipeStaysOnWithItsProblem() async throws {
        let fixture = Fixture(test: self)
        defer { fixture.script.stop() }
        let command = "Restore arrangement"
        let good = try fixture.install([
            FlexRecipeStore.entryName: "omniwm.command('\(command)', function() end)"
        ], name: "working")
        let bad = try fixture.install([FlexRecipeStore.entryName: "error('Broken recipe')"], name: "broken")
        for recipe in [good, bad] {
            try fixture.store.approve(recipe)
            try fixture.store.setEnabled(recipe.name, true)
        }
        let file = fixture.settings.settingsFileURL.deletingLastPathComponent()
            .appending(path: ConfigScriptController.fileName)
        try Data("error('Broken user config')".utf8).write(to: file)
        let loaded = expectation(description: "The user root's first attempt finishes")
        fixture.script.onReloadProcessed = { loaded.fulfill() }
        defer { fixture.script.onReloadProcessed = nil }

        fixture.script.start()
        await fulfillment(of: [loaded], timeout: failureBound)
        await fixture.script.recipeRuntime.startup?.value

        XCTAssertEqual(fixture.script.acceptedCommands.map(\.name), [command])
        XCTAssertEqual(fixture.store.enabled.map(\.name), [good.name, bad.name])
        XCTAssertTrue(fixture.script.recipeState(good.name).running)
        XCTAssertFalse(fixture.script.recipeState(bad.name).running)
        XCTAssertTrue(fixture.script.diagnostic?.contains("Broken user config") == true)
        XCTAssertTrue(fixture.script.recipeDiagnostics[bad.name]?.contains("Broken recipe") == true)
        XCTAssertNil(fixture.script.recipeDiagnostics[good.name])
    }
}
