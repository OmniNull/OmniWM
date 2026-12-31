// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import XCTest

extension CommunityCatalogTests {
    private func answered(_ store: CommunityStore) async throws {
        let question = try XCTUnwrap(store.question)
        await store.finish(question, approved: Set(question.items.map(\.id)))
    }

    private func document(_ context: Context) throws -> String {
        try String(contentsOf: context.shell.appending(path: "shell.luau"), encoding: .utf8)
    }

    private func folder(of listing: CommunityListing, in store: CommunityStore) -> String {
        store.catalog.location(of: listing).path
    }

    func testRemoveTakesAWidgetOffTheBarAndItsDrawerAndUndoBringsBothBack() async throws {
        let context = try await context()
        let store = try await store([clock("clock-one", in: context), clock("clock-two", in: context)], in: context)
        let one = try XCTUnwrap(store.catalog.sorted.first { $0.name == "clock-one" })
        let two = try XCTUnwrap(store.catalog.sorted.first { $0.name == "clock-two" })
        store.toggle(one)
        store.toggle(two)
        await store.use()
        try await answered(store)
        let profile = context.configuration.config.profile
        try await context.configuration.addDrawer("alone", edge: .left, widget: one.name, profile: profile)
        try await context.configuration.addDrawer("shared", edge: .right, widget: two.name, profile: profile)
        try await context.configuration.editDrawerWidgets("shared", profile: profile) { $0.append(one.name) }
        XCTAssertTrue(store.catalog.isPlaced(one))
        let before = try document(context)

        await store.remove(one)

        let config = context.configuration.config
        XCTAssertFalse(config.widgetReferences.contains(one.name))
        XCTAssertEqual(config.drawers.map(\.id), ["shared"])
        XCTAssertEqual(config.drawers.first?.widgets, [two.name])
        XCTAssertTrue(store.catalog.isOnBar(two))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder(of: one, in: store)))
        XCTAssertEqual(store.done?.text, "\(one.title) was removed, from your bar too.")
        XCTAssertEqual(store.editor.undo.name, "Remove \(one.title)")

        await store.undo()

        XCTAssertEqual(try document(context), before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder(of: one, in: store)))
        XCTAssertTrue(store.catalog.isOnBar(one))
        XCTAssertNil(store.catalog.notice)
    }

    func testAnUndoThatCannotFinishChangesNothingAndCanBeTriedAgain() async throws {
        let context = try await context()
        let store = try await store([clock("clock-one", in: context), clock("clock-two", in: context)], in: context)
        let one = try XCTUnwrap(store.catalog.sorted.first { $0.name == "clock-one" })
        let two = try XCTUnwrap(store.catalog.sorted.first { $0.name == "clock-two" })
        store.toggle(one)
        store.toggle(two)
        await store.use()
        try await answered(store)
        let configuration = context.configuration, profile = configuration.config.profile
        try await configuration.addDrawer("alone", edge: .left, widget: one.name, profile: profile)
        let before = try document(context)
        await store.remove(one)
        try await configuration.addDrawer("alone", edge: .right, widget: two.name, profile: profile)
        let taken = try document(context)

        await store.undo()

        XCTAssertEqual(try document(context), taken)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder(of: one, in: store)))
        XCTAssertNotNil(store.catalog.notice)
        XCTAssertEqual(store.done?.isUndo, false)
        XCTAssertEqual(store.editor.undo.name, "Remove \(one.title)")

        try await configuration.deleteDrawer("alone", profile: profile)
        await store.undo()
        XCTAssertEqual(store.catalog.isPlaced(one), true)
        XCTAssertTrue(configuration.config.drawers.contains { $0.widgets == [one.name] })
        XCTAssertFalse(before.isEmpty)
    }

    func testAnotherMakersThingWithTheSameNameIsLeftAlone() async throws {
        let context = try await context()
        let theirs = CatalogRepository(id: 42, fullName: "someone/widgets")
        let store = try await store([clock("clock-one", in: context), publish(
            id: "someone/widgets/widgets/clock-one", kind: .widget, name: "clock-one", version: firstVersion,
            files: widgetFiles(version: firstVersion), in: context, repository: theirs
        )], in: context)
        let mine = try XCTUnwrap(store.catalog.sorted.first { $0.repositoryName == maker.fullName })
        let other = try XCTUnwrap(store.catalog.sorted.first { $0.repositoryName == theirs.fullName })
        store.toggle(mine)
        await store.use()
        try await answered(store)
        let before = try document(context)
        XCTAssertFalse(store.catalog.isPlaced(other))
        XCTAssertFalse(store.catalog.canRemove(other))

        await store.remove(other)
        await store.takeOff(other)

        XCTAssertEqual(try document(context), before)
        XCTAssertTrue(store.catalog.isOnBar(mine))
    }

    func testSomethingTakenOutOfTheCatalogLeavesTheBarToo() async throws {
        let context = try await context()
        let package = try clock("clock-one", in: context)
        let store = try await store([package], in: context)
        let one = try XCTUnwrap(store.catalog.sorted.first)
        store.toggle(one)
        await store.use()
        try await answered(store)
        try CatalogCodec.encode(CatalogIndex(
            generatedAt: Date(timeIntervalSinceReferenceDate: 0), packages: [],
            removed: [CatalogRemoval(id: package.id, reason: "Broken", critical: false)]
        )).write(to: context.index)
        await store.catalog.reload()

        await store.remove(try XCTUnwrap(store.catalog.removedInstalled.first))

        XCTAssertFalse(context.configuration.config.widgetReferences.contains(one.name))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder(of: one, in: store)))
        XCTAssertEqual(store.catalog.removedInstalled, [])
    }

    func testAWidgetNobodyUsesComesBackToo() async throws {
        let context = try await context()
        let store = try await store([clock("clock-one", in: context)], in: context)
        let one = try XCTUnwrap(store.catalog.sorted.first)
        await store.add(one)
        try await answered(store)
        XCTAssertFalse(store.catalog.isInUse(one))

        await store.remove(one)
        XCTAssertEqual(store.done?.text, "\(one.title) was removed.")
        XCTAssertFalse(store.catalog.exists(one))

        await store.undo()
        XCTAssertTrue(store.catalog.hasCopy(of: one))
        XCTAssertFalse(store.catalog.isInUse(one))
    }

    func testTheOnlyWidgetInADrawerOfTheStyleStays() async throws {
        let context = try await context()
        let store = try await store([clock("clock-one", in: context)], in: context)
        let one = try XCTUnwrap(store.catalog.sorted.first), style = "drawn"
        await store.add(one)
        try await answered(store)
        let folder = context.shell.appending(path: style)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("""
        return {
            format = 1, name = "\(style)", version = "\(firstVersion)", api = 1, author = "Test", license = "MIT",
            title = "\(style)", summary = "A style with a drawer.",
        }
        """.utf8).write(to: folder.appending(path: ShellStyleManifest.fileName))
        try Data("""
        return { trailing = { "clock" }, drawer = { side = { edge = "left", widgets = { "\(one.name)" } } } }
        """.utf8).write(to: folder.appending(path: "shell.luau"))
        try await context.configuration.refresh()
        try await context.configuration.selectProfile(style)
        XCTAssertEqual(context.configuration.config.styleDrawers, ["side"])
        let before = try document(context)

        await store.remove(one)

        XCTAssertTrue(store.catalog.hasCopy(of: one))
        XCTAssertEqual(try document(context), before)
        XCTAssertEqual(store.catalog.notice?.contains("Put another one in that drawer first."), true)
        XCTAssertNil(store.done)
        XCTAssertNil(store.editor.undo.name)
    }

    func testWhenTheFilesCannotGoTheBarStaysAsItWas() async throws {
        let context = try await context()
        let store = try await store([clock("clock-one", in: context)], in: context)
        let one = try XCTUnwrap(store.catalog.sorted.first)
        store.toggle(one)
        await store.use()
        try await answered(store)
        let before = try document(context)
        let receipt = store.catalog.location(of: one).appending(path: ShellStyleInstaller.receiptName)
        try FileManager.default.removeItem(at: receipt)

        await store.remove(one)

        XCTAssertEqual(try document(context), before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder(of: one, in: store)))
        XCTAssertEqual(store.catalog.notice?.hasPrefix("\(one.title) wasn’t removed."), true)
        XCTAssertEqual(store.done?.text, "\(one.title) is on it.")
    }

    func testTheStyleInUseHandsOverToDefaultAndComesBackInUse() async throws {
        let context = try await context()
        let store = try await store(official: ourStyles, in: context)
        let lake = try official("lake", in: store)
        await store.use(lake)
        XCTAssertTrue(store.catalog.isActive(lake))
        let before = try document(context)

        await store.remove(lake)
        XCTAssertEqual(context.configuration.config.profile, ShellDefaults.profile)
        XCTAssertFalse(store.catalog.exists(lake))
        XCTAssertEqual(store.done?.text, "\(lake.title) was removed. Your bar uses Default now.")

        await store.undo()
        XCTAssertTrue(store.catalog.isActive(lake))
        XCTAssertEqual(try document(context), before)
    }

    func testARemovedWidgetNamesTheRecipeThatStays() async throws {
        let context = try await context(), flex = recipes(in: context)
        let store = try await store(
            [clock("pair", in: context), recipe("pair", in: context)], in: context, flexRecipes: flex
        )
        let widget = try XCTUnwrap(store.catalog.sorted.first { $0.kind == .widget })
        let recipe = try XCTUnwrap(store.catalog.sorted.first { $0.kind == .flex })
        store.toggle(widget)
        await store.use()
        try await answered(store)
        XCTAssertTrue(store.catalog.canRemove(recipe))

        await store.remove(widget)
        XCTAssertEqual(store.done?.leftover, recipe.id)

        await store.remove(recipe)
        XCTAssertNil(store.done?.leftover)
        XCTAssertEqual(flex.recipes, [])

        await store.undo()
        XCTAssertEqual(flex.recipes.map(\.name), [recipe.name])
        XCTAssertEqual(store.done?.text, "Remove \(recipe.title) was undone.")
        XCTAssertEqual(store.editor.undo.name, "Remove \(widget.title)")
        await store.undo()
        XCTAssertTrue(store.catalog.isOnBar(widget))
    }

    func testAClosedStoreLetsGoOfItsCatalogAfterRemoveAndUndo() async throws {
        let context = try await context()
        weak var catalog: CommunityCatalog?
        weak var editor: BarEditor?
        func removeAndUndo() async throws {
            let store = try await store([clock("clock-one", in: context)], in: context)
            let one = try XCTUnwrap(store.catalog.sorted.first)
            store.toggle(one)
            await store.use()
            try await answered(store)
            await store.remove(one)
            await store.undo()
            XCTAssertTrue(store.catalog.isOnBar(one))
            catalog = store.catalog
            editor = store.editor
            store.close()
            await store.desktop.saves.flush()
        }
        try await removeAndUndo()
        XCTAssertNil(catalog)
        XCTAssertNil(editor)
    }

    func testTakingAWidgetOffKeepsItInstalled() async throws {
        let context = try await context()
        let store = try await store([clock("clock-one", in: context)], in: context)
        let one = try XCTUnwrap(store.catalog.sorted.first)
        store.toggle(one)
        await store.use()
        try await answered(store)

        await store.takeOff(one)
        XCTAssertFalse(store.catalog.isPlaced(one))
        XCTAssertTrue(store.catalog.hasCopy(of: one))
        XCTAssertEqual(store.done?.text, "\(one.title) is off your bar.")

        await store.undo()
        XCTAssertTrue(store.catalog.isOnBar(one))
    }
}
