// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

extension ShellStyleInstaller.Catalog {
    init(_ package: CatalogPackage) {
        self.init(
            id: package.id,
            kind: package.kind.rawValue,
            commit: package.commit,
            origin: .init(repository: package.repository.id, kind: package.kind.rawValue, path: package.path),
            capabilities: package.capabilities
        )
    }
}

extension CatalogPackage {
    var isPlainWidget: Bool {
        Self.isPlainWidget(kind, paths: files.lazy.map(\.path))
    }

    static func isPlainWidget(_ kind: CatalogKind, paths: some Sequence<String>) -> Bool {
        kind == .widget && paths.contains { CatalogVerification.pathKey($0) == "init.luau" }
    }

    static func capabilityLines(
        kind: CatalogKind, capabilities: CatalogCapabilities, isPlainWidget: Bool = false
    ) -> [String] {
        abilityLines(kind: kind, capabilities: capabilities, isPlainWidget: isPlainWidget)
            + capabilities.network.map { "Connect to \($0), after you allow it" }
    }

    static func abilityLines(
        kind: CatalogKind, capabilities: CatalogCapabilities, isPlainWidget: Bool = false
    ) -> [String] {
        var lines: [String] = switch kind {
        case .style: ["Control windows and workspaces", "Use the clipboard and files you pick or drop", "Open links"]
        case .widget: ["Control windows and workspaces"]
        case .app: ["Open its own window"]
        case .palette: ["Change colors, nothing else"]
        case .flex: [
                "Arrives turned off", "While it’s on: shortcuts, modes, window rules, commands and events",
                "While it’s on: start programs"
            ]
        }
        let component = kind == .widget || kind == .app
        if component, isPlainWidget || capabilities.files {
            lines.append("Use files you pick or drop")
            if kind == .widget { lines.append("Open links") }
        }
        if component, isPlainWidget || capabilities.clipboard { lines.append("Use the clipboard") }
        return lines
    }

    func matches(_ word: String) -> Bool {
        if title.localizedStandardContains(word) || name.localizedStandardContains(word)
            || summary.localizedStandardContains(word) || category.rawValue.localizedStandardContains(word)
            || repository.fullName.localizedStandardContains(word)
        {
            return true
        }
        if let description, description.localizedStandardContains(word) { return true }
        if let author, author.localizedStandardContains(word) { return true }
        for tag in tags where tag.localizedStandardContains(word) {
            return true
        }
        return false
    }
}
