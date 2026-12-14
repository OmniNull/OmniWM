// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

struct ClipboardHistoryPersistence: Sendable {
    static let externalThreshold = 4 * 1024

    let fileURL: URL
    private var externalIDs: Set<UUID> = []

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    private var payloadURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("clipboard-history-items", isDirectory: true)
    }

    mutating func load() throws -> [ClipboardHistoryItem] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue
        else {
            externalIDs.removeAll()
            return []
        }
        var items = try JSONDecoder().decode([ClipboardHistoryItem].self, from: Data(contentsOf: fileURL))
        let url = payloadURL
        let references = items.indices.filter { Self.isReference(items[$0]) }
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            if !references.isEmpty {
                Log.config.error("Clipboard history item directory is missing")
                items.removeAll { Self.isReference($0) }
            }
            externalIDs.removeAll()
            return items
        }
        let folder = try ClipboardHistoryDirectory(url)
        var loaded = Set<UUID>(minimumCapacity: references.count)
        for index in references.reversed() {
            do {
                try Self.restore(&items[index], from: folder)
                loaded.insert(items[index].id)
            } catch let error as POSIXError where error.code == .ENOENT {
                Log.config.error("Clipboard history item file is missing")
                items.remove(at: index)
            }
        }
        try folder.removeUnreferenced(keeping: loaded)
        externalIDs = loaded
        return items
    }

    private static func isReference(_ item: borrowing ClipboardHistoryItem) -> Bool {
        guard item.byteCount > 0 else { return false }
        if item.contents.isEmpty { return true }
        guard item.contents.count == 1 else { return false }
        return item.contents[0].data.isEmpty
    }

    private static func restore(
        _ item: inout ClipboardHistoryItem,
        from directory: borrowing ClipboardHistoryDirectory
    ) throws {
        if item.contents.isEmpty {
            let data = try directory.read(item.id, expectedSize: nil)
            let parts = try PropertyListDecoder().decode([ClipboardHistoryContent].self, from: data)
            guard parts.count > 1, parts.reduce(0, { $0 + $1.data.count }) == item.byteCount
            else { throw CocoaError(.fileReadCorruptFile) }
            item.contents = parts
        } else {
            item.contents[0].data = try directory.read(item.id, expectedSize: item.byteCount)
        }
    }

    mutating func save(_ items: [ClipboardHistoryItem]) throws {
        let parent = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        guard chmod(parent.path, S_IRWXU) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var next = Set<UUID>()
        for index in items.indices where items[index].byteCount >= Self.externalThreshold {
            if next.isEmpty { next.reserveCapacity(externalIDs.count) }
            next.insert(items[index].id)
        }
        let encoder = JSONEncoder()
        let index: Data
        if next.isEmpty {
            index = try encoder.encode(items)
        } else {
            encoder.dataEncodingStrategy = .custom { data, encoder in
                var value = encoder.singleValueContainer()
                try value.encode(data.count >= Self.externalThreshold ? "" : data.base64EncodedString())
            }
            index = try encoder.encode(Index(items: items))
        }
        if next == externalIDs {
            try writeIndex(index)
            return
        }
        try storeChanges(items, next: next, index: index)
        externalIDs = next
    }

    private func writeIndex(_ data: Data) throws {
        try data.write(to: fileURL, options: .atomic)
        if chmod(fileURL.path, S_IRUSR | S_IWUSR) != 0 {
            Log.config.error("Failed to restrict clipboard history index permissions")
        }
    }

    private func storeChanges(_ items: [ClipboardHistoryItem], next: Set<UUID>, index: Data) throws {
        let url = payloadURL
        if mkdir(url.path, S_IRWXU) != 0, errno != EEXIST {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let folder = try ClipboardHistoryDirectory(url)
        do {
            for position in items.indices where items[position].byteCount >= Self.externalThreshold {
                let id = items[position].id
                if externalIDs.contains(id) { continue }
                let parts = items[position].contents
                let data = parts.count == 1 ? parts[0].data : try PropertyListEncoder().encode(parts)
                try folder.replace(id.uuidString, with: data)
            }
            try writeIndex(index)
        } catch {
            for id in next where !externalIDs.contains(id) { folder.remove(id.uuidString) }
            throw error
        }
        for id in externalIDs where !next.contains(id) { folder.remove(id.uuidString) }
    }

    private struct Index: Encodable {
        let items: [ClipboardHistoryItem]

        func encode(to encoder: Encoder) throws {
            var rows = encoder.unkeyedContainer()
            for index in items.indices {
                if items[index].byteCount >= externalThreshold, items[index].contents.count > 1 {
                    var metadata = items[index]
                    metadata.contents = []
                    try rows.encode(metadata)
                } else {
                    try rows.encode(items[index])
                }
            }
        }
    }
}
