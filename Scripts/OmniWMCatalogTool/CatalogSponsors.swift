// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
import OmniWMMetadata

struct CatalogStyleCredits: Codable {
    let tree: String
    let authors: [String: String]

    private static let repository = CatalogGitHubSource.repositoryURL("OmniNull/OmniWM")

    static func load(using github: CatalogGitHubClient, cached: Self?) async throws -> Self {
        let url = repository.appending(path: "git/trees/main:styles")
            .appending(queryItems: [URLQueryItem(name: "recursive", value: "1")])
        let result: CatalogGitHubSource.Tree = try await github.decode(url)
        guard !result.truncated, let tree = result.sha, CatalogGitHubSource.validSHA(tree) else {
            throw CatalogToolFailure("GitHub did not return the full styles directory")
        }
        if let cached, cached.tree == tree { return cached }
        var authors: [String: String] = [:]
        for entry in result.tree {
            let path = entry.path.split(separator: "/")
            guard path.count == 2, path[1] == CatalogManifest.styleFile, entry.type == "blob",
                  entry.mode == "100644", let sha = entry.sha, CatalogGitHubSource.validSHA(sha)
            else { continue }
            let url = repository.appending(path: "git/blobs/\(sha)")
            let bytes = try await github.read(
                url, limit: CatalogLimits.luauSourceBytes, accept: "application/vnd.github.raw+json"
            )
            let document = try LuauLiteralMetadata.json(bytes, filename: entry.path)
            let style = try CatalogManifest.decode(document, path: entry.path, kind: .style)
            guard style.name == String(path[0]), let author = style.author, author.lowercased() != "omninull",
                  CatalogSponsors.isLogin(author)
            else { continue }
            authors[String(path[0])] = author
        }
        return Self(tree: tree, authors: authors)
    }
}

struct CatalogSponsors {
    private var repositories: [Int64: String] = [:]
    private(set) var styles: [String: String] = [:]
    private(set) var unanswered = 0

    func login(for repository: CatalogRepository) -> String? {
        guard let login = repositories[repository.id],
              repository.fullName.lowercased().hasPrefix(login.lowercased() + "/") else { return nil }
        return login
    }

    fileprivate static func isLogin(_ name: String) -> Bool {
        name.utf8.count <= 39 && name.wholeMatch(of: /[A-Za-z0-9]+(-[A-Za-z0-9]+)*/) != nil
    }

    static func find(
        using github: CatalogGitHubClient, repositories: [CatalogGitHubRepository], authors: [String: String],
        published: CatalogIndex
    ) async throws -> Self {
        let owners = Dictionary(uniqueKeysWithValues: repositories.map { ($0.id, $0.ownerLogin) })
        let known = Set(published.packages.compactMap(\.sponsor) + published.styleSponsors.values)
        var sponsors = Self()
        var makers: Set<String> = []
        for login in Set(owners.values).union(authors.values).filter(isLogin).sorted() {
            do {
                if try await github.hasSponsorsPage(login) { makers.insert(login) }
            } catch {
                try Task.checkCancellation()
                sponsors.unanswered += 1
                if known.contains(login) { makers.insert(login) }
            }
        }
        sponsors.repositories = owners.filter { makers.contains($0.value) }
        sponsors.styles = authors.filter { makers.contains($0.value) }
        return sponsors
    }
}
