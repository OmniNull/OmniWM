// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ClipboardPayloadTests: XCTestCase {
    private var threshold: Int {
        ClipboardHistoryPersistence.externalThreshold
    }

    func testLegacyHistoryStaysUntouchedUntilTheNextSaveAndKeepsEveryItem() async throws {
        let directory = try makeDirectory()
        let pinned = legacyItem("pinned", contents: [
            content("public.utf8-plain-text", .text, filler("p", threshold / 2)),
            content("public.html", .html, filler("h", threshold - threshold / 2))
        ], pinnedAt: Date(timeIntervalSince1970: 2))
        let large = legacyItem("large", contents: [content("public.tiff", .image, filler("i", threshold))])
        let tiny = legacyItem("tiny", contents: [content("public.utf8-plain-text", .text, Data("tiny".utf8))])
        let legacy = try JSONEncoder().encode([pinned, large, tiny])
        let indexURL = configuration(directory).storageURL
        try legacy.write(to: indexURL)
        let store = makeStore(directory)

        let loaded = await store.load()
        XCTAssertEqual(loaded.map(\.id), [pinned.id, large.id, tiny.id])
        try await store.flush()
        XCTAssertEqual(try Data(contentsOf: indexURL), legacy)
        XCTAssertFalse(exists(itemsPath(directory)))

        let added = await store.handleCapture(capture(Data("new".utf8)))
        let newID = try XCTUnwrap(added.first { !$0.isPinned }?.id)
        try await store.flush()

        XCTAssertTrue(exists(payload(directory, pinned.id)))
        XCTAssertTrue(exists(payload(directory, large.id)))
        XCTAssertFalse(exists(payload(directory, tiny.id)))
        XCTAssertFalse(exists(payload(directory, newID)))
        XCTAssertEqual(try mode(itemsPath(directory)), 0o700)
        XCTAssertEqual(try mode(payload(directory, pinned.id)), 0o600)
        XCTAssertEqual(try mode(indexURL), 0o600)
        let restarted = makeStore(directory)
        let reloaded = await restarted.load()
        XCTAssertEqual(reloaded.map(\.id), [pinned.id, newID, large.id, tiny.id])
        for original in [pinned, large, tiny] {
            let item = await restarted.item(id: original.id)
            XCTAssertEqual(item, original)
        }
    }

    func testTheThresholdIsInclusiveAndBothSizesReloadIntact() async throws {
        let directory = try makeDirectory()
        let store = makeStore(directory)
        let atLimit = await store.handleCapture(capture(filler("a", threshold)))
        let atID = try XCTUnwrap(atLimit.first?.id)
        let belowLimit = await store.handleCapture(capture(filler("b", threshold - 1)))
        let belowID = try XCTUnwrap(belowLimit.first?.id)
        try await store.flush()

        XCTAssertTrue(exists(payload(directory, atID)))
        XCTAssertFalse(exists(payload(directory, belowID)))
        XCTAssertEqual(try mode(payload(directory, atID)), 0o600)
        let restarted = makeStore(directory)
        for id in [atID, belowID] {
            let original = await store.item(id: id)
            let reloaded = await restarted.item(id: id)
            XCTAssertEqual(reloaded, original)
        }
    }

    func testMetadataEditsReuseAnUnchangedPayload() async throws {
        let directory = try makeDirectory()
        let store = makeStore(directory)
        let data = filler("s", threshold)
        let captured = await store.handleCapture(capture(data))
        let id = try XCTUnwrap(captured.first?.id)
        try await store.flush()
        let original = try stamp(payload(directory, id))
        let stored = await store.item(id: id)
        let digest = try XCTUnwrap(stored?.digest)

        _ = await store.handleCapture(capture(data))
        try await store.flush()
        _ = await store.pin(id: id, isPinned: true)
        try await store.flush()
        _ = await store.setRecognizedText(id: id, digest: digest, text: "words")
        try await store.flush()
        _ = await store.itemForUse(id: id)
        try await store.flush()

        XCTAssertEqual(try stamp(payload(directory, id)), original)
        let reloaded = await makeStore(directory).item(id: id)
        XCTAssertEqual(reloaded?.numberOfCopies, 3)
        XCTAssertEqual(reloaded?.recognizedText, "words")
        XCTAssertEqual(reloaded?.isPinned, true)
        XCTAssertEqual(reloaded?.contents.first?.data, data)
    }

    func testDeletePruneAndClearRemoveOnlyUnpinnedPayloads() async throws {
        let directory = try makeDirectory()
        let store = makeStore(directory)
        var ids: [UUID] = []
        for tag in ["a", "b", "c"] {
            let captured = await store.handleCapture(capture(filler(tag, threshold)))
            try ids.append(XCTUnwrap(captured.first?.id))
        }
        let pinnedID = ids[0]
        let deletedID = ids[1]
        let prunedID = ids[2]
        _ = await store.pin(id: pinnedID, isPinned: true)
        try await store.flush()
        XCTAssertTrue(ids.allSatisfy { exists(payload(directory, $0)) })

        _ = await store.delete(id: deletedID)
        try await store.flush()
        XCTAssertFalse(exists(payload(directory, deletedID)))

        let afterD = await store.handleCapture(capture(filler("d", threshold)))
        let newID = try XCTUnwrap(afterD.first { !$0.isPinned }?.id)
        _ = await store.updateConfiguration(configuration(directory, maxItems: 1))
        try await store.flush()
        XCTAssertFalse(exists(payload(directory, prunedID)))
        XCTAssertTrue(exists(payload(directory, newID)))

        let cleared = try await store.clear(epoch: 1)
        XCTAssertEqual(cleared.map(\.id), [pinnedID])
        XCTAssertFalse(exists(payload(directory, newID)))
        XCTAssertTrue(exists(payload(directory, pinnedID)))
        let reloaded = await makeStore(directory).load()
        XCTAssertEqual(reloaded.map(\.id), [pinnedID])
    }

    func testBlockedPayloadDirectoryKeepsTheOriginalHistoryUntilARetrySucceeds() async throws {
        let directory = try makeDirectory()
        let large = legacyItem("large", contents: [content("public.tiff", .image, filler("i", threshold))])
        let legacy = try JSONEncoder().encode([large])
        let indexURL = configuration(directory).storageURL
        try legacy.write(to: indexURL)
        try Data().write(to: itemsPath(directory))
        let store = makeStore(directory)
        _ = await store.handleCapture(capture(Data("new".utf8)))

        do {
            try await store.flush()
            XCTFail("Expected the blocked payload directory to fail the save")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: indexURL), legacy)
        let visible = await store.paletteItems()
        XCTAssertEqual(visible.count, 2)
        XCTAssertTrue(visible.contains { $0.id == large.id })

        try FileManager.default.removeItem(at: itemsPath(directory))
        try await store.flush()
        XCTAssertTrue(exists(payload(directory, large.id)))
        let reloaded = await makeStore(directory).item(id: large.id)
        XCTAssertEqual(reloaded, large)
    }
}

