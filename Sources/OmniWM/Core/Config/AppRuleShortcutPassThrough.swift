// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost

struct AppRuleShortcutPassThrough: Codable, Equatable, Sendable {
    static let maximumCount = Int(OMNI_CONFIG_RULE_PASS_THROUGH_LIMIT)
    static let maximumChordBytes = Int(OMNI_CONFIG_RULE_CHORD_BYTE_LIMIT)

    enum ValidationError: Error, CustomStringConvertible {
        case tooMany
        case tooLong
        case invalidChord(String)

        var description: String {
            switch self {
            case .tooMany: "Too many keyboard chords in rule passThrough."
            case .tooLong: "A keyboard chord in rule passThrough is too long."
            case let .invalidChord(chord): "Invalid keyboard chord '\(chord)' in rule passThrough."
            }
        }
    }

    private enum Storage: Equatable, Sendable {
        case empty(explicitlySet: Bool)
        case chords([String])
    }

    private let storage: Storage
    static let unspecified = AppRuleShortcutPassThrough(storage: .empty(explicitlySet: false))

    var chords: [String] {
        guard case let .chords(chords) = storage else { return [] }
        return chords
    }

    var isEmpty: Bool {
        if case .empty = storage { return true }
        return false
    }

    var isSpecified: Bool {
        if case let .empty(explicitlySet) = storage { return explicitlySet }
        return true
    }

    private init(storage: Storage) {
        self.storage = storage
    }

    init(_ chords: [String]) throws(ValidationError) {
        guard chords.count <= Self.maximumCount else { throw .tooMany }
        for chord in chords {
            guard chord.utf8.count <= Self.maximumChordBytes else { throw .tooLong }
            guard let binding = KeySymbolMapper.fromHumanReadable(
                      chord,
                      hyperMask: HyperKeyModifiers.default.carbonMask
                  ),
                  !binding.isUnassigned
            else { throw .invalidChord(chord) }
        }
        storage = chords.isEmpty ? .empty(explicitlySet: true) : .chords(chords)
    }

    func removingChord(at index: Int) -> Self {
        var remaining = chords
        guard remaining.indices.contains(index) else { return self }
        remaining.remove(at: index)
        return remaining.isEmpty ? .unspecified : Self(storage: .chords(remaining))
    }

    func resolve(hyperMask: UInt32) -> [KeyBinding] {
        chords.compactMap { KeySymbolMapper.fromHumanReadable($0, hyperMask: hyperMask) }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let chords = try container.decode([String].self)
        do throws(ValidationError) {
            try self.init(chords)
        } catch {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: error.description)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(chords)
    }
}
