// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class FlexRecipeStoreTests: XCTestCase {
    func testAnEmptyStateHasNoRecipesAndTheRegistryRoundTrips() throws {
        let state = temporaryState()
        defer { try? FileManager.default.removeItem(at: state) }
        let store = FlexRecipeStore(stateDirectory: state)
        try store.load()
        XCTAssertEqual(store.recipes, [])
        let recipes = try ["first", "second"].map { try installedRecipe($0, in: store) }
        try store.replace(recipes)

        let reopened = FlexRecipeStore(stateDirectory: state)
        try reopened.load()
        XCTAssertEqual(reopened.recipes, recipes)
        XCTAssertEqual(
            reopened.storeURL(for: "first").deletingLastPathComponent().lastPathComponent,
            FlexRecipeStore.storesFolderName
        )
    }

    func testTurningOnIsSavedAndCappedAtTheEnabledLimit() throws {
        let state = temporaryState()
        defer { try? FileManager.default.removeItem(at: state) }
        let store = FlexRecipeStore(stateDirectory: state)
        let recipes = try (0 ... FlexRecipeStore.maximumEnabled).map { try installedRecipe("recipe-\($0)", in: store) }
        try store.replace(recipes)
        for recipe in recipes.dropLast() {
            try store.setEnabled(recipe.name, true)
        }
        XCTAssertThrowsError(try store.setEnabled(try XCTUnwrap(recipes.last).name, true))

        let reopened = FlexRecipeStore(stateDirectory: state)
        try reopened.load()
        XCTAssertEqual(reopened.enabled.map(\.name), recipes.dropLast().map(\.name))
    }

    func testARowWithoutItsVersionFolderFailsToLoad() throws {
        let state = temporaryState()
        defer { try? FileManager.default.removeItem(at: state) }
        let store = FlexRecipeStore(stateDirectory: state)
        let recipe = try installedRecipe("gone", in: store)
        try store.replace([recipe])
        try FileManager.default.removeItem(at: recipe.folder)
        XCTAssertThrowsError(try FlexRecipeStore(stateDirectory: state).load())
    }

    func testInstallUpdateAndRemoveKeepOneVersionFolderAndRefuseAnEnabledRecipe() async throws {
        let state = temporaryState()
        defer { try? FileManager.default.removeItem(at: state) }
        let store = FlexRecipeStore(stateDirectory: state)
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

        let removed = try store.remove(name, expected: updated.receipt)
        XCTAssertEqual(store.recipes, [])
        XCTAssertTrue(
            FileManager.default
                .fileExists(atPath: removed.appendingPathComponent(FlexRecipeStore.entryName).path)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.root.appendingPathComponent(name).path))
    }

    func testARecipeWithoutItsEntryOrWithAProgramIsRefusedBeforeAnythingIsWritten() async throws {
        let state = temporaryState()
        defer { try? FileManager.default.removeItem(at: state) }
        let store = FlexRecipeStore(stateDirectory: state)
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
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.root.appendingPathComponent("missing").path))
    }

    func testOverlappingInstallsOfOneNameLeaveOneRecipe() async throws {
        let state = temporaryState()
        defer { try? FileManager.default.removeItem(at: state) }
        let store = FlexRecipeStore(stateDirectory: state)
        let name = "focus-keys"
        let lower = payload(name), upper = payload(name.uppercased())
        async let first = try? store.install(lower, version: "1.0.0", catalog: nil)
        async let second = try? store.install(upper, version: "1.1.0", catalog: nil)
        let installed = await [first, second].compactMap(\.self)
        XCTAssertEqual(installed.count, 1)
        XCTAssertEqual(store.recipes, installed)
        let winner = try XCTUnwrap(installed.first)
        let files = FileManager.default
        let folders = try files.contentsOfDirectory(at: store.root, includingPropertiesForKeys: nil)
        let versions = try folders.flatMap { try files.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }
            .map { $0.resolvingSymlinksInPath().path }
        XCTAssertEqual(versions, [winner.folder.path])
    }

    func testAnUnsafeVersionOrAFileThatIsNotPartOfARecipeIsRefused() async throws {
        let state = temporaryState()
        defer { try? FileManager.default.removeItem(at: state) }
        let store = FlexRecipeStore(stateDirectory: state)
        await XCTAssertThrowsErrorAsync(try await store.install(payload("escape"), version: "../1.0.0", catalog: nil))
        let extra = payload("extra")
        let withLicense = ShellStylePayload(name: extra.name, source: extra.source, files: extra.files + [
            ShellStyleFile(path: "LICENSE", data: Data("license".utf8), executable: false)
        ])
        await XCTAssertThrowsErrorAsync(try await store.install(withLicense, version: "1.0.0", catalog: nil))
        XCTAssertEqual(store.recipes, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.root.path))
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

    private func temporaryState() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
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
