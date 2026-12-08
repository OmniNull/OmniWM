// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
import OmniWMCatalog

struct CatalogSourceSpec: Decodable {
    let github: String?
    let commit: String?
    let path: String?
    let dir: String?
    let id: String?

    func load(generatedAt: Date, token: String?) async throws -> CatalogSource {
        if let dir, let id, github == nil, commit == nil, path == nil,
           dir.hasPrefix("/"), !dir.contains("\0"), !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return try CatalogSource.directory(dir, id: id, date: generatedAt)
        }
        if let github, let commit, dir == nil, id == nil,
           CatalogGitHubSource.validRepository(github), CatalogGitHubSource.validSHA(commit),
           path.map(CatalogVerification.isRelativePath) ?? true
        {
            return try await CatalogGitHubSource.load(
                github,
                commit: commit.lowercased(),
                root: path ?? "",
                token: token
            )
        }
        throw CatalogToolFailure(
            "Expected { dir = \"/absolute/path\", id = \"stable-id\" } or { github = \"owner/repo\", commit = \"full SHA\", path = \"optional folder\" }"
        )
    }
}

struct CatalogSource {
    let repository: CatalogRepository
    let commit: String
    let tree: String?
    let date: Date
    let stars: Int
    let root: String
    let localID: String?
    let folder: URL
    let files: [CatalogSourceFile]

    static func directory(_ path: String, id: String, date: Date) throws -> Self {
        let folder = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            throw CatalogToolFailure("\(path) is not a directory")
        }
        return Self(
            repository: CatalogRepository(id: 0, fullName: id),
            commit: "local",
            tree: nil,
            date: date,
            stars: 0,
            root: "",
            localID: id,
            folder: folder,
            files: try localFiles(folder)
        )
    }

    private static func localFiles(_ folder: URL) throws -> [CatalogSourceFile] {
        var failure: (any Error)?
        guard let entries = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: nil, errorHandler: { _, error in
                failure = error
                return false
            }
        ) else { throw CatalogToolFailure("Cannot list \(folder.path)") }
        let root = folder.pathComponents
        var files: [CatalogSourceFile] = []
        for case let url as URL in entries {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            guard info.st_mode & S_IFMT != S_IFDIR else { continue }
            let components = url.standardizedFileURL.pathComponents
            guard components.starts(with: root) else {
                throw CatalogToolFailure("Cannot locate \(url.path) in \(folder.path)")
            }
            let path = components.dropFirst(root.count).joined(separator: "/")
            let kind = CatalogSourceFile.Kind(mode: info.st_mode)
            files.append(CatalogSourceFile(path: path, kind: kind, size: Int(info.st_size), url: url))
            if kind == .unsupported { entries.skipDescendants() }
        }
        if let failure { throw failure }
        return files.sorted { $0.path < $1.path }
    }
}

struct CatalogSourceFile {
    enum Kind {
        case regular
        case executable
        case unsupported

        init(mode: mode_t) {
            if mode & S_IFMT != S_IFREG || mode & (S_ISUID | S_ISGID) != 0 {
                self = .unsupported
            } else {
                self = mode & (S_IXUSR | S_IXGRP | S_IXOTH) == 0 ? .regular : .executable
            }
        }
    }

    let path: String
    let kind: Kind
    let size: Int
    let url: URL

    func read(limit: Int) async throws -> Data {
        guard kind == .regular else { throw CatalogToolFailure("\(path) is not a non-executable regular file") }
        guard size >= 0, size <= limit else { throw CatalogToolFailure("\(path) exceeds the file size limit") }
        let data = if url.isFileURL {
            try readLocal()
        } else {
            try await CatalogSourceHTTP.read(url, limit: size)
        }
        guard data.count == size else { throw CatalogToolFailure("\(path) differs from the listed file size") }
        return data
    }

    private func readLocal() throws -> Data {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, Kind(mode: info.st_mode) == .regular, info.st_size == size else {
            throw CatalogToolFailure("\(path) changed while reading its source")
        }
        return try handle.read(upToCount: size + 1) ?? Data()
    }
}

private enum CatalogGitHubSource {
    private struct Repository: Decodable {
        let id: Int64
        let fullName: String
        let stargazersCount: Int
    }

