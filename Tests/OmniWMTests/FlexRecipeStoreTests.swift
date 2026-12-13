// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class FlexRecipeStoreTests: XCTestCase {
    func testTheRegistryLivesInConfigAndRoundTripsWhileValuesStayInState() throws {
        let (store, _) = try makeStore()
        try store.load()
        XCTAssertEqual(store.recipes, [])
        let recipes = try ["first", "second"].map { try installedRecipe($0, in: store) }
        for recipe in recipes { try store.add(recipe) }

        let reopened = reopen(store)
        try reopened.load()
        XCTAssertEqual(reopened.recipes, recipes)
        XCTAssertEqual(
            reopened.registryURL.deletingLastPathComponent(),
            store.configDirectory
                .appendingPathComponent(FlexRecipeStore.folderName, isDirectory: true)
        )
        XCTAssertEqual(
            reopened.storeURL(for: "first").deletingLastPathComponent(),
            store.stateDirectory.appendingPathComponent(FlexRecipeStore.storesFolderName, isDirectory: true)
        )
    }

    func testTurningOnIsSavedAndCappedAtTheEnabledLimit() throws {
        let (store, _) = try makeStore()
        let recipes = try (0 ... FlexRecipeStore.maximumEnabled).map { try installedRecipe("recipe-\($0)", in: store) }
        for recipe in recipes { try store.add(recipe) }
        for recipe in recipes.dropLast() {
            try store.setEnabled(recipe.name, true)
        }
        XCTAssertThrowsError(try store.setEnabled(try XCTUnwrap(recipes.last).name, true))

        let reopened = reopen(store)
        try reopened.load()
        XCTAssertEqual(reopened.enabled.map(\.name), recipes.dropLast().map(\.name))
    }

    func testARowWithoutItsVersionFolderIsItsOwnProblemAndResolvesWhenTheFolderArrives() throws {
        let (store, root) = try makeStore()
        let kept = try installedRecipe("kept", in: store)
        let missing = try installedRecipe("missing", in: store)
        try store.add(kept)
        try store.add(missing)
        try store.setEnabled(missing.name, true)
        let parked = root.appendingPathComponent("parked", isDirectory: true)
        try FileManager.default.moveItem(at: missing.folder, to: parked)

        let reopened = reopen(store)
        try reopened.load()
        XCTAssertEqual(reopened.recipes, [kept])
        XCTAssertEqual(reopened.rows.map(\.name), [kept.name, missing.name])
        XCTAssertNotNil(reopened.problems[missing.name])
        XCTAssertEqual(reopened.unresolvedReceiptURLs, [
            reopened.folder(for: missing.name, version: missing.version)
                .appendingPathComponent(ShellStyleInstaller.receiptName)
        ])

        try reopened.setEnabled(kept.name, true)
        XCTAssertEqual(reopened.rows.map(\.enabled), [true, true])

        try FileManager.default.moveItem(at: parked, to: missing.folder)
        XCTAssertTrue(try reopened.reload())
        XCTAssertEqual(reopened.enabled.map(\.name), [kept.name, missing.name])
        XCTAssertTrue(reopened.problems.isEmpty)
        XCTAssertFalse(try reopened.reload())
    }

    func testASymlinkedRegistryStaysALinkAndItsTargetIsWritten() throws {
        let (store, root) = try makeStore()
        let dotfiles = root.appendingPathComponent("dotfiles", isDirectory: true)
        try FileManager.default.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        let target = dotfiles.appendingPathComponent(FlexRecipeStore.registryName)
        let first = try installedRecipe("first", in: store)
        try store.add(first)
        try FileManager.default.moveItem(at: store.registryURL, to: target)
        try FileManager.default.createSymbolicLink(at: store.registryURL, withDestinationURL: target)

        let linked = reopen(store)
        try linked.load()
        let second = try installedRecipe("second", in: linked)
        try linked.add(second)

        let attributes = try FileManager.default.attributesOfItem(atPath: store.registryURL.path)
        XCTAssertEqual(attributes[.type] as? FileAttributeType, .typeSymbolicLink)
        let fromTarget = reopen(store)
        try fromTarget.load()
        XCTAssertEqual(fromTarget.recipes.map(\.name), [first.name, second.name])
    }

    func testADanglingRegistryLinkIsAnErrorNotAnEmptyList() throws {
        let (store, root) = try makeStore()
        let recipe = try installedRecipe("linked", in: store)
        try store.add(recipe)
        try FileManager.default.removeItem(at: store.registryURL)
        try FileManager.default.createSymbolicLink(
            at: store.registryURL, withDestinationURL: root.appendingPathComponent("gone.json")
        )
        XCTAssertThrowsError(try store.reload())
        XCTAssertEqual(store.rows.map(\.name), [recipe.name])
        XCTAssertThrowsError(try store.setEnabled(recipe.name, true))
        XCTAssertThrowsError(try reopen(store).load())
    }

    func testAVersionFolderThatPointsAtAnotherRecipeIsNotThatRecipe() throws {
        let (store, _) = try makeStore()
        let real = try installedRecipe("real", in: store)
        try store.add(real)
        let files = FileManager.default
        try files.createSymbolicLink(
            at: store.root.appendingPathComponent("alias"),
            withDestinationURL: store.root.appendingPathComponent("real")
        )
        try files.createDirectory(at: store.root.appendingPathComponent("linked"), withIntermediateDirectories: true)
        try files.createSymbolicLink(
            at: store.folder(for: "linked", version: real.version),
            withDestinationURL: real.folder
        )
        let rows = [
            FlexRecipeStore.Row(name: real.name, version: real.version, enabled: false),
            FlexRecipeStore.Row(name: "alias", version: real.version, enabled: false),
            FlexRecipeStore.Row(name: "linked", version: real.version, enabled: false),
            FlexRecipeStore.Row(name: "../outside", version: real.version, enabled: false)
        ]
        try JSONEncoder().encode(["format": AnyEncodable(1), "recipes": AnyEncodable(rows)])
            .write(to: store.registryURL, options: .atomic)

        XCTAssertTrue(try store.reload())
        XCTAssertEqual(store.recipes, [real])
        XCTAssertEqual(Set(store.problems.keys), ["alias", "linked", "../outside"])
        XCTAssertEqual(
            store.unresolvedReceiptURLs
                .map { $0.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent }.sorted(),
            ["alias", "linked"]
        )
    }

    func testRetargetingTheRegistryLinkToTheSameFileKeepsSavesWorking() throws {
        let (store, root) = try makeStore()
        let recipe = try installedRecipe("retarget", in: store)
        try store.add(recipe)
        let files = FileManager.default
        let first = root.appendingPathComponent("dotfiles-a/\(FlexRecipeStore.registryName)")
        let second = root.appendingPathComponent("dotfiles-b/\(FlexRecipeStore.registryName)")
        for url in [first, second] {
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try files.moveItem(at: store.registryURL, to: first)
        try files.linkItem(at: first, to: second)
        try files.createSymbolicLink(at: store.registryURL, withDestinationURL: first)
        let linked = reopen(store)
        try linked.load()

        try files.removeItem(at: store.registryURL)
        try files.createSymbolicLink(at: store.registryURL, withDestinationURL: second)
        XCTAssertFalse(try linked.reload())
        try linked.setEnabled(recipe.name, true)
        let reread = reopen(store)
        try reread.load()
        XCTAssertEqual(reread.enabled.map(\.name), [recipe.name])
    }

    func testAnOutsideEditRefusesAWriteUntilItIsReloaded() throws {
        let (store, _) = try makeStore()
        let recipe = try installedRecipe("edited", in: store)
        try store.add(recipe)
        let other = reopen(store)
        try other.load()
        try other.setEnabled(recipe.name, true)

        XCTAssertThrowsError(try store.setEnabled(recipe.name, true))
        XCTAssertTrue(try store.reload())
        XCTAssertEqual(store.enabled.map(\.name), [recipe.name])
        try store.setEnabled(recipe.name, false)
        XCTAssertEqual(store.enabled, [])
    }

    func testANameAlreadyInTheFlexFolderIsRefused() async throws {
        let (store, root) = try makeStore()
        let files = FileManager.default
        try files.createDirectory(
            at: store.root.appendingPathComponent("Folder-Keys"),
            withIntermediateDirectories: true
        )
        try Data().write(to: store.root.appendingPathComponent("plain-file"))
        try files.createSymbolicLink(
            at: store.root.appendingPathComponent("linked"),
            withDestinationURL: root.appendingPathComponent("elsewhere")
        )
        for name in ["folder-keys", "plain-file", "linked"] {
            await XCTAssertThrowsErrorAsync(try await store.install(payload(name), version: "1.0.0", catalog: nil))
        }
        XCTAssertEqual(store.rows, [])
        XCTAssertFalse(files.fileExists(atPath: store.registryURL.path))
    }

    func testApprovalsBindTheReceiptAndStayOnThisMac() throws {
        let (store, root) = try makeStore()
        let recipe = try installedRecipe("approved", in: store)
        try store.add(recipe)
        XCTAssertFalse(store.isApproved(recipe))
        try store.approve(recipe)
        XCTAssertTrue(store.isApproved(recipe))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: store.stateDirectory.appendingPathComponent(FlexRecipeStore.approvalsName).path
        ))

        let sameMac = reopen(store)
        try sameMac.load()
        XCTAssertTrue(sameMac.isApproved(try XCTUnwrap(sameMac.recipes.first)))

        let otherMac = FlexRecipeStore(
            configDirectory: store.configDirectory,
            stateDirectory: root.appendingPathComponent("other-state", isDirectory: true)
        )
        try otherMac.load()
        XCTAssertFalse(otherMac.isApproved(try XCTUnwrap(otherMac.recipes.first)))

        let receipt = recipe.folder.appendingPathComponent(ShellStyleInstaller.receiptName)
        try FileManager.default.removeItem(at: receipt)
        try ShellStyleInstaller.writeReceipt(
            for: ShellStylePayload(name: recipe.name, source: "catalog:omniwm-tests/changed", files: []),
            version: recipe.version, catalog: nil, hashes: [:], to: receipt
        )
        let changed = reopen(store)
        try changed.load()
        XCTAssertFalse(changed.isApproved(try XCTUnwrap(changed.recipes.first)))
    }

    func testInstallUpdateAndRemoveKeepOneVersionFolderAndRefuseAnEnabledRecipe() async throws {
        let (store, _) = try makeStore()
        let name = "focus-keys", first = "1.0.0", second = "1.1.0"
        let installed = try await store.install(payload(name), version: first, catalog: nil)
        XCTAssertFalse(installed.enabled)
        XCTAssertEqual(
            installed.folder,
            store.folder(for: name, version: first).resolvingSymlinksInPath().standardizedFileURL
        )
        await XCTAssertThrowsErrorAsync(try await store.install(payload(name), version: first, catalog: nil))

        try store.setEnabled(name, true)
        await XCTAssertThrowsErrorAsync(
            try await store.update(payload(name), version: second, catalog: nil, expected: installed.receipt)
        )
        XCTAssertThrowsError(try store.remove(name, expected: installed.receipt))
        try store.setEnabled(name, false)

        let backup = try await store.update(payload(name), version: second, catalog: nil, expected: installed.receipt)
        let updated = try XCTUnwrap(store.recipes.first)
        XCTAssertEqual(updated.version, second)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.folder.path))
        XCTAssertTrue(
            FileManager.default
                .fileExists(atPath: backup.appendingPathComponent(FlexRecipeStore.entryName).path)
        )

        try store.approve(updated)
        let removed = try store.remove(name, expected: updated.receipt)
        XCTAssertEqual(store.recipes, [])
        XCTAssertEqual(store.approvals, [])
        XCTAssertTrue(
            FileManager.default
                .fileExists(atPath: removed.appendingPathComponent(FlexRecipeStore.entryName).path)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.root.appendingPathComponent(name).path))
    }

    func testInstallingOverARowWhoseFilesAreMissingKeepsItsOnChoice() async throws {
        let (store, root) = try makeStore()
        let name = "restored"
        let installed = try await store.install(payload(name), version: "1.0.0", catalog: nil)
        try store.setEnabled(name, true)
        try FileManager.default.moveItem(
            at: installed.folder.deletingLastPathComponent(), to: root.appendingPathComponent("parked")
        )
        let copied = reopen(store)
        try copied.load()
        XCTAssertNotNil(copied.problems[name])

        let reinstalled = try await copied.install(payload(name), version: "1.1.0", catalog: nil)
        XCTAssertEqual(copied.rows, [FlexRecipeStore.Row(name: name, version: reinstalled.version, enabled: true)])
        XCTAssertEqual(copied.enabled.map(\.version), [reinstalled.version])
        XCTAssertTrue(copied.problems.isEmpty)
    }

    func testARecipeWithoutItsEntryOrWithAProgramIsRefusedBeforeAnythingIsWritten() async throws {
        let (store, _) = try makeStore()
        let missing = ShellStylePayload(name: "missing", source: "catalog:missing", files: [
            ShellStyleFile(path: FlexRecipeStore.manifestName, data: Data("return {}".utf8), executable: false)
        ])
        await XCTAssertThrowsErrorAsync(try await store.install(missing, version: "1.0.0", catalog: nil))
        var program = payload("program")
        program = ShellStylePayload(name: program.name, source: program.source, files: program.files + [
            ShellStyleFile(path: "tool", data: Data("tool".utf8), executable: true)
        ])
        await XCTAssertThrowsErrorAsync(try await store.install(program, version: "1.0.0", catalog: nil))
        XCTAssertEqual(store.recipes, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.root.path))
    }

    func testOverlappingInstallsOfOneNameLeaveOneRecipe() async throws {
        let (store, _) = try makeStore()
        let name = "focus-keys"
        let lower = payload(name), upper = payload(name.uppercased())
        async let first = try? store.install(lower, version: "1.0.0", catalog: nil)
        async let second = try? store.install(upper, version: "1.1.0", catalog: nil)
        let installed = await [first, second].compactMap(\.self)
        XCTAssertEqual(installed.count, 1)
        XCTAssertEqual(store.recipes, installed)
        let winner = try XCTUnwrap(installed.first)
        let files = FileManager.default
        let folders = try files.contentsOfDirectory(at: store.root, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
        let versions = try folders.flatMap { try files.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }
            .map { $0.resolvingSymlinksInPath().path }
        XCTAssertEqual(versions, [winner.folder.path])
    }

    func testAnUnsafeVersionOrAFileThatIsNotPartOfARecipeIsRefused() async throws {
        let (store, _) = try makeStore()
        await XCTAssertThrowsErrorAsync(try await store.install(payload("escape"), version: "../1.0.0", catalog: nil))
        let extra = payload("extra")
        let withExtraFile = ShellStylePayload(name: extra.name, source: extra.source, files: extra.files + [
            ShellStyleFile(path: "docs/COPYING", data: Data("licence notice".utf8), executable: false)
        ])
        await XCTAssertThrowsErrorAsync(try await store.install(withExtraFile, version: "1.0.0", catalog: nil))
        XCTAssertEqual(store.recipes, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.root.path))
    }

    func testInstallsATopLevelRecipeLicenceFile() async throws {
        let (store, _) = try makeStore()
        let recipePayload = payload("licensed")
        let licence = ShellStyleFile(path: "COPYING", data: Data("licence notice".utf8), executable: false)
        let licensed = ShellStylePayload(
            name: recipePayload.name, source: recipePayload.source, files: recipePayload.files + [licence]
        )
        let recipe = try await store.install(licensed, version: "1.0.0", catalog: nil)
        XCTAssertEqual(try Data(contentsOf: recipe.folder.appending(path: licence.path)), licence.data)
    }

    private func payload(_ name: String) -> ShellStylePayload {
        ShellStylePayload(name: name, source: "catalog:omniwm-tests/\(name)", files: [
            ShellStyleFile(path: FlexRecipeStore.manifestName, data: Data("return {}".utf8), executable: false),
            ShellStyleFile(path: FlexRecipeStore.entryName, data: Data("return {}".utf8), executable: false)
        ])
    }

    private func XCTAssertThrowsErrorAsync(
        _ expression: @autoclosure () async throws -> some Any, file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await expression()
            XCTFail("Expected an error", file: file, line: line)
        } catch {}
    }

    private func makeStore() throws -> (FlexRecipeStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = FlexRecipeStore(
            configDirectory: root.appendingPathComponent("config", isDirectory: true),
            stateDirectory: root.appendingPathComponent("state", isDirectory: true)
        )
        return (store, root)
    }

    private func reopen(_ store: FlexRecipeStore) -> FlexRecipeStore {
        FlexRecipeStore(configDirectory: store.configDirectory, stateDirectory: store.stateDirectory)
    }

    private func installedRecipe(_ name: String, in store: FlexRecipeStore) throws -> FlexRecipe {
        let version = "1.0.0"
        let folder = store.folder(for: name, version: version)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try ShellStyleInstaller.writeReceipt(
            for: ShellStylePayload(name: name, source: "catalog:omniwm-tests/\(name)", files: []),
            version: version, catalog: nil, hashes: [:],
            to: folder.appendingPathComponent(ShellStyleInstaller.receiptName)
        )
        let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: folder))
        return FlexRecipe(
            name: name, version: version, folder: folder.resolvingSymlinksInPath().standardizedFileURL,
            receipt: receipt, enabled: false
        )
    }
}

private struct AnyEncodable: Encodable {
    let value: any Encodable

    init(_ value: any Encodable) {
        self.value = value
    }

    func encode(to encoder: any Encoder) throws {
        try value.encode(to: encoder)
    }
}
