// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost
import Synchronization

enum ConfigScriptStoreError: Error, Equatable {
    case corrupt
    case tooLarge
    case unreadable(String)
    case unwritable(String)

    var message: String {
        switch self {
        case .corrupt: "The saved store isn't valid; omniwm.store.clear() starts it over."
        case .tooLarge: "The store would exceed \(ConfigScriptStore.byteLimit / 1024) KiB once saved."
        case let .unreadable(reason): "The saved store can't be read: \(reason)"
        case let .unwritable(reason): "The store can't be saved: \(reason)"
        }
    }
}

final class ConfigScriptStore: Sendable {
    struct Snapshot: Equatable, Sendable {
        var values: [String: ConfigScriptStoreValue] = [:]
        var bytes = 0
        var wireBytes = 0
    }

    static let keyLimit = 128
    static let keyLength = Int(OMNI_CONFIG_STORE_KEY_LENGTH)
    static let stringLimit = Int(OMNI_CONFIG_STORE_STRING_LIMIT)
    static let listLimit = Int(OMNI_CONFIG_STORE_LIST_LIMIT)
    static let depthLimit = Int(OMNI_CONFIG_STORE_DEPTH_LIMIT)
    static let wireLimit = Int(OMNI_CONFIG_STORE_WIRE_LIMIT)
    static let byteLimit = Int(OMNI_CONFIG_STORE_BYTE_LIMIT)

    let fileURL: URL
    private let state = Mutex<Result<Snapshot, ConfigScriptStoreError>?>(nil)

    init(fileURL: URL = OmniWMStoragePaths.live.stateDirectory.appendingPathComponent("script-store.json")) {
        self.fileURL = fileURL
    }

    func committed() -> Result<Snapshot, ConfigScriptStoreError> {
        state.withLock { state in
            if let state, case .success = state { return state }
            let loaded = Self.read(fileURL)
            if case .success = loaded { state = loaded }
            return loaded
        }
    }

    func commit(_ snapshot: Snapshot) throws(ConfigScriptStoreError) {
        if case let .success(current) = committed(), current == snapshot { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data: Data
        do {
            data = try encoder.encode(snapshot.values)
        } catch {
            throw .unwritable(error.localizedDescription)
        }
        guard data.count <= Self.byteLimit else { throw .tooLarge }
        do {
            try SettingsFileAccess.replacePrivately(data, at: fileURL)
        } catch {
            throw .unwritable(error.localizedDescription)
        }
        state.withLock { $0 = .success(snapshot) }
    }

    static func key(_ span: omni_config_span) throws(ConfigScriptError) -> String {
        try key(UnsafeRawBufferPointer(start: span.data, count: span.length))
    }

    static func key(_ bytes: UnsafeRawBufferPointer) throws(ConfigScriptError) -> String {
        guard isValidKey(bytes) else {
            throw ConfigScriptError(
                line: nil,
                message: "Store keys need 1 to \(keyLength) letters, digits, '.', '_' or '-'."
            )
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func isValidKey(_ bytes: some Collection<UInt8>) -> Bool {
        (1 ... keyLength).contains(bytes.count) && bytes.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "a") ... UInt8(ascii: "z"),
                 UInt8(ascii: "A") ... UInt8(ascii: "Z"),
                 UInt8(ascii: "0") ... UInt8(ascii: "9"),
                 UInt8(ascii: "."),
                 UInt8(ascii: "_"),
                 UInt8(ascii: "-"): true
            default: false
            }
        }
    }

    private static func read(_ url: URL) -> Result<Snapshot, ConfigScriptStoreError> {
        let data: Data
        do {
            data = try SettingsFileAccess.readContents(at: url, maximumBytes: byteLimit).data
        } catch let error as POSIXError where error.code == .ENOENT {
            return .success(Snapshot())
        } catch let error as POSIXError where error.code == .EFBIG {
            return .failure(.corrupt)
        } catch {
            return .failure(.unreadable(error.localizedDescription))
        }
        guard let values = try? JSONDecoder().decode([String: ConfigScriptStoreValue].self, from: data),
              values.count <= keyLimit
        else { return .failure(.corrupt) }
        var bytes = 0
        var wireBytes = 0
        for (key, value) in values {
            guard isValidKey(key.utf8) else { return .failure(.corrupt) }
            let counts = value.byteCounts
            bytes += key.utf8.count + counts.text
            wireBytes += counts.wire
        }
        guard bytes <= byteLimit, wireBytes <= wireLimit else { return .failure(.corrupt) }
        return .success(Snapshot(values: values, bytes: bytes, wireBytes: wireBytes))
    }
}

struct ConfigScriptStoreStage {
    var snapshot: ConfigScriptStore.Snapshot
    private(set) var location: omni_config_location?

    init(snapshot: ConfigScriptStore.Snapshot, replacingAt location: omni_config_location? = nil) {
        self.snapshot = snapshot
        self.location = location
    }

    mutating func set(
        _ key: String, to wire: omni_config_span, at site: omni_config_location
    ) throws(ConfigScriptError) {
        let previous = snapshot.values[key]
        guard previous != nil || snapshot.values.count < ConfigScriptStore.keyLimit else {
            throw ConfigScriptError(line: nil, message: "The store holds at most \(ConfigScriptStore.keyLimit) keys.")
        }
        let value = try ConfigScriptStoreValue(wire: wire)
        guard previous != value else { return }
        let previousCounts = previous?.byteCounts ?? ConfigScriptStoreValue.ByteCounts()
        let keyBytes = previous == nil ? key.utf8.count : 0
        let bytes = snapshot.bytes - previousCounts.text + keyBytes + value.byteCounts.text
        guard bytes <= ConfigScriptStore.byteLimit else {
            throw ConfigScriptError(
                line: nil,
                message: "The store holds at most \(ConfigScriptStore.byteLimit / 1024) KiB of keys and text."
            )
        }
        let wireBytes = snapshot.wireBytes - previousCounts.wire + wire.length
        guard wireBytes <= ConfigScriptStore.wireLimit else {
            throw ConfigScriptError(
                line: nil,
                message: "The store holds at most \(ConfigScriptStore.wireLimit / 1024) KiB of encoded values."
            )
        }
        snapshot.values[key] = value
        snapshot.bytes = bytes
        snapshot.wireBytes = wireBytes
        location = location ?? site
    }

    mutating func clear(_ key: String, at site: omni_config_location) {
        guard let previous = snapshot.values.removeValue(forKey: key) else { return }
        let counts = previous.byteCounts
        snapshot.bytes -= key.utf8.count + counts.text
        snapshot.wireBytes -= counts.wire
        location = location ?? site
    }

    mutating func clearAll(at site: omni_config_location) {
        guard !snapshot.values.isEmpty else { return }
        snapshot = ConfigScriptStore.Snapshot()
        location = location ?? site
    }
}