extension ClipboardPayloadTests {
    func testARejectedIndexUpdateRemovesOnlyTheNewFileAndAllowsRetry() async throws {
        let directory = try makeDirectory()
        let index = configuration(directory).storageURL
        let store = makeStore(directory)
        let first = await store.handleCapture(capture(filler("saved", threshold)))
        let saved = try XCTUnwrap(first.first?.id)
        try await store.flush()
        let original = try stamp(payload(directory, saved))
        let second = await store.handleCapture(capture(filler("pending", threshold)))
        let pending = try XCTUnwrap(second.first?.id)
        let manager = FileManager.default
        let backup = directory.appendingPathComponent("backup")
        try manager.moveItem(at: index, to: backup)
        try manager.createDirectory(at: index, withIntermediateDirectories: false)
        do {
            try await store.flush()
            XCTFail("Expected the blocked index to reject the update")
        } catch {}
        XCTAssertEqual(try stamp(payload(directory, saved)), original)
        XCTAssertFalse(exists(payload(directory, pending)))
        try manager.removeItem(at: index)
        try manager.moveItem(at: backup, to: index)
        let prior = await makeStore(directory).load()
        XCTAssertEqual(prior, first)
        try await store.flush()
        let restored = await makeStore(directory).load()
        XCTAssertEqual(restored, second)
        XCTAssertEqual(try stamp(payload(directory, saved)), original)
    }

    func testCleanupNeedsAReadableIndexAndOnlyRemovesUnreferencedItemFiles() async throws {
        let directory = try makeDirectory()
        let store = makeStore(directory)
        let saved = await store.handleCapture(capture(filler("image", threshold)))
        let id = try XCTUnwrap(saved.first?.id)
        try await store.flush()
        let index = configuration(directory).storageURL
        let original = try Data(contentsOf: index)
        let orphan = payload(directory, UUID())
        let unrelated = itemsPath(directory).appendingPathComponent("unrelated")
        let contents = Data("not an index".utf8)
        for file in [orphan, unrelated, index] { try contents.write(to: file) }

        let blocked = makeStore(directory)
        _ = await blocked.handleCapture(capture(Data("new".utf8)))
        try await blocked.flush()
        XCTAssertEqual(try Data(contentsOf: index), contents)
        XCTAssertTrue(exists(orphan))
        XCTAssertTrue(exists(payload(directory, id)))

        try original.write(to: index)
        _ = await blocked.handleCapture(capture(Data("later".utf8)))
        XCTAssertTrue(exists(orphan))
        let restored = await blocked.load()
        XCTAssertEqual(restored, saved)
        XCTAssertFalse(exists(orphan))
        XCTAssertTrue(exists(payload(directory, id)))
        XCTAssertEqual(try Data(contentsOf: unrelated), contents)
    }

