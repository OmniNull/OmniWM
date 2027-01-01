// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellDesktopEditor {
    enum LibraryTarget: Hashable {
        case bar
        case island
        case drawer(String)
    }

    struct LibraryEntry: Identifiable, Equatable {
        let name: String
        let title: String
        let icon: String
        let summary: String
        var available = true
        var problem: String?

        var id: String {
            name
        }
    }

    var metadataProblem: String? {
        let problems = [configuration.metadataError].compactMap(\.self) + controller.shellAppCatalog.problems
        return problems.isEmpty ? nil : problems.joined(separator: "\n")
    }

    func libraryEntries(_ target: LibraryTarget) -> [LibraryEntry] {
        switch target {
        case .bar:
            return (layout?.addable ?? []).map { libraryEntry($0.name) }
        case .island:
            return islandEntries.map {
                LibraryEntry(
                    name: $0.widget, title: $0.descriptor?.title
                        ?? ShellBarLayout.title(of: $0.widget),
                    icon: $0.descriptor?.icon ?? "exclamationmark.triangle",
                    summary: ShellWidgetSettingsModel.description($0.widget),
                    available: $0.descriptor != nil, problem: $0.error
                )
            }
        case let .drawer(id):
            return drawerCandidates(id).map(libraryEntry)
        }
    }

    private func libraryEntry(_ name: String) -> LibraryEntry {
        LibraryEntry(
            name: name, title: ShellBarLayout.title(of: name),
            icon: snapshot?.descriptors[name]?.icon ?? "puzzlepiece.extension",
            summary: ShellWidgetSettingsModel.description(name)
        )
    }
}
