// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum ConfigScriptStoreValue: Equatable, Sendable, Codable {
    case boolean(Bool)
    case number(Double)
    case string(String)
    case list([Self])
    case table([String: Self])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .boolean(value)
        } else if let value = try? container.decode(Double.self) {
            guard value.isFinite else { throw ConfigScriptStoreError.corrupt }
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = try Self.decodedString(value)
        } else {
            guard decoder.codingPath.count <= ConfigScriptStore.depthLimit else {
                throw ConfigScriptStoreError.corrupt
            }
            if var list = try? decoder.unkeyedContainer() {
                self = try Self.decodeList(&list, from: container)
            } else {
                let entries = try container.decode([String: Self].self)
                guard entries.count <= ConfigScriptStore.listLimit,
                      entries.keys.allSatisfy({ ConfigScriptStore.isValidKey($0.utf8) })
                else { throw ConfigScriptStoreError.corrupt }
                self = .table(entries)
            }
        }
    }

    private static func decodeList(
        _ container: inout any UnkeyedDecodingContainer, from single: any SingleValueDecodingContainer
    ) throws -> Self {
        guard let count = container.count, count <= ConfigScriptStore.listLimit else {
            throw ConfigScriptStoreError.corrupt
        }
        if count == 0 { return .table([:]) }
        if let strings = try? single.decode([String].self) { return try .list(strings.map(decodedString)) }
        var values: [Self] = []
        values.reserveCapacity(count)
        for _ in 0 ..< count {
            try values.append(container.decode(Self.self))
        }
        return .list(values)
    }

    private static func decodedString(_ value: String) throws -> Self {
        guard value.utf8.count <= ConfigScriptStore.stringLimit else { throw ConfigScriptStoreError.corrupt }
        return .string(value)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.boolean(left), .boolean(right)): left == right
        case let (.number(left), .number(right)): left.bitPattern == right.bitPattern
        case let (.string(left), .string(right)): sameBytes(left, right)
        case let (.list(left), .list(right)): sameValues(left, right)
        case let (.table(left), .table(right)): left == right
        default: false
        }
    }

    private static func sameValues(_ left: [Self], _ right: [Self]) -> Bool {
        left.withUnsafeBufferPointer { lhs in
            right.withUnsafeBufferPointer { rhs in
                guard lhs.count == rhs.count else { return false }
                guard lhs.baseAddress != rhs.baseAddress else { return true }
                for index in lhs.indices where lhs[index] != rhs[index] { return false }
                return true
            }
        }
    }

    private static func sameBytes(_ left: String, _ right: String) -> Bool {
        let compared = left.utf8.withContiguousStorageIfAvailable { lhs in
            right.utf8.withContiguousStorageIfAvailable { rhs in
                lhs.count == rhs.count && (lhs.isEmpty || lhs.baseAddress == rhs.baseAddress
                    || memcmp(lhs.baseAddress!, rhs.baseAddress!, lhs.count) == 0)
            }
        }
        return (compared ?? nil) ?? left.utf8.elementsEqual(right.utf8)
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case let .boolean(value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case let .number(value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case let .string(value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case let .list(values):
            var container = encoder.unkeyedContainer()
            for value in values {
                switch value {
                case let .boolean(value): try container.encode(value)
                case let .number(value): try container.encode(value)
                case let .string(value): try container.encode(value)
                case .list,
                     .table: try container.encode(value)
                }
            }
        case let .table(value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        }
    }
}
