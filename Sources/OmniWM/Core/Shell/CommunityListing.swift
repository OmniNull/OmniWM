// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct CommunityStyleOffer: Equatable, Identifiable, Sendable {
    let listing: ShellStyleListing
    let provider: any ShellStyleSource
    let repositoryName: String
    let path: String
    let official: Bool

    var source: String {
        provider.source
    }

    var isReleaseTag: Bool {
        official && provider is ShellGitHubStyleSource
    }

    var id: String {
        path.isEmpty ? repositoryName : "\(repositoryName)/\(path)"
    }

    var repositoryURL: URL? {
        let ref = (provider as? ShellGitHubStyleSource)?.ref
        return CommunityListing.githubURL(repositoryName, ref: ref, path: path)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.listing == rhs.listing && lhs.source == rhs.source && lhs.id == rhs.id
            && lhs.repositoryURL == rhs.repositoryURL && lhs.official == rhs.official
    }
}

struct CommunityInstalledStyle: Equatable, Sendable {
    let style: ShellStyle
    let receipt: ShellStyleInstaller.Receipt

    var repositoryName: String? {
        ShellGitHubStyleSource.Repository(source: receipt.source)?.id
    }
}

struct CommunityLocalRecipe: Equatable, Sendable {
    let name: String
    let version: String
    let receipt: ShellStyleInstaller.Receipt?
}

enum CommunityListing: Identifiable, Equatable, Sendable {
    case catalog(CatalogPackage)
    case style(CommunityStyleOffer)
    case installed(CommunityInstalledStyle)
    case recipe(CommunityLocalRecipe)

    var id: String {
        switch self {
        case let .catalog(package): package.id
        case let .style(offer): offer.id
        case let .installed(copy): "installed:style:\(copy.style.name)"
        case let .recipe(local): "installed:flex:\(local.name)"
        }
    }

    var kind: CatalogKind {
        switch self {
        case let .catalog(package): package.kind
        case .style,
             .installed: .style
        case .recipe: .flex
        }
    }

    var name: String {
        switch self {
        case let .catalog(package): package.name
        case let .style(offer): offer.listing.name
        case let .installed(copy): copy.style.name
        case let .recipe(local): local.name
        }
    }

    var title: String {
        package?.title ?? manifest?.title ?? name
    }

    var summary: String {
        package?.summary ?? manifest?.summary ?? ""
    }

    var details: String? {
        package?.description ?? manifest?.description
    }

    var author: String? {
        package?.author ?? manifest?.author
    }

    var tags: [String] {
        package?.tags ?? manifest?.tags ?? []
    }

    var category: CatalogCategory? {
        package?.category
    }

    var license: String? {
        package?.license ?? manifest?.license
    }

    var firstListedAt: Date? {
        package?.firstListedAt
    }

    var lastPublishedAt: Date? {
        package?.lastPublishedAt
    }

    var stars: Int? {
        package?.stars
    }

    var version: String? {
        switch self {
        case let .catalog(package): package.version
        case let .style(offer): offer.listing.manifest.version
        case let .installed(copy): copy.receipt.version
        case let .recipe(local): local.version
        }
    }

    var previews: [URL] {
        pictures.filter { CatalogBlockPicture(rawValue: $0.lastPathComponent) == nil }
    }

    var blockPicture: (size: CatalogBlockPicture, url: URL)? {
        for url in pictures {
            if let size = CatalogBlockPicture(rawValue: url.lastPathComponent) { return (size, url) }
        }
        return nil
    }

    private var pictures: [URL] {
        switch self {
        case let .catalog(package): package.previews
        case let .style(offer): offer.listing.previews
        case .installed,
             .recipe: []
        }
    }

    var repositoryName: String? {
        switch self {
        case let .catalog(package): package.repository.fullName
        case let .style(offer): offer.repositoryName
        case let .installed(copy): copy.repositoryName
        case .recipe: nil
        }
    }

