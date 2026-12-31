// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

package enum CatalogKind: String, Codable, CaseIterable, Sendable {
    case style
    case widget
    case palette
    case app
    case flex
}

package enum CatalogCategory: String, Codable, CaseIterable, Sendable {
    case fullProfile = "Full Profile"
    case bar = "Bar"
    case island = "Island"
    case system = "System"
    case workspacesAndWindows = "Workspaces & Windows"
    case media = "Media"
    case network = "Network"
    case productivity = "Productivity"
    case utilities = "Utilities"
    case light = "Light"
    case dark = "Dark"
    case adaptive = "Adaptive"
    case shortcutsAndModes = "Shortcuts & Modes"
    case rulesAndPlacement = "Rules & Placement"
    case navigationAndFocus = "Navigation & Focus"
    case layoutAndSizing = "Layout & Sizing"
    case workspacesAndDisplays = "Workspaces & Displays"
    case eventsAndAutomation = "Events & Automation"
    case appLaunching = "App Launching & Integrations"
    case other = "Other"

    package init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .other
    }

    package func supports(_ kind: CatalogKind) -> Bool {
        switch (self, kind) {
        case (.other, _),
             (.fullProfile, .style),
             (.bar, .style),
             (.island, .style),
             (.system, .widget),
             (.system, .app),
             (.workspacesAndWindows, .widget),
             (.media, .widget),
             (.media, .app),
             (.network, .widget),
             (.productivity, .widget),
             (.productivity, .app),
             (.utilities, .widget),
             (.utilities, .app),
             (.light, .palette),
             (.dark, .palette),
             (.adaptive, .palette),
             (.shortcutsAndModes, .flex),
             (.rulesAndPlacement, .flex),
             (.navigationAndFocus, .flex),
             (.layoutAndSizing, .flex),
             (.workspacesAndDisplays, .flex),
             (.eventsAndAutomation, .flex),
             (.appLaunching, .flex):
            true
        default:
            false
        }
    }
}

package struct CatalogRepository: Codable, Equatable, Sendable {
    package let id: Int64
    package let fullName: String

    package init(id: Int64, fullName: String) {
        self.id = id
        self.fullName = fullName
    }
}

package struct CatalogProgram: Codable, Hashable, Sendable {
    package let path: String
    package let argv: [String]
    package let sha256: String

    package init(path: String, argv: [String], sha256: String) {
        self.path = path
        self.argv = argv
        self.sha256 = sha256
    }
}

package struct CatalogCapabilities: Codable, Equatable, Sendable {
    package let network: [String]
    package let files: Bool
    package let clipboard: Bool
    package let programs: [CatalogProgram]

    package init(
        network: [String] = [],
        files: Bool = false,
        clipboard: Bool = false,
        programs: [CatalogProgram] = []
    ) {
        self.network = network
        self.files = files
        self.clipboard = clipboard
        self.programs = programs
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        network = try container.decodeIfPresent([String].self, forKey: .network) ?? []
        files = try container.decodeIfPresent(Bool.self, forKey: .files) ?? false
        clipboard = try container.decodeIfPresent(Bool.self, forKey: .clipboard) ?? false
        programs = try container.decodeIfPresent([CatalogProgram].self, forKey: .programs) ?? []
    }
}

package struct CatalogFile: Codable, Equatable, Sendable {
    package let path: String
    package let size: Int
    package let sha256: String

    package init(path: String, size: Int, sha256: String) {
        self.path = path
        self.size = size
        self.sha256 = sha256
    }
}

package struct CatalogAsset: Codable, Equatable, Sendable {
    package let url: String
    package let size: Int
    package let sha256: String

    package init(url: String, size: Int, sha256: String) {
        self.url = url
        self.size = size
        self.sha256 = sha256
    }
}

package struct CatalogPackage: Codable, Equatable, Identifiable, Sendable {
    package static let defaultAPI = 1

    package let id: String
    package let kind: CatalogKind
    package let name: String
    package let version: String
    package let title: String
    package let summary: String
    package let description: String?
    package let category: CatalogCategory
    package let tags: [String]
    package let author: String?
    package let license: String
    package let repository: CatalogRepository
    package let path: String
    package let commit: String
    package let tree: String?
    package let minOmniWM: String?
    package let api: Int
    package let stars: Int
    package let firstListedAt: Date
    package let lastPublishedAt: Date
    package let capabilities: CatalogCapabilities
    package let previews: [URL]
    package let icon: String?
    package let sponsor: String?
    package private(set) var files: [CatalogFile]
    package let asset: CatalogAsset

    package init(
        id: String, kind: CatalogKind, name: String, version: String,
        title: String? = nil, summary: String = "", description: String? = nil,
        category: CatalogCategory = .other, tags: [String] = [], author: String? = nil, license: String,
        repository: CatalogRepository, path: String = "", commit: String = "local", tree: String? = nil,
        minOmniWM: String? = nil, api: Int = defaultAPI, stars: Int = 0,
        firstListedAt: Date, lastPublishedAt: Date? = nil, capabilities: CatalogCapabilities = .init(),
        previews: [URL] = [], icon: String? = nil, sponsor: String? = nil, files: [CatalogFile], asset: CatalogAsset
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.version = version
        self.title = title ?? name
        self.summary = summary
        self.description = description
        self.category = category
        self.tags = tags
        self.author = author
        self.license = license
        self.repository = repository
        self.path = path
        self.commit = commit
        self.tree = tree
        self.minOmniWM = minOmniWM
        self.api = api
        self.stars = stars
        self.firstListedAt = firstListedAt
        self.lastPublishedAt = lastPublishedAt ?? firstListedAt
        self.capabilities = capabilities
        self.previews = previews
        self.icon = icon
        self.sponsor = sponsor
        self.files = files
        self.asset = asset
        sortFiles()
    }

    mutating func sortFiles() {
        files.sort { $0.path < $1.path }
    }
}
