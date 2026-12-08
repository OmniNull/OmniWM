// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct CatalogCandidate {
    struct Built {
        let package: CatalogPackage
        let data: Data
    }

    let kind: CatalogKind
    let prefix: String

    static func discover(in source: CatalogSource) -> [Self] {
        let paths = Set(source.files.map(\.path))
        if paths.contains(CatalogManifest.styleFile) { return [Self(kind: .style, prefix: "")] }
        if paths.contains(CatalogManifest.widgetFile) { return [Self(kind: .widget, prefix: "")] }

        let rootCollection = source.collection
        return paths.sorted().compactMap { path in
            let components = path.split(separator: "/")
            guard components.count == (rootCollection == nil ? 3 : 2) else { return nil }
            let collection = rootCollection ?? String(components[0])
            switch (collection, components.last.map(String.init)) {
            case ("styles", CatalogManifest.styleFile):
                return Self(kind: .style, prefix: components.dropLast().joined(separator: "/") + "/")
            case ("widgets", CatalogManifest.widgetFile):
                return Self(kind: .widget, prefix: components.dropLast().joined(separator: "/") + "/")
            default:
                return nil
            }
        }
    }

    func build(from source: CatalogSource) async throws -> Built {
        let files = try selectedFiles(in: source)
        let manifestPath = kind == .style ? CatalogManifest.styleFile : CatalogManifest.widgetFile
        guard let manifestFile = files[manifestPath] else { throw CatalogToolFailure("Missing \(manifestPath)") }
        if kind == .widget, files[CatalogManifest.widgetCode] == nil {
            throw CatalogToolFailure("Missing \(CatalogManifest.widgetCode)")
        }
        let manifestBytes = try await manifestFile.read(limit: CatalogLimits.luauSourceBytes)
        let document = try CatalogManifest.literal(manifestFile, data: manifestBytes)
        let markers = try JSONDecoder().decode(CatalogManifest.Markers.self, from: document)
        if markers.provider { throw CatalogToolFailure("Provider declaration in \(manifestPath)") }
        if kind == .widget, markers.window { throw CatalogToolFailure("Apps are outside this catalog") }

        let manifest = try CatalogManifest.decode(document, path: manifestPath)
        let name = try installName(manifest: manifest, source: source)
        let metadata = try manifest.validate(kind: kind, name: name)
        let previews = try previewURLs(manifest.previews?.values ?? [], from: files)
        let content = try await contentFiles(files, manifestPath: manifestPath, manifestBytes: manifestBytes)
        let payload = CatalogPayload(
            id: identity(in: source),
            kind: kind,
            name: name,
            version: metadata.version,
            files: content
        )
        try CatalogVerification.validate(payload)
        let data = try CatalogCodec.encode(payload)
        let package = listing(for: payload, data: data, details: Details(
            source: source, manifest: manifest, metadata: metadata, previews: previews
        ))
        return Built(package: package, data: data)
    }

    private func selectedFiles(in source: CatalogSource) throws -> [String: CatalogSourceFile] {
        var files: [String: CatalogSourceFile] = [:]
        var remaining = CatalogLimits.decodedPackageBytes
        for file in source.files where file.path.hasPrefix(prefix) {
            let relative = String(file.path.dropFirst(prefix.count))
            guard file.kind == .regular else {
                throw CatalogToolFailure("\(relative) is a symlink, executable or other unsupported file")
            }
            guard CatalogVerification.isRelativePath(relative), files[relative] == nil else {
                throw CatalogToolFailure("Invalid or duplicate path \(relative)")
            }
            guard files.count < CatalogLimits.filesPerPackage, file.size >= 0, file.size <= remaining else {
                throw CatalogToolFailure("Package exceeds the file count or decoded size limit")
            }
            if relative.lowercased().hasSuffix(".luau"), file.size > CatalogLimits.luauSourceBytes {
                throw CatalogToolFailure("\(relative) exceeds the Luau source limit")
            }
            files[relative] = file
            remaining -= file.size
        }
        return files
    }

    private func installName(manifest: CatalogManifest, source: CatalogSource) throws -> String {
        let folderName = prefix.split(separator: "/").last.map(String.init)
            ?? source.root.split(separator: "/").last.map(String.init)
            ?? (source.localID == nil ? nil : source.folder.lastPathComponent)
        let name = folderName ?? manifest.name ?? source.repository.fullName.split(separator: "/").last.map(String.init)
        guard let name, kind == .style ? CatalogManifest.isStyleName(name) : CatalogManifest.isName(name) else {
            throw CatalogToolFailure("Invalid install name")
        }
        return name
    }

    private func previewURLs(_ paths: [String], from files: [String: CatalogSourceFile]) throws -> [URL] {
        try paths.map { fileName in
            guard CatalogManifest.isName(fileName), let file = files["previews/\(fileName)"] else {
                throw CatalogToolFailure("Invalid or missing preview \(fileName)")
            }
            return file.url
        }
    }

    private func contentFiles(
        _ files: [String: CatalogSourceFile], manifestPath: String, manifestBytes: Data
    ) async throws -> [CatalogPayloadFile] {
        var content: [CatalogPayloadFile] = []
        content.reserveCapacity(files.count)
        for (path, file) in files.sorted(by: { $0.key < $1.key }) {
            if path.hasPrefix("previews/") { continue }
            let bytes: Data
            if path == manifestPath {
                bytes = manifestBytes
            } else {
                let limit = path.lowercased().hasSuffix(".luau") ? CatalogLimits.luauSourceBytes : CatalogLimits
                    .decodedPackageBytes
                bytes = try await file.read(limit: limit)
                try checkNestedManifest(path: path, file: file, bytes: bytes)
            }
            content.append(CatalogPayloadFile(path: path, data: bytes, executable: false))
        }
        return content
    }

    private func checkNestedManifest(path: String, file: CatalogSourceFile, bytes: Data) throws {
        let lower = path.lowercased()
        guard kind == .style, lower.hasPrefix("widgets/"),
              lower.hasSuffix("/\(CatalogManifest.widgetFile)") else { return }
        let document = try CatalogManifest.literal(file, data: bytes)
        if try JSONDecoder().decode(CatalogManifest.Markers.self, from: document).provider {
            throw CatalogToolFailure("Provider declaration in \(path)")
        }
    }

    private func identity(in source: CatalogSource) -> String {
        let child = String(prefix.dropLast())
        if let localID = source.localID { return child.isEmpty ? localID : "\(localID)/\(child)" }
        let path = packagePath(in: source)
        return path.isEmpty ? source.repository.fullName : "\(source.repository.fullName)/\(path)"
    }

    private func packagePath(in source: CatalogSource) -> String {
        [source.root, String(prefix.dropLast())].filter { !$0.isEmpty }.joined(separator: "/")
    }

    private struct Details {
        let source: CatalogSource
        let manifest: CatalogManifest
        let metadata: ValidatedManifest
        let previews: [URL]
    }

    private func listing(for payload: CatalogPayload, data: Data, details: Details) -> CatalogPackage {
        let asset = "packages/\(CatalogVerification.sha256(Data(payload.id.utf8)))-\(payload.version).json"
        let declared = details.manifest.capabilities
        return CatalogPackage(
            id: payload.id,
            kind: kind,
            name: payload.name,
            version: payload.version,
            title: details.manifest.title ?? payload.name,
            summary: details.manifest.summary ?? "",
            description: details.manifest.description,
            category: details.metadata.category,
            tags: details.manifest.tags?.values ?? [],
            author: details.manifest.author,
            license: details.metadata.license,
            repository: details.source.repository,
            path: packagePath(in: details.source),
            commit: details.source.commit,
            tree: details.source.tree,
            minOmniWM: details.manifest.minOmniWM,
            api: details.metadata.api,
            stars: details.source.stars,
            firstListedAt: details.source.date,
            lastPublishedAt: details.source.date,
            capabilities: CatalogCapabilities(
                network: declared?.network?.values ?? [],
                files: kind == .widget && declared?.files == true,
                clipboard: kind == .widget && declared?.clipboard == true
            ),
            previews: details.previews,
            files: payload.files.map {
                CatalogFile(path: $0.path, size: $0.data.count, sha256: CatalogVerification.sha256($0.data))
            },
            asset: CatalogAsset(url: asset, size: data.count, sha256: CatalogVerification.sha256(data))
        )
    }
}

extension CatalogSource {
    fileprivate var collection: String? {
        guard let name = root.split(separator: "/").last, name == "styles" || name == "widgets" else { return nil }
        return String(name)
    }
}
