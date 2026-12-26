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

    var capabilityLines: [String] {
        Self.capabilityLines(kind: kind, capabilities: capabilities, isPlainWidget: isPlainWidget)
    }

    static func capabilityLines(
        kind: CatalogKind, capabilities: CatalogCapabilities, isPlainWidget: Bool = false
    ) -> [String] {
        var lines: [String] = switch kind {
        case .style: [
                "Window and workspace actions",
                "Clipboard and files you pick or drop",
                "Opens links"
            ]
        case .widget: ["Window and workspace actions"]
        case .app: ["Opens its own window"]
        case .palette: ["Colors only"]
        case .flex: [
                "Installs turned off",
                "When on: shortcuts, modes, window rules, commands and events",
                "When on: its callbacks can launch programs"
            ]
        }
        let component = kind == .widget || kind == .app
        if component, isPlainWidget || capabilities.files {
            lines.append("Files you pick or drop")
            if kind == .widget { lines.append("Opens links") }
        }
        if component, isPlainWidget || capabilities.clipboard { lines.append("Clipboard") }
        for host in capabilities.network {
            lines.append("Network: \(host), after you allow it")
        }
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
