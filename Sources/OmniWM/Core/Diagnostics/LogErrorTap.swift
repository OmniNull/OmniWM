// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

final class LogErrorTap: @unchecked Sendable {
    static let shared = LogErrorTap()

    struct Entry: Sendable {
        let timestamp: Date
        let category: String
        let level: String
        let message: String
        let words: Words

        var reportText: String {
            switch words {
            case .own: return PrivateText.hidingQuotes(in: message)
            case .mixed: return PrivateText.problem(message)
            case let .script(offset):
                let end = message.endIndex
                let start = message.utf8.index(message.startIndex, offsetBy: offset, limitedBy: end) ?? end
                return message[..<start] + PrivateText.scriptMessage(String(message[start...]))
            }
        }
    }

    enum Words {
        case own
        case mixed
        case script(start: Int)
    }

    private static let limit = 256

    private let buffer = LockedRingBuffer<Entry>(capacity: LogErrorTap.limit)

    func record(category: String, level: String, message: String, words: Words = .mixed) {
        buffer.append(
            Entry(
                timestamp: Date(),
                category: RuntimeTraceLimits.boundedString(category),
                level: RuntimeTraceLimits.boundedString(level),
                message: RuntimeTraceLimits.boundedString(message),
                words: words
            )
        )
    }

    func dump() -> String {
        let entries = buffer.snapshot()
        guard !entries.isEmpty else { return "none" }
        return entries
            .map { "\($0.timestamp.ISO8601Format()) [\($0.level)] \($0.category): \($0.reportText)" }
            .joined(separator: "\n")
    }

    func reset() {
        buffer.removeAll()
    }
}