    func testMissingBytesNeverAppearAsAnEmptyCopyOrCauseAnUnrequestedRewrite() async throws {
        let directory = try makeDirectory()
        let store = makeStore(directory)
        let big = await store.handleCapture(capture(filler("big", threshold)))
        let id = try XCTUnwrap(big.first?.id)
        let saved = await store.handleCapture(capture(Data("still here".utf8)))
        try await store.flush()
        let index = configuration(directory).storageURL
        let original = try Data(contentsOf: index)
        try FileManager.default.removeItem(at: payload(directory, id))

        let restarted = makeStore(directory)
        let visible = await restarted.load()
        XCTAssertEqual(visible, saved.filter { $0.id != id })
        try await restarted.flush()
        XCTAssertEqual(try Data(contentsOf: index), original)
    }

    func testMissingPayloadDirectoryKeepsInlineCopiesAndAcceptsNewOnes() async throws {
        let directory = try makeDirectory()
        let store = makeStore(directory)
        _ = await store.handleCapture(capture(filler("large", threshold)))
        let saved = await store.handleCapture(capture(Data("kept".utf8)))
        try await store.flush()
        let index = configuration(directory).storageURL
        let original = try Data(contentsOf: index)
        try FileManager.default.removeItem(at: itemsPath(directory))

        let restarted = makeStore(directory)
        let visible = await restarted.load()
        XCTAssertEqual(visible, saved.filter { $0.byteCount < threshold })
        try await restarted.flush()
        XCTAssertEqual(try Data(contentsOf: index), original)
        _ = await restarted.handleCapture(capture(Data("new".utf8)))
        try await restarted.flush()
        let confirmed = await makeStore(directory).load()
        XCTAssertEqual(confirmed.map(\.title), ["new", "kept"])
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipboardPayloadTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            try FileManager.default.removeItem(at: directory)
        }
        return directory
    }

    private func configuration(_ directory: URL, maxItems: Int? = nil) -> ClipboardHistoryConfiguration {
        let defaults = SettingsExport.Clipboard.defaults()
        return ClipboardHistoryConfiguration(
            isEnabled: true,
            maxItems: maxItems ?? defaults.maxItems,
            maxItemBytes: defaults.maxItemBytes,
            maxTotalBytes: defaults.maxTotalBytes,
            storageDirectory: directory
        )
    }

    private func makeStore(_ directory: URL) -> ClipboardHistoryStore {
        ClipboardHistoryStore(configuration: configuration(directory), sleep: { _ in throw CancellationError() })
    }

    private func itemsPath(_ directory: URL) -> URL {
        directory.appendingPathComponent("clipboard-history-items", isDirectory: false)
    }

    private func payload(_ directory: URL, _ id: UUID) -> URL {
        itemsPath(directory).appendingPathComponent(id.uuidString, isDirectory: false)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private func mode(_ url: URL) throws -> Int? {
        try (FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
    }

    private func stamp(_ url: URL) throws -> ClipboardFileStamp {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try ClipboardFileStamp(
            inode: XCTUnwrap(attributes[.systemFileNumber] as? NSNumber).uint64Value,
            modified: XCTUnwrap(attributes[.modificationDate] as? Date)
        )
    }

    private func filler(_ tag: String, _ count: Int) -> Data {
        var data = Data(tag.utf8)
        data.append(Data(repeating: UInt8(ascii: "."), count: count - data.count))
        return data
    }

    private func content(_ type: String, _ kind: ClipboardContentKind, _ data: Data) -> ClipboardHistoryContent {
        ClipboardHistoryContent(itemIndex: 0, type: type, kind: kind, data: data)
    }

    private func capture(_ data: Data) -> ClipboardPasteboardCapture {
        ClipboardPasteboardCapture(
            contents: [content("public.utf8-plain-text", .text, data)],
            sourceBundleIdentifier: nil,
            capturedAt: Date(timeIntervalSince1970: 0)
        )
    }

    private func legacyItem(
        _ title: String,
        contents: [ClipboardHistoryContent],
        pinnedAt: Date? = nil
    ) -> ClipboardHistoryItem {
        ClipboardHistoryItem(
            id: UUID(),
            contents: contents,
            title: title,
            sourceBundleIdentifier: "com.example.\(title)",
            firstCopiedAt: Date(timeIntervalSince1970: 1),
            lastCopiedAt: Date(timeIntervalSince1970: 3),
            numberOfCopies: 2,
            digest: "legacy-\(title)",
            byteCount: contents.reduce(0) { $0 + $1.data.count },
            kind: contents[0].kind,
            pinnedAt: pinnedAt,
            derivedText: "derived \(title)",
            recognizedText: nil
        )
    }
}

private struct ClipboardFileStamp: Equatable {
    let inode: UInt64
    let modified: Date
}
