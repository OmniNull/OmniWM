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
            return try await CatalogGitHubClient(token: token, publishingReserve: 0).load(
                github,
                commit: commit.lowercased(),
                root: path ?? ""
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
    let client: CatalogGitHubClient?

    init(path: String, kind: Kind, size: Int, url: URL, client: CatalogGitHubClient? = nil) {
        self.path = path
        self.kind = kind
        self.size = size
        self.url = url
        self.client = client
    }

    func read(limit: Int) async throws -> Data {
        guard kind != .unsupported else { throw CatalogToolFailure("\(path) is not a regular file") }
        guard size >= 0, size <= limit else { throw CatalogToolFailure("\(path) exceeds the file size limit") }
        if let client {
            let data = try await client.read(url, limit: size)
            guard data.count == size else {
                throw CatalogGitHubError.unavailable("\(path) differs from the listed file size")
            }
            return data
        }
        let data = try readLocal()
        guard data.count == size else { throw CatalogToolFailure("\(path) differs from the listed file size") }
        return data
    }

    private func readLocal() throws -> Data {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, Kind(mode: info.st_mode) == kind, info.st_size == size else {
            throw CatalogToolFailure("\(path) changed while reading its source")
        }
        return try handle.read(upToCount: size + 1) ?? Data()
    }
}
