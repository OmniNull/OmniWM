// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct CommunityCatalogSource: Sendable {
    struct Fetch: Sendable {
        let index: CatalogIndex
        var stale: String?
    }

    private struct CachedIndex: Codable {
        let etag: String?
        let savedAt: Date
        let body: Data
    }

    private struct Cached {
        let etag: String?
        let savedAt: Date
        let index: CatalogIndex
    }

    static let repository = "OmniNull/OmniWM-Community"
    static let developmentFolder = ".build/community-catalog"
    static let productionIndex = URL(string: "https://raw.githubusercontent.com/\(repository)/index/index.json")!
    static let releaseDownloads = "https://github.com/\(repository)/releases/download/"
    static let cacheName = "community-index.json"
    static let current = checkout() ?? production()

    let index: URL
    var session: URLSession = .shared
    var appVersion: ReleaseVersion?
    var cache: URL?

    var id: String {
        index.absoluteString
    }

    static func production(
        stateDirectory: URL = OmniWMStoragePaths.live.stateDirectory, appVersion: ReleaseVersion? = nil
    ) -> Self {
        Self(
            index: productionIndex,
            appVersion: appVersion ?? Bundle.main.releaseVersion,
            cache: stateDirectory.appendingPathComponent(cacheName)
        )
    }

    static func checkout(executable: URL? = Bundle.main.executableURL) -> Self? {
        guard let executable, executable.standardizedFileURL.path.contains("/.build/") else { return nil }
        var directory = executable.standardizedFileURL.deletingLastPathComponent()
        while directory.pathComponents.count > 1 {
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path) {
                let info = try? NSDictionary(contentsOf: directory.appendingPathComponent("Info.plist"), error: ())
                let version = (info?["CFBundleShortVersionString"] as? String).flatMap(ReleaseVersion.init)
                let index = directory.appending(path: developmentFolder).appending(path: "index.json")
                guard FileManager.default.fileExists(atPath: index.path) else {
                    return production(appVersion: version)
                }
                return Self(index: index, appVersion: version)
            }
            directory.deleteLastPathComponent()
        }
        return nil
    }

    static func reportURL(for id: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "github.com"
        components.path = "/\(repository)/issues/new"
        components.queryItems = [
            URLQueryItem(name: "template", value: "report.yml"),
            URLQueryItem(name: "package", value: id),
            URLQueryItem(name: "title", value: "Report: \(id)")
        ]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    static func releaseAssetURL(_ string: String) -> URL? {
        guard string.hasPrefix(releaseDownloads) else { return nil }
        let parts = string.dropFirst(releaseDownloads.count).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy(isAssetName) else { return nil }
        return URL(string: string)
    }

    private static func isAssetName(_ name: Substring) -> Bool {
        name.utf8.first.map(isAlphanumeric) == true
            && name.utf8.allSatisfy { isAlphanumeric($0) || "-_.".utf8.contains($0) }
    }

    private static func isAlphanumeric(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0") ... UInt8(ascii: "9"),
             UInt8(ascii: "A") ... UInt8(ascii: "Z"),
             UInt8(ascii: "a") ... UInt8(ascii: "z"): true
        default: false
        }
    }

    func catalog() async throws -> Fetch {
        if index.isFileURL {
            return Fetch(index: try CatalogCodec.decodeIndex(try Self.read(index, limit: CatalogLimits.indexBytes)))
        }
        let cached = cache.flatMap(readCache)
        do {
            return try await download(revalidating: cached)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard let cached else { throw error }
            let saved = cached.savedAt.formatted(date: .abbreviated, time: .shortened)
            return Fetch(
                index: cached.index,
                stale: "\(error.localizedDescription) Showing the catalog saved \(saved)."
            )
        }
    }

    func payload(for package: CatalogPackage) async throws -> ShellStylePayload {
        let asset = index.isFileURL
            ? URL(string: package.asset.url, relativeTo: index)?.absoluteURL
            : Self.releaseAssetURL(package.asset.url)
        guard let asset else { throw ShellStyleInstaller.Failure("\(package.title) has no download") }
        guard package.asset.size <= CatalogLimits.encodedPackageBytes else { throw Self.tooLarge }
        let verified = try CatalogVerification.verify(
            try await fetch(asset, limit: package.asset.size),
            against: package
        )
        let payload = ShellStylePayload(
            name: verified.name,
            source: "catalog:\(package.id)",
            files: verified.files.map { ShellStyleFile(path: $0.path, data: $0.data, executable: $0.executable) }
        )
        guard try Set(ShellPackagePrograms.validate(payload, kind: package.kind)) == Set(package.capabilities.programs)
        else { throw ShellStyleInstaller.Failure("\(package.title)'s files don't match the programs the catalog lists")
        }
        return payload
    }

    private static var tooLarge: ShellStyleInstaller.Failure {
        ShellStyleInstaller.Failure("The download is larger than the catalog allows.")
    }

    private func download(revalidating cached: Cached?) async throws -> Fetch {
        var request = URLRequest(url: index)
        if let etag = cached?.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        let http = response as? HTTPURLResponse
        if http?.statusCode == 304, let cached { return Fetch(index: cached.index) }
        try Self.check(http?.statusCode)
        let body = try Self.read(file, limit: CatalogLimits.indexBytes)
        let decoded = try validated(body)
        if let cache {
            let entry = CachedIndex(etag: http?.value(forHTTPHeaderField: "ETag"), savedAt: Date(), body: body)
            do {
                try SettingsFileAccess.replacePrivately(JSONEncoder().encode(entry), at: cache)
            } catch {
                Log.shell.error("Community couldn't save its catalog cache: \(error.localizedDescription)")
            }
        }
        return Fetch(index: decoded)
    }

    private func validated(_ body: Data) throws -> CatalogIndex {
        let decoded = try CatalogCodec.decodeIndex(body)
        for package in decoded.packages where Self.releaseAssetURL(package.asset.url) == nil {
            throw ShellStyleInstaller.Failure("The catalog lists a download outside \(Self.repository)'s releases.")
        }
        return decoded
    }

    private func readCache(_ url: URL) -> Cached? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let entry = try JSONDecoder().decode(
                CachedIndex.self, from: Self.read(url, limit: CatalogLimits.indexBytes * 2)
            )
            return Cached(etag: entry.etag, savedAt: entry.savedAt, index: try validated(entry.body))
        } catch {
            Log.shell.error("Community ignored its catalog cache: \(error.localizedDescription)")
            return nil
        }
    }

    private func fetch(_ url: URL, limit: Int) async throws -> Data {
        if url.isFileURL { return try Self.read(url, limit: limit) }
        let (file, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.check((response as? HTTPURLResponse)?.statusCode)
        return try Self.read(file, limit: limit)
    }

    private static func check(_ status: Int?) throws {
        guard let status else { return }
        guard status != 403, status != 429 else {
            throw ShellStyleInstaller.Failure("GitHub is limiting downloads. Try again later.")
        }
        guard (200 ... 299).contains(status) else {
            throw ShellStyleInstaller.Failure("The download failed with HTTP status \(status).")
        }
    }

    private static func read(_ file: URL, limit: Int) throws -> Data {
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else {
            throw tooLarge
        }
        return try Data(contentsOf: file)
    }
}
