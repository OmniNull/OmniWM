// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct CatalogGitHubRepository: Codable, Equatable {
    let id: Int64
    let fullName: String
    let archived: Bool
    let defaultBranch: String
    let stargazersCount: Int
    var owner: Owner?

    struct Owner: Codable, Equatable {
        let id: Int64
    }

    var isValid: Bool {
        id > 0 && CatalogGitHubSource.validRepository(fullName) && !defaultBranch.isEmpty && stargazersCount >= 0
    }
}

struct CatalogGitHubHead: Codable, Equatable {
    let sha: String
    let tree: String
    let date: Date

    var isValid: Bool {
        CatalogGitHubSource.validSHA(sha) && CatalogGitHubSource.validSHA(tree)
    }
}

enum CatalogGitHubSource {
    struct TreeReference: Decodable {
        let sha: String
    }

    struct Committer: Decodable {
        let date: Date
    }

    struct Commit: Decodable {
        let tree: TreeReference
        let committer: Committer
    }

    struct GitCommit: Decodable {
        let sha: String
        let tree: TreeReference
        let committer: Committer
    }

    struct BranchCommit: Decodable {
        let sha: String
        let commit: Commit
    }

    struct TreeEntry: Decodable {
        let path: String
        let mode: String
        let type: String
        let size: Int?
        let sha: String?
    }

    struct Tree: Decodable {
        let tree: [TreeEntry]
        let sha: String?
        let truncated: Bool

        func files(root: String, folder: URL, client: CatalogGitHubClient) throws -> [CatalogSourceFile] {
            let prefix: String
            if root.isEmpty {
                prefix = ""
            } else {
                guard tree.contains(where: { $0.path == root && $0.type == "tree" }) else {
                    throw CatalogToolFailure("GitHub tree has no directory \(root)")
                }
                prefix = root + "/"
            }
            return tree.compactMap { entry in
                guard entry.type != "tree", entry.path.hasPrefix(prefix) else { return nil }
                let path = String(entry.path.dropFirst(prefix.count))
                let kind: CatalogSourceFile.Kind = switch (entry.type, entry.mode, entry.size) {
                case ("blob", "100644", .some): .regular
                case ("blob", "100755", .some): .executable
                default: .unsupported
                }
                return CatalogSourceFile(
                    path: path,
                    kind: kind,
                    size: entry.size ?? 0,
                    url: folder.appending(path: path),
                    client: client
                )
            }
        }
    }

    static func validRepository(_ name: String) -> Bool {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        let allowed = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._".utf8
        return parts.count == 2 && parts.allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.allSatisfy { allowed.contains($0) }
        }
    }

    static func validSHA(_ value: String) -> Bool {
        let allowed = "0123456789abcdefABCDEF".utf8
        return value.utf8.count == 40 && value.utf8.allSatisfy { allowed.contains($0) }
    }

    static func repositoryURL(_ name: String) -> URL {
        CatalogGitHubClient.api.appending(path: "repos/\(name)")
    }
}

extension CatalogGitHubClient {
    func head(for repository: CatalogGitHubRepository) async throws -> CatalogGitHubHead {
        guard repository.isValid else { throw CatalogGitHubError.unavailable("Invalid GitHub repository metadata") }
        let url = CatalogGitHubSource.repositoryURL(repository.fullName).appending(path: "commits")
            .appending(queryItems: [URLQueryItem(name: "per_page", value: "1")])
        let commits: [CatalogGitHubSource.BranchCommit] = try await decode(url)
        if let entry = commits.first {
            let head = CatalogGitHubHead(sha: entry.sha, tree: entry.commit.tree.sha, date: entry.commit.committer.date)
            if head.isValid { return head }
        }
        throw CatalogGitHubError.unavailable("\(repository.fullName) did not resolve its default-branch head")
    }

    func source(
        for repository: CatalogGitHubRepository, head: CatalogGitHubHead, root: String = ""
    ) async throws -> CatalogSource {
        guard repository.isValid, head.isValid else {
            throw CatalogGitHubError.unavailable("Invalid GitHub repository or commit metadata")
        }
        let treeURL = CatalogGitHubSource.repositoryURL(repository.fullName).appending(path: "git/trees/\(head.tree)")
            .appending(queryItems: [URLQueryItem(name: "recursive", value: "1")])
        let tree: CatalogGitHubSource.Tree = try await decode(treeURL)
        guard !tree.truncated else {
            throw CatalogGitHubError
                .unavailable("GitHub returned a truncated tree for \(repository.fullName) at \(head.sha)")
        }
        let raw = Self.raw.appending(path: "\(repository.fullName)/\(head.sha)")
        let folder = root.isEmpty ? raw : raw.appending(path: root)
        return CatalogSource(
            repository: CatalogRepository(id: repository.id, fullName: repository.fullName),
            commit: head.sha,
            tree: head.tree,
            date: head.date,
            stars: repository.stargazersCount,
            root: root,
            localID: nil,
            folder: folder,
            files: try tree.files(root: root, folder: folder, client: self)
        )
    }

    func load(_ name: String, commit sha: String, root: String) async throws -> CatalogSource {
        let repository: CatalogGitHubRepository = try await decode(CatalogGitHubSource.repositoryURL(name))
        guard repository.isValid else {
            throw CatalogGitHubError.unavailable("\(name) returned invalid GitHub repository metadata")
        }
        let url = CatalogGitHubSource.repositoryURL(repository.fullName).appending(path: "git/commits/\(sha)")
        let commit: CatalogGitHubSource.GitCommit = try await decode(url)
        guard commit.sha == sha else {
            throw CatalogGitHubError.unavailable("\(name) did not resolve the requested commit")
        }
        let head = CatalogGitHubHead(sha: commit.sha, tree: commit.tree.sha, date: commit.committer.date)
        return try await source(for: repository, head: head, root: root)
    }
}
