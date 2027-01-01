// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation

enum PrivateText {
    private static let codeBits = 24
    private static let home = NSHomeDirectory()

    static func hidden(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var hasher = Hasher()
        hasher.combine(text)
        let code = UInt(bitPattern: hasher.finalize()) >> (UInt.bitWidth - codeBits)
        return "hidden(\(text.count) characters, \(String(code, radix: 16)))"
    }

    static func workspace(_ name: String) -> String {
        WorkspaceIDPolicy.normalizeRawID(name) ?? hidden(name)
    }

    static func problem(_ message: String) -> String {
        let place = /\.(?:luau|toml)(?::\d{1,6})?:\s?(?:(?:init|settings|shell)\.luau:\d{1,6}:\s?)?/
        guard let place = message.firstMatch(of: place)?.range else { return hidingQuotes(in: message) }
        return hidingQuotes(in: String(message[..<place.upperBound])) + hidden(String(message[place.upperBound...]))
    }

    static func scriptMessage(_ message: String) -> String {
        guard let place = message.firstMatch(of: /(init|settings|shell)?\.luau:(\d{1,6}):/)
        else { return hidden(message) }
        return "\(place.1 ?? "*").luau:\(place.2): \(hidden(message))"
    }

    static func hidingQuotes(in message: String) -> String {
        guard let quote = message.firstIndex(where: "\"“„«「".contains) else { return message }
        let start = message.index(after: quote)
        let end = message[start...].lastIndex(where: "\"”“»」".contains) ?? message.endIndex
        return "\(message[..<start])\(hidden(String(message[start ..< end])))\(message[end...])"
    }

    static func cleaned(_ text: String) -> String {
        var text = text
        if contains(home, in: &text) { text.replace(home, with: "~") }
        guard contains("@", in: &text) else { return text }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            guard line.utf8.contains(UInt8(ascii: "@")) else { return line }
            return line.replacing(
                /[^\s@"“”<>()\[\]{},;:=|]{1,64}@[^\s@"“”<>()\[\]{},;:=|]+/,
                with: "hidden(mail address)"
            )
        }.joined(separator: "\n")
    }

    private static func contains(_ part: String, in text: inout String) -> Bool {
        var part = part
        return text.withUTF8 { text in
            part.withUTF8 { memmem(text.baseAddress, text.count, $0.baseAddress, $0.count) != nil }
        }
    }
}

extension SettingsLuauValue {
    static let personalFields = [
        ["appRules", "titleRegex"],
        ["appRules", "titleSubstring"],
        ["appTheming", "custom", "darkTemplate"],
        ["appTheming", "custom", "id"],
        ["appTheming", "custom", "name"],
        ["appTheming", "custom", "output"],
        ["appTheming", "custom", "template"],
        ["launcher", "appFolders"],
        ["launcher", "cliFolders"],
        ["launcher", "entries", "arguments"],
        ["launcher", "entries", "command"],
        ["launcher", "entries", "interpreter"],
        ["launcher", "entries", "keywords"],
        ["launcher", "entries", "name"],
        ["launcher", "entries", "path"],
        ["launcher", "entries", "shellExecutable"],
        ["launcher", "entries", "workingDirectory"],
        ["launcher", "shellExecutable"],
        ["scratchpads", "labels"],
        ["shellPermissions", "links", "source"],
        ["shellPermissions", "programs", "command"],
        ["shellPermissions", "programs", "payload"],
        ["shellPermissions", "programs", "source"],
        ["shellPermissions", "widgets", "allowed"],
        ["shellPermissions", "widgets", "denied"],
        ["shellPermissions", "widgets", "source"],
        ["workspaceBar", "iconOverrides"],
        ["workspaces", "displayName"]
    ]

    private static let workspaceFields = [["appRules", "assignToWorkspace"], ["workspaces", "name"]]

    func hidingPersonalText(at path: [String] = []) -> Self {
        switch self {
        case let .record(fields):
            .record(Dictionary(uniqueKeysWithValues: fields.map { key, value in
                (key, value.hidingPersonalText(at: path + [key]))
            }))
        case let .list(rows):
            .list(rows.map { $0.hidingPersonalText(at: path) })
        case let .string(text) where Self.personalFields.contains(where: path.starts):
            .string(PrivateText.hidden(text))
        case let .string(name) where Self.workspaceFields.contains(path):
            .string(PrivateText.workspace(name))
        default:
            self
        }
    }
}
