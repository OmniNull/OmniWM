// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CryptoKit
import Foundation
import OmniWMIPC
import OmniWMScriptHost

enum ConfigScriptRuleField: String, CaseIterable {
    case id
    case bundleId
    case appNameSubstring
    case titleSubstring
    case titleRegex
    case axRole
    case axSubrole
    case layout
    case assignToWorkspace
    case assignToWorkspaceForAllWindows
    case initialContainerPrimarySpan
    case minWidth
    case minHeight
    case borderPlacement
    case exemptFromInactiveDimming
    case scratchpad
    case passThrough

    enum Kind {
        case string
        case uuid
        case layout
        case borderPlacement
        case boolean
        case number
        case integer
        case chordList
    }

    var kind: Kind {
        switch self {
        case .id: .uuid
        case .layout: .layout
        case .borderPlacement: .borderPlacement
        case .assignToWorkspaceForAllWindows,
             .exemptFromInactiveDimming: .boolean
        case .initialContainerPrimarySpan,
             .minWidth,
             .minHeight: .number
        case .scratchpad: .integer
        case .passThrough: .chordList
        case .bundleId,
             .appNameSubstring,
             .titleSubstring,
             .titleRegex,
             .axRole,
             .axSubrole,
             .assignToWorkspace: .string
        }
    }

    static func decode(
        _ fields: UnsafeBufferPointer<omni_config_field>,
        passThrough chords: UnsafeBufferPointer<omni_config_span>?,
        ordinal: UInt32, namespace: String? = nil
    ) throws(ConfigScriptError) -> AppRule {
        var values: [Self: omni_config_field] = [:]
        values.reserveCapacity(fields.count)
        for field in fields {
            let name = try string(field.name)
            guard let key = Self(rawValue: name) else { throw invalid("Unknown rule field '\(name)'.") }
            guard key.accepts(field) else { throw invalid("Invalid value type for rule field '\(name)'.") }
            values[key] = field
        }
        func text(_ key: Self) throws(ConfigScriptError) -> String? {
            guard let field = values[key] else { return nil }
            return try string(field.string_value)
        }
        let ruleID = try identifier(try text(.id), ordinal: ordinal, namespace: namespace)
        let layoutName = try text(.layout) ?? IPCRuleLayout.auto.rawValue
        guard let layout = IPCRuleLayout(rawValue: layoutName)
        else { throw invalid("Invalid rule layout '\(layoutName)'.") }
        var borderPlacement: IPCRuleBorderPlacement?
        if let name = try text(.borderPlacement) {
            guard let placement = IPCRuleBorderPlacement(rawValue: name)
            else { throw invalid("Invalid rule border placement '\(name)'.") }
            borderPlacement = placement
        }
        let definition = try IPCRuleDefinition(
            bundleId: text(.bundleId) ?? "",
            appNameSubstring: text(.appNameSubstring),
            titleSubstring: text(.titleSubstring),
            titleRegex: text(.titleRegex),
            axRole: text(.axRole),
            axSubrole: text(.axSubrole),
            layout: layout,
            assignToWorkspace: text(.assignToWorkspace),
            assignToWorkspaceForAllWindows: values[.assignToWorkspaceForAllWindows]?.bool_value,
            initialContainerPrimarySpan: values[.initialContainerPrimarySpan]?.number_value,
            minWidth: values[.minWidth]?.number_value,
            minHeight: values[.minHeight]?.number_value,
            borderPlacement: borderPlacement,
            exemptFromInactiveDimming: values[.exemptFromInactiveDimming]?.bool_value,
            scratchpad: values[.scratchpad].flatMap { Int(exactly: $0.number_value) }
        )
        let passThrough = try decodePassThrough(chords)
        let errors = IPCRuleValidator.validate(definition, hasShortcutPassThrough: !passThrough.isEmpty)
            .messages
        guard errors.isEmpty else { throw invalid(errors.joined(separator: ". ")) }
        return AppRule(definition: definition, id: ruleID, passThrough: passThrough)
    }

    private static func decodePassThrough(
        _ chords: UnsafeBufferPointer<omni_config_span>?
    ) throws(ConfigScriptError) -> AppRuleShortcutPassThrough {
        guard let chords else { return .unspecified }
        guard chords.count <= AppRuleShortcutPassThrough.maximumCount else {
            throw invalid("Too many keyboard chords in rule passThrough.")
        }
        var words: [String] = []
        words.reserveCapacity(chords.count)
        for chord in chords {
            words.append(try string(chord))
        }
        do throws(AppRuleShortcutPassThrough.ValidationError) {
            return try AppRuleShortcutPassThrough(words)
        } catch {
            throw invalid(error.description)
        }
    }

    private func accepts(_ field: omni_config_field) -> Bool {
        switch kind {
        case .string,
             .uuid,
             .layout,
             .borderPlacement: field.kind == OMNI_CONFIG_STRING
        case .boolean: field.kind == OMNI_CONFIG_BOOLEAN
        case .number: field.kind == OMNI_CONFIG_NUMBER
        case .integer: field.kind == OMNI_CONFIG_NUMBER && Int(exactly: field.number_value) != nil
        case .chordList: false
        }
    }

    private static func identifier(
        _ value: String?, ordinal: UInt32, namespace: String?
    ) throws(ConfigScriptError) -> UUID {
        if let value {
            guard let id = UUID(uuidString: value) else { throw invalid("Invalid rule UUID '\(value)'.") }
            return id
        }
        if let namespace {
            var bytes = Array(SHA256.hash(data: Data("omniwm-flex-rule/\(ordinal)/\(namespace)".utf8)))
            bytes[6] = (bytes[6] & 0x0F) | 0x80
            bytes[8] = (bytes[8] & 0x3F) | 0x80
            return UUID(uuid: (
                bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
            ))
        }
        return UUID(uuid: (
            0xC6, 0x63, 0xEB, 0x29, 0xE9, 0x2E, 0x83, 0x08, 0x8F, 0x3B, 0xEF, 0x50,
            UInt8(truncatingIfNeeded: ordinal >> 24), UInt8(truncatingIfNeeded: ordinal >> 16),
            UInt8(truncatingIfNeeded: ordinal >> 8), UInt8(truncatingIfNeeded: ordinal)
        ))
    }

    private static func string(_ span: omni_config_span) throws(ConfigScriptError) -> String {
        let bytes = UnsafeRawBufferPointer(start: span.data, count: span.length)
        guard let value = String(bytes: bytes, encoding: .utf8) else {
            throw invalid("Rule names and string values must be valid UTF-8.")
        }
        return value
    }

    private static func invalid(_ message: String) -> ConfigScriptError {
        ConfigScriptError(line: nil, message: message)
    }
}
