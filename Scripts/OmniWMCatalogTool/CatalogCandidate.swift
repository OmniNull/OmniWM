// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
import OmniWMMetadata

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
        if paths.contains(CatalogManifest.paletteManifest) {
            return [Self(kind: paths.contains(CatalogManifest.flexEntry) ? .flex : .palette, prefix: "")]
        }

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
            case ("apps", CatalogManifest.widgetFile):
                return Self(kind: .app, prefix: components.dropLast().joined(separator: "/") + "/")
            case ("palettes", CatalogManifest.paletteManifest):
                return Self(kind: .palette, prefix: components.dropLast().joined(separator: "/") + "/")
            case ("flex", CatalogManifest.paletteManifest):
                return Self(kind: .flex, prefix: components.dropLast().joined(separator: "/") + "/")
            default:
                return nil
            }
        }
    }

    func build(
        from source: CatalogSource,
        programsFloor: String? = nil,
        publicCatalog: Bool = false
    ) async throws -> Built {
        let files = try selectedFiles(in: source, publicCatalog: publicCatalog)
        let manifestPath = switch kind {
        case .style: CatalogManifest.styleFile
        case .widget,
             .app: CatalogManifest.widgetFile
        case .palette,
             .flex: CatalogManifest.paletteManifest
        }
        guard let manifestFile = files[manifestPath] else { throw CatalogToolFailure("Missing \(manifestPath)") }
        let manifestBytes = try await manifestFile.read(limit: CatalogLimits.luauSourceBytes)
        let document = try CatalogManifest.literal(manifestFile, data: manifestBytes)
        let markers = try JSONDecoder().decode(CatalogManifest.Markers.self, from: document)
        if kind == .widget, markers.window {
            guard prefix.isEmpty else { throw CatalogToolFailure("An app belongs in apps/<id>/, not widgets/") }
            return try await Self(kind: .app, prefix: prefix).build(
                from: source, programsFloor: programsFloor, publicCatalog: publicCatalog
            )
        }
        if kind == .app, !markers.window { throw CatalogToolFailure("An app requires a window") }
        if let requiredEntry, files[requiredEntry] == nil { throw CatalogToolFailure("Missing \(requiredEntry)") }

        let manifest = try CatalogManifest.decode(document, path: manifestPath, kind: kind)
        let name = try installName(manifest: manifest, source: source)
        let metadata = try manifest.validate(kind: kind, name: name)
        if publicCatalog { try CatalogLicense.validate(metadata.license) }
        let previews = try await previewURLs(manifest.previews?.values ?? [], from: files)
        let content = try await contentFiles(
            files, manifestPath: manifestPath, manifestBytes: manifestBytes, checkCompilation: publicCatalog
        )
        let programs = try programs(in: content.files)
        let floor = try programs.isEmpty ? manifest.minOmniWM : Self.floor(manifest.minOmniWM, programsFloor)
        let payload = CatalogPayload(
            id: identity(in: source),
            kind: kind,
            name: name,
            version: metadata.version,
            files: content.files
        )
        try CatalogVerification.validate(payload, programs: Set(programs.map(\.path)))
        let data = try CatalogCodec.encode(payload)
        let package = listing(for: payload, data: data, details: Details(
            source: source, manifest: manifest, metadata: metadata, previews: previews,
            nestedHosts: content.nestedHosts,
            programs: programs, minOmniWM: floor
        ))
        return Built(package: package, data: data)
    }

    private var requiredEntry: String? {
        switch kind {
        case .widget: CatalogManifest.widgetCode
        case .app: CatalogManifest.appCode
        case .palette: CatalogPalette.sourceName
        case .flex: CatalogManifest.flexEntry
        case .style: nil
        }
    }

    private func installName(manifest: CatalogManifest, source: CatalogSource) throws -> String {
        let folderName = prefix.split(separator: "/").last.map(String.init)
            ?? source.root.split(separator: "/").last.map(String.init)
        let name: String?
        if kind == .palette || kind == .flex {
            name = folderName ?? manifest.name
        } else {
            let localFolder = source.localID == nil ? nil : source.folder.lastPathComponent
            name = folderName ?? localFolder ?? manifest.name ?? source.repository.fullName.split(separator: "/").last
                .map(String.init)
        }
        guard let name, kind == .style ? CatalogManifest.isStyleName(name) : CatalogManifest.isName(name) else {
            throw CatalogToolFailure("Invalid install name")
        }
        return name
    }

    private func previewURLs(_ paths: [String], from files: [String: CatalogSourceFile]) async throws -> [URL] {
        var urls: [URL] = []
        var hasBlock = false
        for fileName in paths {
            let block = try CatalogBlockPicture.named(fileName)
            if block != nil, hasBlock {
                throw CatalogToolFailure("List only one block picture in previews. Choose small, medium or large.")
            }
            guard CatalogManifest.isName(fileName), let file = files["previews/\(fileName)"] else {
                throw CatalogToolFailure("Invalid or missing preview \(fileName)")
            }
            if let block {
                try await block.validate(file)
                hasBlock = true
            }
            urls.append(file.url)
        }
        return urls
    }

    private func contentFiles(
        _ files: [String: CatalogSourceFile], manifestPath: String, manifestBytes: Data, checkCompilation: Bool
    ) async throws -> (files: [CatalogPayloadFile], nestedHosts: Set<String>) {
        var content: [CatalogPayloadFile] = []
        var nestedHosts: Set<String> = []
        let decoder = JSONDecoder()
        content.reserveCapacity(files.count)
        for (path, file) in files.sorted(by: { $0.key < $1.key }) {
            if path.hasPrefix("previews/") { continue }
            let isLuau = path.lowercased().hasSuffix(".luau")
            let limit = isLuau ? CatalogLimits.luauSourceBytes : CatalogLimits.decodedPackageBytes
            let bytes = if path == manifestPath { manifestBytes } else { try await file.read(limit: limit) }
            if checkCompilation, isLuau { try LuauLiteralMetadata.checkCompilation(bytes, filename: path) }
            if path != manifestPath {
                nestedHosts.formUnion(try checkContents(path: path, file: file, bytes: bytes, decoder: decoder))
            }
            content.append(CatalogPayloadFile(path: path, data: bytes, executable: file.kind == .executable))
        }
        return (content, nestedHosts)
    }

    private func checkContents(
        path: String, file: CatalogSourceFile, bytes: Data, decoder: JSONDecoder
    ) throws -> [String] {
        if kind == .palette, path == CatalogPalette.sourceName {
            let document = try CatalogManifest.literal(file, data: bytes)
            do {
                _ = try decoder.decode(CatalogPalette.self, from: document)
            } catch {
                throw CatalogToolFailure("\(path): \(error)")
            }
            return []
        }
        guard kind == .style || kind == .app else { return [] }
        if kind == .style, path == CatalogManifest.styleSettingsFile {
            guard let document = try? CatalogManifest.literal(file, data: bytes) else { return [] }
            return try decoder.decode(CatalogManifest.StyleSettings.self, from: document).instanceHosts
        }
        let lower = path.lowercased()
        guard lower.hasPrefix("widgets/") else { return [] }
        if lower.hasSuffix("/\(CatalogManifest.widgetFile)") {
            let document = try CatalogManifest.literal(file, data: bytes)
            let declaration = try decoder.decode(CatalogManifest.NetworkDeclaration.self, from: document)
            return declaration.capabilities?.network?.values ?? []
        }
        if kind == .style, path.hasSuffix("/\(CatalogManifest.rootWidgetSettingsFile)"),
           path.split(separator: "/").count == 3
        {
            let document = try CatalogManifest.literal(file, data: bytes)
            return try decoder.decode(CatalogManifest.NetworkDeclaration.self, from: document).hosts
        }
        return []
    }

    private func programs(in files: [CatalogPayloadFile]) throws -> [CatalogProgram] {
        let byPath = Dictionary(files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var declarations: [CatalogPrograms.Declaration] = []
        for folder in CatalogPrograms.componentFolders(in: byPath.keys, kind: kind) {
            let path = folder.isEmpty ? CatalogPrograms.manifestName : "\(folder)/\(CatalogPrograms.manifestName)"
            guard let manifest = byPath[path] else { continue }
            guard let argv = try CatalogManifest.provider(in: manifest.data, path: path) else { continue }
            declarations.append(.init(folder: folder, argv: argv))
        }
        return try CatalogPrograms.validate(declarations, files: files.map {
            CatalogPrograms.File(path: $0.path, data: $0.data, executable: $0.executable)
        })
    }

    private static func floor(_ declared: String?, _ programsFloor: String?) throws -> String {
        guard let programsFloor else {
            throw CatalogToolFailure("Packages with programs are listed once an OmniWM release supports them")
        }
        guard let declared, CatalogManifest.versionOrder(declared, programsFloor) == .orderedDescending else {
            return programsFloor
        }
        return declared
    }

    func identity(in source: CatalogSource) -> String {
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
        let nestedHosts: Set<String>
        let programs: [CatalogProgram]
        let minOmniWM: String?
    }

    private func listing(for payload: CatalogPayload, data: Data, details: Details) -> CatalogPackage {
        let asset = "packages/\(CatalogVerification.sha256(Data(payload.id.utf8)))-\(payload.version).json"
        let declared = details.manifest.capabilities
        let hosts = declared?.network?.values ?? []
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
            minOmniWM: details.minOmniWM,
            api: details.metadata.api,
            stars: details.source.stars,
            firstListedAt: details.source.date,
            lastPublishedAt: details.source.date,
            capabilities: CatalogCapabilities(
                network: kind == .style || kind == .app ? details.nestedHosts.union(hosts).sorted() : hosts,
                files: (kind == .widget || kind == .app) && declared?.files == true,
                clipboard: (kind == .widget || kind == .app) && declared?.clipboard == true,
                programs: details.programs
            ),
            previews: details.previews,
            icon: details.manifest.icon,
            files: payload.files.map {
                CatalogFile(path: $0.path, size: $0.data.count, sha256: CatalogVerification.sha256($0.data))
            },
            asset: CatalogAsset(url: asset, size: data.count, sha256: CatalogVerification.sha256(data))
        )
    }
}