    private struct Commit: Decodable {
        let sha: String
        let tree: TreeReference
        let committer: Committer
    }

    private struct TreeReference: Decodable {
        let sha: String
    }

    private struct Committer: Decodable {
        let date: Date
    }

    private struct TreeEntry: Decodable {
        let path: String
        let mode: String
        let type: String
        let size: Int?
    }

    private struct Tree: Decodable {
        let tree: [TreeEntry]
        let truncated: Bool

        func files(root: String, folder: URL) throws -> [CatalogSourceFile] {
            guard !root.isEmpty else { return collect(prefix: "", folder: folder) }
            guard tree.contains(where: { $0.path == root && $0.type == "tree" }) else {
                throw CatalogToolFailure("GitHub tree has no directory \(root)")
            }
            return collect(prefix: root + "/", folder: folder)
        }

        private func collect(prefix: String, folder: URL) -> [CatalogSourceFile] {
            tree.compactMap { entry in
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
                    url: folder.appending(path: path)
                )
            }
        }
    }

    private static let base = URL(string: "https://api.github.com/repos")!
    private static let raw = URL(string: "https://raw.githubusercontent.com")!
    private static let metadataLimit = 16 << 20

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

    static func load(_ name: String, commit sha: String, root: String, token: String?) async throws -> CatalogSource {
        let repository: Repository = try await decode(base.appending(path: name), token: token)
        guard repository.id > 0, validRepository(repository.fullName) else {
            throw CatalogToolFailure("\(name) returned invalid GitHub repository metadata")
        }
        let api = base.appending(path: repository.fullName)
        let commit: Commit = try await decode(api.appending(path: "git/commits/\(sha)"), token: token)
        guard commit.sha == sha, validSHA(commit.tree.sha) else {
            throw CatalogToolFailure("\(name) did not resolve the requested commit and tree")
        }
        let treeURL = api.appending(path: "git/trees/\(commit.tree.sha)")
            .appending(queryItems: [URLQueryItem(name: "recursive", value: "1")])
        let tree: Tree = try await decode(treeURL, token: token)
        guard !tree.truncated
        else { throw CatalogToolFailure("GitHub returned a truncated tree for \(name) at \(sha)") }
        let rawRoot = raw.appending(path: "\(repository.fullName)/\(sha)")
        let folder = root.isEmpty ? rawRoot : rawRoot.appending(path: root)
        return CatalogSource(
            repository: CatalogRepository(id: repository.id, fullName: repository.fullName),
            commit: sha,
            tree: commit.tree.sha,
            date: commit.committer.date,
            stars: repository.stargazersCount,
            root: root,
            localID: nil,
            folder: folder,
            files: try tree.files(root: root, folder: folder)
        )
    }

    private static func decode<T: Decodable>(_ url: URL, token: String?) async throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: await CatalogSourceHTTP.read(url, limit: metadataLimit, token: token))
    }
}

private final class CatalogSourceHTTP: NSObject, URLSessionTaskDelegate, Sendable {
    private static let session = URLSession(
        configuration: .ephemeral,
        delegate: CatalogSourceHTTP(),
        delegateQueue: nil
    )

    func urlSession(
        _: URLSession, task: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let original = task.originalRequest?.url, let url = request.url,
              url.scheme == "https", url.host == original.host, url.port == original.port
        else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    static func read(_ url: URL, limit: Int, token: String? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("omniwm-catalog", forHTTPHeaderField: "User-Agent")
        if url.host == "api.github.com" {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            if let token, !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        }
        let (temporaryFile, response) = try await session.download(for: request)
        let files = FileManager.default
        defer { try? files.removeItem(at: temporaryFile) }
        let status = (response as? HTTPURLResponse)?.statusCode
        guard status == 200 else {
            let code = status.map { String($0) } ?? "unknown"
            throw CatalogToolFailure("GitHub could not send \(url.path) (HTTP \(code))")
        }
        let attributes = try files.attributesOfItem(atPath: temporaryFile.path)
        guard let size = (attributes[.size] as? NSNumber)?.intValue, size <= limit else {
            throw CatalogToolFailure("\(url.path) exceeds the download size limit")
        }
        return try Data(contentsOf: temporaryFile, options: .mappedIfSafe)
    }
}
