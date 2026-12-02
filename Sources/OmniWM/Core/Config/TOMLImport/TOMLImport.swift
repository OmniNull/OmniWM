// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import TOML

enum TOMLNode: Codable, Equatable, Sendable {
    case string(String)
    case integer(Int64)
    case float(Double)
    case boolean(Bool)
    case offsetDateTime(Date)
    case localDateTime(LocalDateTime)
    case localDate(LocalDate)
    case localTime(LocalTime)
    case array([TOMLNode])
    case table([String: TOMLNode])

    init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: DynamicCodingKey.self) {
            var table: [String: TOMLNode] = [:]
            for key in container.allKeys {
                table[key.stringValue] = try container.decode(TOMLNode.self, forKey: key)
            }
            self = .table(table)
            return
        }

        if var container = try? decoder.unkeyedContainer() {
            var array: [TOMLNode] = []
            while !container.isAtEnd {
                array.append(try container.decode(TOMLNode.self))
            }
            self = .array(array)
            return
        }

        try self.init(scalarFrom: decoder)
    }

    private init(scalarFrom decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .boolean(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .float(value)
        } else if let value = try? container.decode(LocalDateTime.self) {
            self = .localDateTime(value)
        } else if let value = try? container.decode(LocalDate.self) {
            self = .localDate(value)
        } else if let value = try? container.decode(LocalTime.self) {
            self = .localTime(value)
        } else if let value = try? container.decode(Date.self) {
            self = .offsetDateTime(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else {
            throw DecodingError.typeMismatch(
                TOMLNode.self,
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Unsupported TOML node"
                )
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .string(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .integer(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .float(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .boolean(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .offsetDateTime(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .localDateTime(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .localDate(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .localTime(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .array(let values):
            var container = encoder.unkeyedContainer()
            for value in values {
                try container.encode(value)
            }
        case .table(let values):
            var container = encoder.container(keyedBy: DynamicCodingKey.self)
            for (key, value) in values {
                try container.encode(value, forKey: DynamicCodingKey(key))
            }
        }
    }
}

struct TOMLImportReport: Equatable, Sendable {
    var changed: [String] = []
    var retired: [String] = []
    var unknown: [String] = []
    var unresolved: [String] = []
}

enum TOMLImport {
    static func table(_ data: Data) throws -> [String: TOMLNode] {
        do {
            return try TOMLDecoder().decode([String: TOMLNode].self, from: data)
        } catch let error as TOMLDecodingError {
            throw SettingsLuauError(message: error.description)
        }
    }

    static func luauValue(
        _ node: TOMLNode, at path: String, report: inout TOMLImportReport
    ) -> SettingsLuauValue? {
        switch node {
        case let .table(values):
            var fields: [String: SettingsLuauValue] = [:]
            for (key, value) in values.sorted(by: { $0.key < $1.key }) {
                fields[key] = luauValue(value, at: Self.path(key, in: path), report: &report)
            }
            return .record(fields)
        case let .array(values):
            return .list(values.enumerated().compactMap { index, value in
                luauValue(value, at: "\(path)[\(index)]", report: &report)
            })
        case let .string(value):
            return .string(value)
        case let .integer(value):
            return .integer(value)
        case let .float(value):
            return .number(value)
        case let .boolean(value):
            return .boolean(value)
        case .offsetDateTime,
             .localDateTime,
             .localDate,
             .localTime:
            let location = path.isEmpty ? "The root value" : path
            report.unknown.append("\(location) uses a TOML date or time and was left in the original file.")
            return nil
        }
    }

    static func path(_ key: String, in parent: String) -> String {
        let segment = key.isEmpty || !key.utf8.allSatisfy(isBareKeyByte) ? quotedKey(key) : key
        return parent.isEmpty ? segment : "\(parent).\(segment)"
    }

    private static func isBareKeyByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "A") ... UInt8(ascii: "Z"),
             UInt8(ascii: "a") ... UInt8(ascii: "z"),
             UInt8(ascii: "0") ... UInt8(ascii: "9"),
             UInt8(ascii: "-"),
             UInt8(ascii: "_"):
            true
        default:
            false
        }
    }

    private static func quotedKey(_ key: String) -> String {
        var literal = "\""
        for scalar in key.unicodeScalars {
            switch scalar {
            case "\"": literal += "\\\""
            case "\\": literal += "\\\\"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F:
                literal += String(format: "\\u%04X", scalar.value)
            default: literal.unicodeScalars.append(scalar)
            }
        }
        return literal + "\""
    }
}
