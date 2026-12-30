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
    private struct Response: Decodable {
        struct Result: Decodable {
            let databaseId: Int64?
            let owner: Account?
            let login: String?
            let sponsorsListing: Listing?
        }

        struct Account: Decodable {
            let login: String
            let databaseId: Int64?
            let sponsorsListing: Listing?
        }

        struct Listing: Decodable {
            let isPublic: Bool
        }

        let data: [String: Result?]
    }

    private var repositories: [Int64: String] = [:]
    var styles: [String: String] = [:]

    func login(for repository: CatalogRepository) -> String? {
        guard let login = repositories[repository.id],
              repository.fullName.lowercased().hasPrefix(login.lowercased() + "/") else { return nil }
        return login
    }

    fileprivate static func isLogin(_ name: String) -> Bool {
        name.utf8.count <= 39 && name.wholeMatch(of: /[A-Za-z0-9]+(-[A-Za-z0-9]+)*/) != nil
    }

    static func fetch(
        using github: CatalogGitHubClient, repositories: [CatalogGitHubRepository], authors: [String: String]
    ) async throws -> Self {
        var fields: [String] = []
        for repository in repositories where repository.isValid && repository.owner != nil {
            let parts = repository.fullName.split(separator: "/")
            fields.append("""
            r\(repository.id): repository(owner: "\(parts[0])", name: "\(parts[1])") {
                databaseId owner { ...Maker }
            }
            """)
        }
        let names = Set(authors.values.filter(isLogin)).sorted()
        for (index, name) in names.enumerated() {
            fields.append("a\(index): repositoryOwner(login: \"\(name)\") { ...Maker }")
        }
        guard !fields.isEmpty else { return Self() }
        let query = """
        query { \(fields.joined(separator: "\n")) }
        fragment Maker on RepositoryOwner {
            login
            ... on User { databaseId }
            ... on Organization { databaseId }
            ... on Sponsorable { sponsorsListing { isPublic } }
        }
        """
        let bytes = try await github.graphQL(query)
        let response = try JSONDecoder().decode(Response.self, from: bytes)
        return Self.match(response, repositories: repositories, authors: authors, names: names)
    }

    private static func match(
        _ response: Response, repositories: [CatalogGitHubRepository], authors: [String: String], names: [String]
    ) -> Self {
        var sponsors = Self()
        for repository in repositories {
            guard let result = response.data["r\(repository.id)"] ?? nil, result.databaseId == repository.id,
                  let owner = result.owner, let expected = repository.owner, expected.id > 0,
                  owner.databaseId == expected.id, owner.sponsorsListing?.isPublic == true,
                  isLogin(owner.login), repository.fullName.lowercased().hasPrefix(owner.login.lowercased() + "/")
            else { continue }
            sponsors.repositories[repository.id] = owner.login
        }
        for (index, name) in names.enumerated() {
            guard let result = response.data["a\(index)"] ?? nil, result.sponsorsListing?.isPublic == true,
                  let login = result.login, isLogin(login), name.lowercased() == login.lowercased()
            else { continue }
            for (style, author) in authors where author == name { sponsors.styles[style] = login }
        }
        return sponsors
    }
}
