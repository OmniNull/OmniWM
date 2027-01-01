// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct HotkeyFilter: Equatable {
    enum Assignment: String, CaseIterable { case all = "All", assigned = "Assigned", free = "Unassigned" }
    var text = ""
    var chord: HotkeyTrigger?
    var assignment = Assignment.all
    var paused = false
}

extension LayoutCompatibility {
    fileprivate var shortcutScope: String {
        switch self {
        case .niri: "Columns"
        case .dwindle: "Splits"
        case .shared: "Columns and splits"
        }
    }
}

final class HotkeyIndex {
    private static let layouts = Dictionary(uniqueKeysWithValues: [LayoutCompatibility.niri, .dwindle, .shared].map {
        (ActionCatalog.normalizedSearchTerm($0.shortcutScope), $0)
    }
    )

    struct Entry {
        let binding: HotkeyBinding
        let label: String
        let paused: Bool
        let aliases: [KeyBinding]
        let layout: LayoutCompatibility?
        let sharedTitle: String?

        var scope: String {
            layout?.shortcutScope ?? binding.category.localizedDisplayName
        }

        func accepts(_ filter: HotkeyFilter) -> Bool {
            if filter.paused && !paused { return false }
            if filter.assignment == .free && !binding.binding.isUnassigned { return false }
            if filter.assignment == .assigned && binding.binding.isUnassigned { return false }
            if let chord = filter.chord {
                return binding.binding.conflicts(with: chord) || aliases.contains { chord.conflicts(with: .chord($0)) }
            }
            return true
        }
    }

    struct Group: Identifiable {
        let id: HotkeyCategory
        var indices: [Int]
    }

    let entries: [Entry]
    let groups: [Group]
    private let searchedGroups: [Group]
    let byID: [String: Int]
    private lazy var text = entries.map { Self.searchTerms($0.binding, aliases: $0.aliases, label: $0.label) }

    init(
        _ bindings: [HotkeyBinding],
        presentation: PresentationShortcuts? = nil,
        paused: (HotkeyBinding) -> Bool = { _ in false }
    ) {
        var rows: [Entry] = []
        var positions: [String: Int] = [:]
        var categories: [HotkeyCategory: [Int]] = [:]
        rows.reserveCapacity(bindings.count)
        positions.reserveCapacity(bindings.count)
        for binding in bindings {
            let spec = ActionCatalog.spec(for: binding.id)
            guard spec?.visibility != .unassignable else { continue }
            let command = binding.command
            let aliases = command.isPresentationLocal ? presentation?.chords(for: command) ?? [] : []
            let label = binding.binding == .presentationDefault ? presentation?.label(for: command) ?? "" : ""
            positions[binding.id] = rows.count
            categories[spec?.category ?? .focus, default: []].append(rows.count)
            rows.append(Entry(
                binding: binding, label: label, paused: paused(binding), aliases: aliases,
                layout: command.isPresentationLocal ? nil : command.layoutCompatibility,
                sharedTitle: binding.coveringCommand.map { ActionCatalog.normalizedSearchTerm($0.displayName) }
            ))
        }
        entries = rows
        byID = positions
        searchedGroups = HotkeyCategory.allCases.compactMap { category in
            categories[category].map { Group(id: category, indices: $0) }
        }
        groups = searchedGroups.map { group in
            Group(id: group.id, indices: group.indices.filter { rows[$0].sharedTitle == nil })
        }
    }

    func matching(_ filter: HotkeyFilter) -> [Group] {
        guard filter != HotkeyFilter() else { return groups }
        let term = filter.chord == nil && !filter.text.isEmpty ? ActionCatalog.normalizedSearchTerm(filter.text) : ""
        let query = Array(term.utf8)
        let scope = term.isEmpty ? nil : Self.layouts[term]
        let terms = term.isEmpty ? [] : text
        return searchedGroups.compactMap { group in
            let hits = group.indices.filter { row in
                let entry = entries[row]
                guard entry.accepts(filter) else { return false }
                if let shared = entry.sharedTitle, query.isEmpty || shared.contains(term) { return false }
                if query.isEmpty || (scope != nil && entry.layout == scope) { return true }
                return SettingsTextSearch.contains(terms[row], query: query)
            }
            return hits.isEmpty ? nil : Group(id: group.id, indices: hits)
        }
    }

    private static func searchTerms(_ row: HotkeyBinding, aliases: [KeyBinding], label: String) -> [UInt8] {
        var list = ActionCatalog.normalizedSearchTerms(for: row.id)
            ?? [row.command.displayName, row.command.layoutCompatibility.rawValue]
            .map(ActionCatalog.normalizedSearchTerm)
        func add(_ trigger: HotkeyTrigger) {
            list.append(ActionCatalog.normalizedSearchTerm(HotkeySettingsDisplayModel.displayString(for: trigger)))
            list
                .append(
                    ActionCatalog
                        .normalizedSearchTerm(HotkeySettingsDisplayModel.humanReadableString(for: trigger))
                )
        }
        if !label.isEmpty { list.append(ActionCatalog.normalizedSearchTerm(label)) }
        add(row.binding)
        if let key = row.modeKey { add(.chord(key)) }
        if row.binding == .presentationDefault, let key = ActionCatalog.spec(for: row.command)?.defaultBinding {
            add(.chord(key))
        }
        for alias in aliases { add(.chord(alias)) }
        return Array(list.joined(separator: "\n").utf8)
    }
}

enum SettingsTextSearch {
    static func contains(_ terms: borrowing [UInt8], query: borrowing [UInt8]) -> Bool {
        guard let first = query.first else { return true }
        guard terms.count >= query.count else { return false }
        for start in 0 ... (terms.count - query.count) where terms[start] == first {
            var index = 1
            while index < query.count, terms[start + index] == query[index] { index += 1 }
            if index == query.count { return true }
        }
        return false
    }
}
