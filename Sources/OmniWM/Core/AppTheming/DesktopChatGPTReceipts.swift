// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct DesktopChatGPTReceipts: Sendable {
    struct Pending: Codable, Equatable, Sendable {
        let before: String
        let after: String
    }

    struct Record: Codable, Equatable, Sendable {
        let committed: String?
        var savedAt: Date?
        var pending: Pending?
    }

    private let url: URL

    init(directory: URL, home: URL) {
        let key = AppThemeFileWriter.digest(AppThemeOutputPolicy.resolve(home).path)
        url = directory.appendingPathComponent("chatgpt-appearance-\(key).json")
    }

    func load() throws -> Record? {
        guard let data = try AppThemeFileWriter.read(url) else { return nil }
        return try JSONDecoder().decode(Record.self, from: data)
    }

    func save(_ record: Record) throws {
        try AppThemeFileWriter.writeAtomically(JSONEncoder().encode(record), to: url, mode: 0o600)
    }

    func commit(_ digest: String, savedAt: Date?) throws {
        let next = Record(committed: digest, savedAt: savedAt)
        if (try? load()) != next { try save(next) }
    }
}
