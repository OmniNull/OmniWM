// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
import OmniWMMetadata

struct CatalogBuilder {
    let generatedAt: Date
    var token: String?

    func build(sourcesFile: URL, output: URL) async throws -> CatalogIndex {
        let sourceData = try Data(contentsOf: sourcesFile, options: .mappedIfSafe)
        guard sourceData.count <= CatalogLimits.luauSourceBytes else {
            throw CatalogToolFailure("Sources file exceeds the Luau source limit")
        }
        let sourceJSON = try LuauLiteralMetadata.json(sourceData, filename: sourcesFile.path)
        let specs = try JSONDecoder().decode([CatalogSourceSpec].self, from: sourceJSON)
        let writer = try CatalogOutput(folder: output)
        var packages: [CatalogPackage] = []
        var skipped: [CatalogSkip] = []
        var ids: Set<String> = []
        for spec in specs {
            let source = try await spec.load(generatedAt: generatedAt, token: token)
            let candidates = CatalogCandidate.discover(in: source)
            if candidates.isEmpty {
                skipped.append(CatalogSkip(source: source.label, reason: "No style or widget manifest found"))
            }
            for candidate in candidates {
                let built: CatalogCandidate.Built
                do {
                    built = try await candidate.build(from: source)
                } catch {
                    try Task.checkCancellation()
                    skipped.append(CatalogSkip(
                        source: source.label + candidate.prefix,
                        reason: error.localizedDescription
                    ))
                    continue
                }
                guard ids.insert(built.package.id).inserted else {
                    throw CatalogToolFailure("Duplicate package id \(built.package.id)")
                }
                try writer.writeAsset(built.data, for: built.package)
                packages.append(built.package)
            }
        }
        let index = CatalogIndex(generatedAt: generatedAt, packages: packages, skipped: skipped)
        try writer.writeIndex(index)
        return index
    }
}

extension CatalogSource {
    fileprivate var label: String {
        if let localID { return "\(localID)/" }
        return root.isEmpty ? "\(repository.fullName)/" : "\(repository.fullName)/\(root)/"
    }
}

private struct CatalogOutput {
    let folder: URL

    init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(
            at: folder.appending(path: "packages", directoryHint: .isDirectory),
            withIntermediateDirectories: true
        )
    }

    func writeAsset(_ data: Data, for package: CatalogPackage) throws {
        let destination = folder.appending(path: package.asset.url)
        try publish(data, to: destination)
        let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.size] as? NSNumber)?.intValue == data.count
        else { throw conflict(for: destination) }
        let stored = try Data(contentsOf: destination, options: .mappedIfSafe)
        guard stored == data else { throw conflict(for: destination) }
        _ = try CatalogVerification.verify(stored, against: package)
    }

    private func publish(_ data: Data, to destination: URL) throws {
        let files = FileManager.default
        if files.fileExists(atPath: destination.path) { return }
        let temporary = destination.deletingLastPathComponent().appending(path: ".\(UUID().uuidString)")
        defer { try? files.removeItem(at: temporary) }
        try data.write(to: temporary, options: .withoutOverwriting)
        do {
            try files.linkItem(at: temporary, to: destination)
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            return
        }
    }

    func writeIndex(_ index: CatalogIndex) throws {
        let data = try CatalogCodec.encode(index)
        try data.write(to: folder.appending(path: "index.json"), options: .atomic)
    }

    private func conflict(for destination: URL) -> CatalogToolFailure {
        CatalogToolFailure("Different bytes already exist at \(destination.path); publish a new version")
    }
}