extension CatalogCandidate {
    private func selectedFiles(in source: CatalogSource, publicCatalog: Bool) throws -> [String: CatalogSourceFile] {
        var selected = SelectedFiles(checkLicenses: publicCatalog || kind == .flex)
        for file in source.files where file.path.hasPrefix(prefix) {
            let relative = String(file.path.dropFirst(prefix.count))
            if kind == .flex, file.kind == .regular, !CatalogVerification.isFlexPath(relative) { continue }
            try selected.insert(file, as: relative)
        }
        if publicCatalog, !CatalogVerification.licenseFileNames.contains(where: { selected.files[$0] != nil }),
           let inherited = CatalogVerification.licenseFileNames.lazy
               .compactMap({ name in source.files.first { $0.path == name } }).first
        {
            try selected.insert(inherited, as: "LICENSE")
        }
        return selected.files
    }

    private struct SelectedFiles {
        let checkLicenses: Bool
        private(set) var files: [String: CatalogSourceFile] = [:]
        private var remaining = CatalogLimits.decodedPackageBytes

        init(checkLicenses: Bool) {
            self.checkLicenses = checkLicenses
        }

        mutating func insert(_ file: CatalogSourceFile, as relative: String) throws {
            guard file.kind != .unsupported else {
                throw CatalogToolFailure(
                    "\(relative) is a symlink, a setuid or setgid file, or another unsupported file"
                )
            }
            if checkLicenses, CatalogVerification.licenseFileNames.contains(relative), file.kind != .regular {
                throw CatalogToolFailure("\(relative) must be a non-executable licence file")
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
    }
}

extension CatalogSource {
    fileprivate var collection: String? {
        guard let name = root.split(separator: "/").last,
              ["styles", "widgets", "palettes", "apps", "flex"].contains(name) else { return nil }
        return String(name)
    }
}
