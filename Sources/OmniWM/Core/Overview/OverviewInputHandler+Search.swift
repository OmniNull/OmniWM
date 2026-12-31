// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension OverviewInputHandler {
    func stepBack() {
        if searchQuery.isEmpty {
            dismissToSelection(animated: true)
        } else {
            updateSearchQuery("")
        }
    }

    func editSearch(_ edit: SearchEdit) {
        switch edit {
        case let .insert(text):
            insertSearchText(text)
        case .selectAll:
            guard !searchQuery.isEmpty, !projection.isSearchTextSelected else { return }
            projection.isSearchTextSelected = true
            updateWindowDisplays()
        case .copy,
             .cut:
            guard projection.isSearchTextSelected else { return }
            searchPasteboard.clearContents()
            if searchPasteboard.setString(searchQuery, forType: .string), edit == .cut {
                updateSearchQuery("")
            }
        case .paste:
            guard let text = searchPasteboard.string(forType: .string), !text.isEmpty else { return }
            insertSearchText(Self.normalizedSearchPaste(text))
        case .deleteBackward,
             .deleteWordBackward,
             .clear:
            guard !searchQuery.isEmpty else { return }
            if projection.isSearchTextSelected || edit == .clear {
                updateSearchQuery("")
            } else if edit == .deleteWordBackward {
                let text = NSAttributedString(string: searchQuery)
                let start = text.nextWord(from: text.length, forward: false)
                updateSearchQuery((searchQuery as NSString).substring(to: start))
            } else {
                updateSearchQuery(String(searchQuery.dropLast()))
            }
        }
    }

    static func normalizedSearchPaste(_ text: String) -> String {
        guard let first = text.firstIndex(where: { $0.isNewline || $0 == "\t" }) else { return text }
        var result = String()
        result.reserveCapacity(text.utf8.count)
        result.append(contentsOf: text[..<first])
        for character in text[first...] {
            result.append(character.isNewline || character == "\t" ? " " : character)
        }
        return result
    }

    private func insertSearchText(_ text: String) {
        updateSearchQuery(projection.isSearchTextSelected ? text : searchQuery + text)
    }

    func endSearch() {
        guard !searchQuery.isEmpty else { return }
        searchQuery = ""
        guard let viewBeforeSearch else { return }
        self.viewBeforeSearch = nil
        projection.restore(viewBeforeSearch, keepingSelection: true)
    }

    func updateSearchQuery(_ query: String) {
        if searchQuery.isEmpty, !query.isEmpty { viewBeforeSearch = projection.view }
        searchQuery = query
        if query.isEmpty, let viewBeforeSearch {
            self.viewBeforeSearch = nil
            projection.restore(viewBeforeSearch)
            updateWindowDisplays(update: .viewport)
            return
        }
        projection.rebuildProjectedLayouts()
        updateWindowDisplays(update: .viewport)
    }
}
