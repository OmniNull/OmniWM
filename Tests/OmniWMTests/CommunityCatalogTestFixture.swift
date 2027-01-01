// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import XCTest

extension CommunityCatalogTests {
    func context() async throws -> Context {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CommunityCatalogTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try FileManager.default.createDirectory(at: shell, withIntermediateDirectories: true)
        let configuration = ShellConfigurationCoordinator(shellDirectory: shell)
        let storage = SettingsFilePersistence(directory: root, startWatching: false, deferSaves: false)
        let settings = SettingsStore(persistence: storage, runtimeState: RuntimeStateStore(directory: root))
        configuration.commitNetworkDecisions = { try settings.commitPackageNetworkDecisions($0) }
        try await configuration.ensureLoaded()
        let catalog = root.appendingPathComponent("catalog", isDirectory: true)
        try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: true)
        return Context(
            root: root, shell: shell, catalog: catalog, configuration: configuration,
            service: CommunityCatalogService()
        )
    }

    func writeIndex(
        _ packages: [CatalogPackage], removed: [CatalogRemoval] = [], in context: Context
    ) throws {
        try CatalogCodec.encode(CatalogIndex(generatedAt: reference, packages: packages, removed: removed))
            .write(to: context.index)
    }

    func load(
        _ packages: [CatalogPackage], removed: [CatalogRemoval] = [], in context: Context,
        flexRecipes: FlexRecipeStore? = nil
    ) async throws -> CommunityCatalog {
        try writeIndex(packages, removed: removed, in: context)
        let catalog = CommunityCatalog(
            configuration: context.configuration,
            source: CommunityCatalogSource(index: context.index),
            service: context.service, officialSource: nil, flexRecipes: flexRecipes
        )
        await catalog.load()
        XCTAssertNil(catalog.problem)
        return catalog
    }

    func publishWidget(
        _ version: String, in context: Context, capabilities: CatalogCapabilities = .init(),
        api: Int = CatalogPackage.defaultAPI, minOmniWM: String? = nil
    ) throws -> CatalogPackage {
        try publish(
            id: widgetID, kind: .widget, name: widget, version: version,
            files: widgetFiles(version: version, network: capabilities.network),
            in: context, capabilities: capabilities, api: api, minOmniWM: minOmniWM
        )
    }

    func publish(
        id: String? = nil, kind: CatalogKind, name: String, version: String, files: [CatalogPayloadFile],
        in context: Context,
        description: String? = nil, author: String? = nil, tags: [String] = [], stars: Int = 0,
        listed: Date = Date(timeIntervalSinceReferenceDate: 0), published: Date? = nil,
        capabilities: CatalogCapabilities = .init(), api: Int = CatalogPackage.defaultAPI, minOmniWM: String? = nil,
        repository: CatalogRepository? = nil, previews: [URL] = [], icon: String? = nil, sponsor: String? = nil
    ) throws -> CatalogPackage {
        let id = id ?? "omniwm-tests/\(name)"
        let data = try CatalogCodec.encode(CatalogPayload(
            id: id,
            kind: kind,
            name: name,
            version: version,
            files: files
        ))
        let asset = "packages/\(CatalogVerification.sha256(Data(id.utf8)))-\(version).json"
        let url = context.catalog.appendingPathComponent(asset)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return CatalogPackage(
            id: id, kind: kind, name: name, version: version, description: description, tags: tags, author: author,
            license: "MIT", repository: repository ?? CatalogRepository(id: 0, fullName: id), minOmniWM: minOmniWM,
            api: api,
            stars: stars,
            firstListedAt: listed, lastPublishedAt: published, capabilities: capabilities, previews: previews,
            icon: icon, sponsor: sponsor,
            files: files.map {
                CatalogFile(path: $0.path, size: $0.data.count, sha256: CatalogVerification.sha256($0.data))
            },
            asset: CatalogAsset(url: asset, size: data.count, sha256: CatalogVerification.sha256(data))
        )
    }

    func catalogPayload(_ package: CatalogPackage, in context: Context) throws -> ShellStylePayload {
        let asset = try XCTUnwrap(URL(string: package.asset.url, relativeTo: context.catalog))
        let payload = try CatalogVerification.verify(Data(contentsOf: asset), against: package)
        return ShellStylePayload(
            name: payload.name, source: "catalog:\(package.id)",
            files: payload.files.map { ShellStyleFile(path: $0.path, data: $0.data, executable: $0.executable) }
        )
    }

    func widgetFiles(version: String, network: [String] = []) -> [CatalogPayloadFile] {
        let hosts = network.map { "\"\($0)\"" }.joined(separator: ", ")
        let capabilities = network.isEmpty ? "" : ", capabilities = { network = { \(hosts) } }"
        return [
            CatalogPayloadFile(path: ShellComponentCatalog.manifestName, data: Data("""
            return { title = "Clock", views = { "bar" }, version = "\(version)", license = "MIT"\(capabilities) }
            """.utf8)),
            CatalogPayloadFile(path: ShellComponentCatalog.sourceName, data: Data("""
            return { views = { bar = function(ctx) return ui.text{ text = "\(version)" } end } }
            """.utf8))
        ]
    }

    func styleFiles(version: String) -> [CatalogPayloadFile] {
        [
            CatalogPayloadFile(path: ShellStyleManifest.fileName, data: Data("""
            return {
                format = \(ShellStyleManifest.format), name = "\(style)", version = "\(version)",
                api = \(ShellStyleManifest.api), title = "Catalog Test", summary = "A test style.", license = "MIT",
            }
            """.utf8)),
            CatalogPayloadFile(path: "shell.luau", data: Data("return {}".utf8))
        ]
    }

    func paletteFile(color: String) -> CatalogPayloadFile {
        CatalogPayloadFile(path: CatalogPalette.sourceName, data: Data("""
        return { light = { accent = "\(color)" }, dark = { accent = "\(color)" } }
        """.utf8))
    }

    func widgetFolder(_ context: Context) -> URL {
        context.shell.appendingPathComponent(ShellStyleInstaller.widgetsFolder, isDirectory: true)
            .appendingPathComponent(widget, isDirectory: true)
    }

    func place(_ widget: String?, in context: Context) async throws {
        let trailing = widget.map { "\"\($0)\"" } ?? ""
        try Data("""
        return { profiles = { default = { trailing = { \(trailing) } } } }
        """.utf8).write(to: context.shell.appendingPathComponent("shell.luau"))
        try await context.configuration.refresh()
    }
}

extension CommunityCatalog {
    @discardableResult
    func installConfirmed(_ listing: CommunityListing) async -> Outcome? {
        guard let review = await requestReview([listing]) else { return nil }
        return await install(review, approved: [listing.id])[listing.id]
    }
}

extension CommunityCatalog {
    @discardableResult
    func takeOrNote(_ listing: CommunityListing) async -> Removal? {
        guard let thing = thing(listing) else {
            notice = "\(listing.name) isn't installed from here"
            return nil
        }
        do { return try await take(thing) } catch {
            notice = Self.message(for: error)
            return nil
        }
    }
}
