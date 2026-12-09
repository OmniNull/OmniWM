// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
import OmniWMMetadata

struct CatalogBuilder {
    static let removedFile = "removed.luau"

    let generatedAt: Date
    var token: String?
    var programsFloor: String?

    func build(sourcesFile: URL, output: URL) async throws -> CatalogIndex {
        let sourceJSON = try readLiteral(sourcesFile)
        let specs = try JSONDecoder().decode([CatalogSourceSpec].self, from: sourceJSON)
        let removed = try removals(nextTo: sourcesFile)
        let removedIDs = Set(removed.map(\.id))
        let writer = try CatalogOutput(folder: output)
        var packages: [CatalogPackage] = []
        var skipped: [CatalogSkip] = []
        var ids: Set<String> = []
        for spec in specs {
            let source = try await spec.load(generatedAt: generatedAt, token: token)
            let candidates = CatalogCandidate.discover(in: source)
            if candidates.isEmpty {
                skipped.append(CatalogSkip(
                    source: source.label,
                    reason: "No style, widget, app or palette manifest found"
                ))
            }
            for candidate in candidates where !removedIDs.contains(candidate.identity(in: source)) {
                let built: CatalogCandidate.Built
                do {
                    built = try await candidate.build(from: source, programsFloor: programsFloor)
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
        let index = CatalogIndex(generatedAt: generatedAt, packages: packages, removed: removed, skipped: skipped)
        try writer.writeIndex(index)
        return index
    }

    private func removals(nextTo sourcesFile: URL) throws -> [CatalogRemoval] {
        let file = sourcesFile.deletingLastPathComponent().appending(path: Self.removedFile)
        let document: Data
        do {
            document = try readLiteral(file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return []
        }
        let decoder = JSONDecoder()
        if let empty = try? decoder.decode([String: String].self, from: document), empty.isEmpty { return [] }
        let entries = try decoder.decode([CatalogRemoval].self, from: document)
        var seen: Set<String> = []
        for entry in entries {
            guard !entry.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !entry.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  seen.insert(entry.id).inserted
            else { throw CatalogToolFailure("\(file.lastPathComponent) requires unique ids and nonempty reasons") }
        }
        return entries
    }

    private func readLiteral(_ file: URL) throws -> Data {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard data.count <= CatalogLimits.luauSourceBytes else {
            throw CatalogToolFailure("\(file.lastPathComponent) exceeds the Luau source limit")
        }
        return try LuauLiteralMetadata.json(data, filename: file.path)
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