    var repositoryURL: URL? {
        switch self {
        case let .catalog(package):
            package.repository.id == 0 ? nil : Self.githubURL(
                package.repository.fullName, ref: package.commit, path: package.path
            )
        case let .style(offer):
            offer.repositoryURL
        case let .installed(copy):
            copy.repositoryName.flatMap { Self.githubURL($0, ref: nil, path: "") }
        case .recipe:
            nil
        }
    }

    var owner: String? {
        repositoryName.flatMap { $0.split(separator: "/").first.map(String.init) }
    }

    var isOfficial: Bool {
        if case let .style(offer) = self { return offer.official }
        return false
    }

    var capabilities: CatalogCapabilities {
        switch self {
        case let .catalog(package): package.capabilities
        case .style: .init()
        case let .installed(copy): copy.receipt.capabilities ?? .init()
        case let .recipe(local): local.receipt?.capabilities ?? .init()
        }
    }

    var abilityLines: [String] {
        CatalogPackage.abilityLines(
            kind: kind, capabilities: capabilities, isPlainWidget: package?.isPlainWidget == true
        )
    }

    var capabilityLines: [String] {
        CatalogPackage.capabilityLines(
            kind: kind, capabilities: capabilities, isPlainWidget: package?.isPlainWidget == true
        )
    }

    var programs: [String]? {
        switch self {
        case let .catalog(package): package.capabilities.programs.map(\.path)
        case let .style(offer): offer.isReleaseTag ? [] : offer.listing.programs
        case let .installed(copy): copy.receipt.capabilities?.programs.map(\.path) ?? []
        case .recipe: []
        }
    }

    var package: CatalogPackage? {
        if case let .catalog(package) = self { return package }
        return nil
    }

    private var manifest: ShellStyleManifest? {
        switch self {
        case .catalog: nil
        case let .style(offer): offer.listing.manifest
        case let .installed(copy): copy.style.manifest
        case .recipe: nil
        }
    }
}

extension CommunityListing {
    static func githubURL(_ repository: String, ref: String?, path: String) -> URL? {
        guard let base = URL(string: "https://github.com/\(repository)") else { return nil }
        guard let ref else { return base }
        let tree = base.appending(path: "tree").appending(component: ref)
        return path.isEmpty ? tree : tree.appending(path: path)
    }

    static func comparisonID(_ id: String) -> String {
        let parts = id.split(separator: "/", maxSplits: 2)
        guard parts.count >= 2 else { return id }
        let repository = "\(parts[0].lowercased())/\(parts[1].lowercased())"
        return parts.count == 2 ? repository : "\(repository)/\(parts[2])"
    }

    func matches(_ word: String) -> Bool {
        if let package { return package.matches(word) }
        if title.localizedStandardContains(word) || name.localizedStandardContains(word)
            || summary.localizedStandardContains(word) || category?.rawValue.localizedStandardContains(word) == true
            || repositoryName?.localizedStandardContains(word) == true
        {
            return true
        }
        if let details, details.localizedStandardContains(word) { return true }
        if let author, author.localizedStandardContains(word) { return true }
        for tag in tags where tag.localizedStandardContains(word) {
            return true
        }
        return false
    }

    func owns(_ receipt: ShellStyleInstaller.Receipt) -> Bool {
        switch self {
        case let .catalog(package):
            receipt.catalog.map(Self.comparisonID) == Self.comparisonID(package.id)
        case let .style(offer):
            receipt.catalog == nil && Self.sameStyleSource(offer.source, receipt.source)
        case let .installed(copy):
            receipt == copy.receipt
        case let .recipe(local):
            receipt == local.receipt
        }
    }

    static func sameStyleSource(_ lhs: String, _ rhs: String) -> Bool {
        if let repository = ShellGitHubStyleSource.Repository(source: lhs) {
            return repository == ShellGitHubStyleSource.Repository(source: rhs)
        }
        return lhs == rhs
    }

    static func sourceDisplayName(_ source: String) -> String {
        if let repository = ShellGitHubStyleSource.Repository(source: source) { return repository.id }
        if source.hasPrefix("checkout:") { return "Checkout at \(source.dropFirst("checkout:".count))" }
        if source.hasPrefix("catalog:") { return String(source.dropFirst("catalog:".count)) }
        return source
    }
}
