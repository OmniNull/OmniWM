// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct WindowSwitcherName: Equatable {
    let text: String
    var difference: Range<String.Index>?

    var endsWithWhatMatters: Bool {
        guard let difference else { return text.hasPrefix("~/") || text.count(where: { $0 == "/" }) > 1 }
        return text.distance(from: text.startIndex, to: difference.lowerBound)
            > text.distance(from: difference.upperBound, to: text.endIndex)
    }
}

enum WindowSwitcherTitle {
    private static let separators = [" — ", " – ", " - "]
    static let fewestSharedCharacters = 4

    static func name(appName: String, title: String) -> String {
        let app = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        var detail = title.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if detail.hasPrefix("/") {
            detail = (detail as NSString).lastPathComponent
        }
        for separator in separators {
            if detail.hasPrefix(app + separator) {
                detail.removeFirst(app.count + separator.count)
                break
            }
            if detail.hasSuffix(separator + app) {
                detail.removeLast(separator.count + app.count)
                break
            }
        }
        return detail.isEmpty || detail.caseInsensitiveCompare(app) == .orderedSame ? app : detail
    }

    static func names(of windows: [(appName: String, title: String)]) -> [WindowSwitcherName] {
        var names = windows.map { WindowSwitcherName(text: name(appName: $0.appName, title: $0.title)) }
        for members in Dictionary(grouping: windows.indices, by: { windows[$0].appName }).values
            where members.count > 1
        {
            let words = members.map { split(names[$0].text) }
            for (position, member) in members.enumerated() {
                names[member].difference = difference(at: position, in: words)
            }
        }
        return names
    }

    private static func difference(at position: Int, in words: [[Substring]]) -> Range<String.Index>? {
        let own = words[position]
        var closest = (shared: fewestSharedCharacters - 1, range: 0 ..< 0)
        for other in words.indices where other != position {
            let candidate = words[other]
            let limit = min(own.count, candidate.count)
            var start = 0
            while start < limit, own[start] == candidate[start] {
                start += 1
            }
            var end = 0
            while end < limit - start, own[own.count - 1 - end] == candidate[candidate.count - 1 - end] {
                end += 1
            }
            guard start < own.count - end else { continue }
            let shared = letters(in: own[..<start]) + letters(in: own[(own.count - end)...])
            if shared > closest.shared { closest = (shared, start ..< own.count - end) }
        }
        let different = own[closest.range]
        let isWord = { (word: Substring) in word.first.map(Self.isWord) == true }
        guard let first = different.first(where: isWord) ?? different.first,
              let last = different.last(where: isWord) ?? different.last
        else { return nil }
        return first.startIndex ..< last.endIndex
    }

    private static func letters(in words: ArraySlice<Substring>) -> Int {
        words.reduce(0) { $0 + ($1.first.map(isWord) == true ? $1.count : 0) }
    }

    private static func isWord(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    static func split(_ text: String) -> [Substring] {
        var words: [Substring] = []
        var start = text.startIndex
        var previous: Character?
        for index in text.indices {
            let character = text[index]
            if let previous, !continues(character, after: previous) {
                words.append(text[start ..< index])
                start = index
            }
            previous = character
        }
        if start < text.endIndex { words.append(text[start...]) }
        return words
    }

    private static func continues(_ character: Character, after previous: Character) -> Bool {
        guard isWord(character), isWord(previous), character.isNumber == previous.isNumber else { return false }
        return !character.isUppercase || previous.isUppercase
    }
}
