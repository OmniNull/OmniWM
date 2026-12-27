// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreFoundation
import Foundation

struct AppThemeJSONSettings {
    enum Format: Equatable, Sendable {
        case jsonc
        case versionedJSON(maxVersion: Int)

        var readingOptions: JSONSerialization.ReadingOptions {
            self == .jsonc ? .json5Allowed : []
        }

        var reviewsExistingFile: Bool {
            self != .jsonc
        }

        func accepts(_ document: [String: Any]) -> Bool {
            guard case let .versionedJSON(maxVersion) = self else { return true }
            guard let version = document["version"] else { return true }
            guard let raw = version as? NSNumber, CFGetTypeID(raw) != CFBooleanGetTypeID(),
                  let number = raw as? Int else { return false }
            return (0 ... maxVersion).contains(number)
        }
    }

    struct InvalidSettings: LocalizedError {
        let path: String

        var errorDescription: String? {
            String(
                localized: "Could not merge theme colors into \(path). Check for invalid settings or duplicate color keys."
            )
        }
    }

    let text: String
    let owned: String
    let current: String?

    init(existing: String?, changes: String, path: String, format: Format = .jsonc) throws {
        let error = InvalidSettings(path: path)
        var source = existing ?? "{}\n"
        if format == .jsonc, source.allSatisfy(\.isWhitespace) { source += "{}\n" }
        guard let desired = try JSONSerialization.jsonObject(with: Data(changes.utf8)) as? [String: Any],
              Self.isJSONObject(source, format: format) else { throw error }
        var patch = try Patch(source: source as NSString, error: error, format: format)
        let prior = try patch.merge(desired, at: 0, depth: 0)
        let result = patch.applyingEdits()
        guard Self.isJSONObject(result, format: format) else { throw error }
        text = result
        owned = try Self.canonical(desired)
        current = prior.isEmpty ? (format.reviewsExistingFile && existing != nil ? "" : nil) : try Self.canonical(prior)
    }

    private static func isJSONObject(_ text: String, format: Format) -> Bool {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: format.readingOptions))
            as? [String: Any] else { return false }
        return format.accepts(object)
    }

    private static func canonical(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
        return String(decoding: data, as: UTF8.self)
    }

    private struct Patch {
        // The JSON parser validates the document. These tokens locate values without reserializing it.
        private static let pattern = #"\/\/[^\r\n]*|\/\*[\s\S]*?\*\/|"(?:\\.|[^"\\])*"|[{}\[\]:,]|[^\s{}\[\]:,"/\uFEFF]+"#

        let source: NSString
        let error: InvalidSettings
        let ranges: [NSRange]
        var edits: [(NSRange, String)] = []

        init(source: NSString, error: InvalidSettings, format: Format) throws {
            self.source = source
            self.error = error
            let regex = try NSRegularExpression(pattern: Self.pattern)
            let matches = regex.matches(in: source as String, range: NSRange(location: 0, length: source.length))
                .map(\.range)
            if format != .jsonc {
                var previous = ""
                for range in matches {
                    let token = source.substring(with: range)
                    if token.hasPrefix("/") || (previous == "," && (token == "}" || token == "]")) { throw error }
                    previous = token
                }
            }
            ranges = matches.filter { !source.substring(with: $0).hasPrefix("/") }
        }

        mutating func merge(_ desired: [String: Any], at start: Int, depth: Int) throws -> [String: Any] {
            guard token(start) == "{" else { throw error }
            var firstKey: Int?
            var prior: [String: Any] = [:]
            var remaining = Set(desired.keys)
            var index = start + 1
            while token(index) != "}" {
                if firstKey == nil { firstKey = index }
                guard let key = try? JSONDecoder().decode(String.self, from: Data(token(index).utf8)),
                      token(index + 1) == ":" else { throw error }
                let valueStart = index + 2
                let valueEnd = try endOfValue(at: valueStart)
                let range = NSUnionRange(ranges[valueStart], ranges[valueEnd])
                if let value = desired[key] {
                    guard remaining.remove(key) != nil else { throw error }
                    prior[key] = try mergeValue(value, at: valueStart, range: range, depth: depth)
                }
                index = valueEnd + 1
                if token(index) == "," {
                    index += 1
                } else if token(index) != "}" {
                    throw error
                }
            }
            if !remaining.isEmpty {
                try insert(
                    desired.filter { remaining.contains($0.key) },
                    opening: start,
                    firstKey: firstKey,
                    depth: depth
                )
            }
            return prior
        }

        private mutating func mergeValue(_ value: Any, at start: Int, range: NSRange, depth: Int) throws -> Any? {
            if let object = value as? [String: Any] {
                let current = try merge(object, at: start, depth: depth + 1)
                return current.isEmpty ? nil : current
            }
            let current = try JSONSerialization.jsonObject(
                with: Data(source.substring(with: range).utf8),
                options: [.fragmentsAllowed, .json5Allowed]
            )
            let replacement = try AppThemeJSONSettings.canonical(value)
            if try AppThemeJSONSettings.canonical(current) != replacement {
                edits.append((range, replacement))
            }
            return current
        }

        private func token(_ index: Int) -> String {
            ranges.indices.contains(index) ? source.substring(with: ranges[index]) : ""
        }

        private func endOfValue(at index: Int) throws -> Int {
            let first = token(index)
            guard !first.isEmpty else { throw error }
            guard first == "{" || first == "[" else { return index }
            var depth = 1
            for cursor in (index + 1) ..< ranges.count {
                switch token(cursor) {
                case "{",
                     "[": depth += 1
                case "}",
                     "]": depth -= 1
                default: break
                }
                if depth == 0 { return cursor }
            }
            throw error
        }

        private mutating func insert(
            _ object: [String: Any],
            opening: Int,
            firstKey: Int?,
            depth: Int
        ) throws {
            let indent = String(repeating: "  ", count: depth + 1)
            let newline = source.range(of: "\r\n").location == NSNotFound ? "\n" : "\r\n"
            let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
            let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\n").dropFirst().dropLast()
            let entries = lines.map { String(repeating: "  ", count: depth) + $0 }.joined(separator: newline)
            let position = NSMaxRange(ranges[opening])
            if let firstKey {
                let leading = source.substring(with: NSRange(
                    location: position,
                    length: ranges[firstKey].location - position
                ))
                let separator = leading.contains("\n") || leading.contains("\r") ? "" : newline + indent
                edits.append((NSRange(location: position, length: 0), newline + entries + "," + separator))
            } else {
                edits.append((
                    NSRange(location: position, length: 0),
                    newline + entries + newline + String(indent.dropLast(2))
                ))
            }
        }

        func applyingEdits() -> String {
            let result = NSMutableString(string: source as String)
            for (range, replacement) in edits.sorted(by: { $0.0.location > $1.0.location }) {
                result.replaceCharacters(in: range, with: replacement)
            }
            return result as String
        }
    }
}
