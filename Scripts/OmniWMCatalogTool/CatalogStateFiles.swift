// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

enum CatalogStateFiles {
    static let index = "index.json"
    static let ledger = "ledger.json"
    static let crawl = "crawl.json"
    static let publish = "publish.json"
    static let pending = "pending.json"

    static func read<T: Decodable>(_ type: T.Type, at file: URL) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: Data(contentsOf: file))
    }

    static func optional<T: Decodable>(_ type: T.Type, at file: URL) throws -> T? {
        do {
            return try read(type, at: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    static func write(_ value: some Encodable, to file: URL) throws {
        try encode(value).write(to: file, options: .atomic)
    }

    static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }
}

struct CatalogPrevious {
    let index: CatalogIndex
    let ledger: CatalogLedger
    let crawl: CatalogCrawl?
    let pending: CatalogPublication?

    init(folder: URL, generatedAt: Date) throws {
        do {
            index = try CatalogCodec.decodeIndex(Data(contentsOf: folder.appending(path: CatalogStateFiles.index)))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            index = CatalogIndex(generatedAt: generatedAt, packages: [])
        }
        var savedLedger = try CatalogStateFiles.optional(
            CatalogLedger.self,
            at: folder.appending(path: CatalogStateFiles.ledger)
        )
            ?? CatalogLedger()
        _ = savedLedger.recordListings(in: index)
        ledger = savedLedger
        crawl = try CatalogStateFiles.optional(CatalogCrawl.self, at: folder.appending(path: CatalogStateFiles.crawl))
        pending = try CatalogStateFiles.optional(
            CatalogPublication.self, at: folder.appending(path: CatalogStateFiles.pending)
        )
        guard ledger.format == 1, pending?.format ?? 1 == 1 else {
            throw CatalogToolFailure("Unknown catalog publisher state format")
        }
    }
}

struct CatalogDiscoveryOutput {
    let folder: URL

    init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func asset(_ data: Data, release: CatalogRelease, package: CatalogPackage) throws {
        _ = try CatalogVerification.verify(data, against: package)
        let assets = folder.appending(path: "assets", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let destination = assets.appending(path: release.file)
        try data.write(to: destination, options: .atomic)
    }

    func write(
        index: CatalogIndex, ledger: CatalogLedger, crawl: CatalogCrawl?,
        publication: CatalogPublication, note: String? = nil, additionalSkips: [CatalogSkip] = []
    ) throws {
        try CatalogCodec.encode(index).write(to: folder.appending(path: CatalogStateFiles.index), options: .atomic)
        try CatalogStateFiles.write(ledger, to: folder.appending(path: CatalogStateFiles.ledger))
        if let crawl { try CatalogStateFiles.write(crawl, to: folder.appending(path: CatalogStateFiles.crawl)) }
        try CatalogStateFiles.write(publication, to: folder.appending(path: CatalogStateFiles.publish))
        let lines = (index.skipped + additionalSkips)
            .map { "- \(Self.markdown($0.source)): \(Self.markdown($0.reason))" }
        let sponsors = Set(index.packages.compactMap(\.sponsor)).union(index.styleSponsors.values)
        var summary = [
            "# Community catalog",
            "",
            "\(index.packages.count) listed, \(publication.releases.count) release plans. " +
                "Makers with a Sponsors page: \(sponsors.count)."
        ]
        if let note { summary += ["", Self.markdown(note)] }
        if !lines.isEmpty { summary += ["", "## Skipped", ""] + lines }
        try Data((summary.joined(separator: "\n") + "\n").utf8)
            .write(to: folder.appending(path: "summary.md"), options: .atomic)
    }

    private static func markdown(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}
