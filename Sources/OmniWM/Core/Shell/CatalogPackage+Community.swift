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
    var capabilityLines: [String] {
        Self.capabilityLines(kind: kind, capabilities: capabilities)
    }

    static func capabilityLines(kind: CatalogKind, capabilities: CatalogCapabilities) -> [String] {
        var lines: [String] = switch kind {
        case .style: [
                String(localized: "Window and workspace actions"),
                String(localized: "Clipboard and files you pick or drop"),
                String(localized: "Opens links")
            ]
        case .widget: [String(localized: "Window and workspace actions")]
        case .palette: [String(localized: "Colors only")]
        }
        if kind == .widget, capabilities.files {
            lines.append(String(localized: "Files you pick or drop"))
            lines.append(String(localized: "Opens links"))
        }
        if kind == .widget, capabilities.clipboard { lines.append(String(localized: "Clipboard")) }
        for host in capabilities.network {
            lines.append(String(localized: "Network: \(host), after you allow it"))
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
