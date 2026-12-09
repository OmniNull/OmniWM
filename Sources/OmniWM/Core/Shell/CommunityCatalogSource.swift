// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct CommunityCatalogSource: Sendable {
    static let developmentFolder = ".build/community-catalog"
    static let current = checkout()

    let index: URL
    var session: URLSession = .shared
    var appVersion: ReleaseVersion?

    var id: String {
        index.absoluteString
    }

    static func checkout(executable: URL? = Bundle.main.executableURL) -> Self? {
        guard let executable, executable.standardizedFileURL.path.contains("/.build/") else { return nil }
        var directory = executable.standardizedFileURL.deletingLastPathComponent()
        while directory.pathComponents.count > 1 {
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path) {
                let info = NSDictionary(contentsOf: directory.appendingPathComponent("Info.plist"))
                return Self(
                    index: directory.appending(path: developmentFolder).appending(path: "index.json"),
                    appVersion: (info?["CFBundleShortVersionString"] as? String).flatMap(ReleaseVersion.init)
                )
            }
            directory.deleteLastPathComponent()
        }
        return nil
    }

    func catalog() async throws -> CatalogIndex {
        try CatalogCodec.decodeIndex(try await fetch(index, limit: CatalogLimits.indexBytes))
    }

    func payload(for package: CatalogPackage) async throws -> ShellStylePayload {
        guard let asset = URL(string: package.asset.url, relativeTo: index)?.absoluteURL else {
            throw ShellStyleInstaller.Failure("\(package.title) has no download")
        }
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

    private func fetch(_ url: URL, limit: Int) async throws -> Data {
        if url.isFileURL { return try Self.read(url, limit: limit) }
        let (file, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: file) }
        if let status = (response as? HTTPURLResponse)?.statusCode {
            guard status != 403, status != 429 else {
                throw ShellStyleInstaller.Failure("GitHub is limiting downloads. Try again later.")
            }
            guard (200 ... 299).contains(status) else {
                throw ShellStyleInstaller.Failure("The download failed with HTTP status \(status).")
            }
        }
        return try Self.read(file, limit: limit)
    }

    private static func read(_ file: URL, limit: Int) throws -> Data {
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else {
            throw tooLarge
        }
        return try Data(contentsOf: file)
    }
}
