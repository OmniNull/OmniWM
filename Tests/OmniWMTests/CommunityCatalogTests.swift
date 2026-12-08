// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import XCTest

@MainActor
final class CommunityCatalogTests: XCTestCase {
    private struct Context {
        let shell: URL
        let catalog: URL
        let configuration: ShellConfigurationCoordinator
    }

    private struct Entry {
        let name: String
        let stars: Int
        let listed: TimeInterval
        let published: TimeInterval
        let description: String
        let author: String
        let tag: String
    }

    private let widget = "catalog-test-clock"
    private let widgetID = "omniwm-tests/catalog-test-clock"
    private let firstVersion = "1.0.0"
    private let secondVersion = "1.1.0"
    private let reference = Date(timeIntervalSinceReferenceDate: 0)
    private let style = "catalog-test-style"

    func testSearchMatchesDescriptionsPublishersAndTagsAndEachSortUsesItsOwnKey() async throws {
        let context = try await context()
        let entries = [
            Entry(name: "alpha", stars: 3, listed: 2, published: 1, description: "amber", author: "ash", tag: "ant"),
            Entry(name: "beta", stars: 1, listed: 3, published: 3, description: "birch", author: "bay", tag: "bee"),
            Entry(name: "gamma", stars: 2, listed: 1, published: 2, description: "cedar", author: "cove", tag: "cat")
        ]
        let packages = try entries.map { entry in
            try publish(
                id: "omniwm-tests/\(entry.name)", kind: .widget, name: entry.name, version: firstVersion,
                files: widgetFiles(version: firstVersion), in: context, description: entry.description,
                author: entry.author, tags: [entry.tag], stars: entry.stars,
                listed: Date(timeIntervalSinceReferenceDate: entry.listed),
                published: Date(timeIntervalSinceReferenceDate: entry.published)
            )
        }
        let catalog = try await load(packages, in: context)

        let orders: [(CommunityCatalog.Sort, [Entry])] = [
            (.stars, entries.sorted { $0.stars > $1.stars }),
            (.newest, entries.sorted { $0.listed > $1.listed }),
            (.oldest, entries.sorted { $0.listed < $1.listed }),
            (.updated, entries.sorted { $0.published > $1.published }),
            (.name, entries.sorted { $0.name < $1.name })
        ]
        for (sort, expected) in orders {
            catalog.sort = sort
            XCTAssertEqual(catalog.results.map(\.name), expected.map(\.name), "\(sort)")
        }
        for entry in entries {
            for word in [entry.description, entry.author, entry.tag] {
                catalog.query = word
                XCTAssertEqual(catalog.results.map(\.name), [entry.name], word)
            }
        }
    }

    func testAWidgetInstallsIntoTheTopLevelWidgetsFolderWithACatalogReceipt() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context)
        let catalog = try await load([package], in: context)

        await catalog.install(package)

        XCTAssertNil(catalog.notice)
        let folder = widgetFolder(context)
        let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: folder))
        XCTAssertEqual(receipt.catalog, package.id)
        XCTAssertEqual(receipt.version, package.version)
        XCTAssertEqual(receipt.origin, ShellStyleInstaller.Catalog(package).origin)
        XCTAssertEqual(Set(receipt.files.keys), Set(package.files.map(\.path)))
        XCTAssertEqual(catalog.status(of: package), .installed)
    }

    func testAWidgetNameUsedInAnotherLayerIsRefusedBeforeAnythingIsWritten() async throws {
        let context = try await context()
        let other = context.shell.appendingPathComponent("glass", isDirectory: true)
            .appendingPathComponent(ShellStyleInstaller.widgetsFolder, isDirectory: true)
            .appendingPathComponent(widget, isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let package = try publishWidget(firstVersion, in: context)
        let catalog = try await load([package], in: context)

        await catalog.install(package)

        XCTAssertEqual(catalog.status(of: package), .otherCopy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))
        let refused = ShellStyleInstaller.Failure("A widget named \(widget) is already in \(other.path)")
        XCTAssertThrowsError(try ShellStyleInstaller.installWidget(
            try catalogPayload(package, in: context), version: package.version, into: context.shell,
            catalog: ShellStyleInstaller.Catalog(package)
        )) { XCTAssertEqual($0 as? ShellStyleInstaller.Failure, refused) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))
    }

    func testATamperedPackageIsRefusedBeforeAnythingIsWritten() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context)
        let asset = try XCTUnwrap(URL(string: package.asset.url, relativeTo: context.catalog))
        var bytes = try Data(contentsOf: asset)
        bytes[bytes.startIndex] ^= 1
        try bytes.write(to: asset)
        let catalog = try await load([package], in: context)

        await catalog.install(package)

        XCTAssertEqual(catalog.notice, CatalogVerification.Failure.assetHash.errorDescription)
        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))
    }

    func testAnUpdateOfAnEditedWidgetWaitsForConfirmationAndKeepsTheEditedCopy() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        var catalog = try await load([first], in: context)
        await catalog.install(first)
        let edited = widgetFolder(context).appendingPathComponent(ShellComponentCatalog.sourceName)
        let editedBytes = try Data(contentsOf: edited) + Data("\n".utf8)
        try editedBytes.write(to: edited)
        let second = try publishWidget(secondVersion, in: context)
        catalog = try await load([second], in: context)
        XCTAssertEqual(catalog.status(of: second), .update(installed: firstVersion))

        await catalog.requestUpdate(second)
        XCTAssertEqual(catalog.confirming, second)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: widgetFolder(context))?.version, firstVersion)

        await catalog.update(second, confirmedEdits: true)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: widgetFolder(context))?.version, secondVersion)
        let backups = context.shell.appendingPathComponent(ShellStyleInstaller.backupsFolder, isDirectory: true)
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: backups.path).first)
        XCTAssertEqual(
            try Data(contentsOf: backups.appendingPathComponent(backup)
                .appendingPathComponent(ShellComponentCatalog.sourceName)),
            editedBytes
        )
    }

    func testAReceiptThatChangedAfterLoadingStopsTheUpdate() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        var catalog = try await load([first], in: context)
        await catalog.install(first)
        let second = try publishWidget(secondVersion, in: context)
        catalog = try await load([second], in: context)
        let folder = widgetFolder(context)
        var receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: folder))
        receipt.commit = secondVersion
        try JSONEncoder().encode(receipt).write(to: folder.appendingPathComponent(ShellStyleInstaller.receiptName))

        await catalog.update(second, confirmedEdits: true)

        XCTAssertNotNil(catalog.notice)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: folder)?.version, firstVersion)
    }

    func testRemovingAWidgetIsRefusedWhileTheCurrentStylePlacesIt() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context)
        let catalog = try await load([package], in: context)
        await catalog.install(package)
        try await place(widget, in: context)

        await catalog.remove(package)
        XCTAssertNotNil(catalog.notice)
        XCTAssertTrue(FileManager.default.fileExists(atPath: widgetFolder(context).path))

        try await place(nil, in: context)
        await catalog.remove(package)
        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))
        XCTAssertEqual(catalog.status(of: package), .available)
    }

    func testRemovingTheSelectedStyleSwitchesToDefaultInTheSameOperation() async throws {
        let context = try await context()
        let package = try publish(
            id: "omniwm-tests/\(style)", kind: .style, name: style, version: firstVersion,
            files: styleFiles(version: firstVersion), in: context
        )
        let catalog = try await load([package], in: context)
        await catalog.install(package)
        XCTAssertNil(catalog.notice)
        try await context.configuration.selectProfile(style)
        XCTAssertEqual(context.configuration.config.profile, style)

        await catalog.remove(package)

        let backup = context.shell.appendingPathComponent(ShellStyleInstaller.backupsFolder, isDirectory: true)
            .appendingPathComponent("\(style)-\(ShellDefaults.today)", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertEqual(catalog.notice?.contains(backup.path), true)
        XCTAssertEqual(try ShellProfiles.selected(in: context.shell), ShellDefaults.profile)
        XCTAssertEqual(context.configuration.config.profile, ShellDefaults.profile)
        XCTAssertFalse(FileManager.default.fileExists(atPath: context.shell.appendingPathComponent(style).path))
    }

    func testRemovingAStyleSelectedInAnotherCaseSwitchesToDefaultWhereTheVolumeIgnoresCase() async throws {
        let context = try await context()
        let package = try publish(
            id: "omniwm-tests/\(style)", kind: .style, name: style, version: firstVersion,
            files: styleFiles(version: firstVersion), in: context
        )
        let catalog = try await load([package], in: context)
        await catalog.install(package)
        let caseSensitive = try XCTUnwrap(
            context.shell.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                .volumeSupportsCaseSensitiveNames
        )
        let spelled = style.uppercased()
        XCTAssertTrue(try ShellProfiles.setNodes([(["profile"], .string(spelled))], in: context.shell))

        await catalog.remove(package)

        XCTAssertFalse(FileManager.default.fileExists(atPath: context.shell.appendingPathComponent(style).path))
        XCTAssertEqual(try ShellProfiles.selected(in: context.shell), caseSensitive ? spelled : ShellDefaults.profile)
    }

    func testAPlacementSpelledInAnotherCaseBlocksRemovalWhereTheVolumeIgnoresCase() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context)
        let catalog = try await load([package], in: context)
        await catalog.install(package)
        let caseSensitive = try XCTUnwrap(
            context.shell.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                .volumeSupportsCaseSensitiveNames
        )
        try await place(widget.uppercased(), in: context)

        await catalog.remove(package)

        XCTAssertEqual(FileManager.default.fileExists(atPath: widgetFolder(context).path), !caseSensitive)
    }

    private func context() async throws -> Context {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CommunityCatalogTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try FileManager.default.createDirectory(at: shell, withIntermediateDirectories: true)
        let configuration = ShellConfigurationCoordinator(shellDirectory: shell)
        try await configuration.ensureLoaded()
        return Context(
            shell: shell, catalog: root.appendingPathComponent("catalog", isDirectory: true),
            configuration: configuration
        )
    }

    private func load(_ packages: [CatalogPackage], in context: Context) async throws -> CommunityCatalog {
        let index = context.catalog.appendingPathComponent("index.json")
        try CatalogCodec.encode(CatalogIndex(generatedAt: reference, packages: packages)).write(to: index)
        let catalog = CommunityCatalog(
            configuration: context.configuration,
            source: CommunityCatalogSource(index: index)
        )
        await catalog.load()
        XCTAssertNil(catalog.problem)
        return catalog
    }

    private func publishWidget(_ version: String, in context: Context) throws -> CatalogPackage {
        try publish(
            id: widgetID, kind: .widget, name: widget, version: version, files: widgetFiles(version: version),
            in: context
        )
    }

    private func publish(
        id: String, kind: CatalogKind, name: String, version: String, files: [CatalogPayloadFile], in context: Context,
        description: String? = nil, author: String? = nil, tags: [String] = [], stars: Int = 0,
        listed: Date = Date(timeIntervalSinceReferenceDate: 0), published: Date? = nil
    ) throws -> CatalogPackage {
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
            license: "MIT", repository: CatalogRepository(id: 0, fullName: id), stars: stars, firstListedAt: listed,
            lastPublishedAt: published,
            files: files.map {
                CatalogFile(path: $0.path, size: $0.data.count, sha256: CatalogVerification.sha256($0.data))
            },
            asset: CatalogAsset(url: asset, size: data.count, sha256: CatalogVerification.sha256(data))
        )
    }

    private func catalogPayload(_ package: CatalogPackage, in context: Context) throws -> ShellStylePayload {
        let asset = try XCTUnwrap(URL(string: package.asset.url, relativeTo: context.catalog))
        let payload = try CatalogVerification.verify(Data(contentsOf: asset), against: package)
        return ShellStylePayload(
            name: payload.name, source: "catalog:\(package.id)",
            files: payload.files.map { ShellStyleFile(path: $0.path, data: $0.data, executable: $0.executable) }
        )
    }

    private func widgetFiles(version: String) -> [CatalogPayloadFile] {
        [
            CatalogPayloadFile(path: ShellComponentCatalog.manifestName, data: Data("""
            return { title = "Clock", views = { "bar" }, version = "\(version)", license = "MIT" }
            """.utf8)),
            CatalogPayloadFile(path: ShellComponentCatalog.sourceName, data: Data("""
            return { views = { bar = function(ctx) return ui.text{ text = "\(version)" } end } }
            """.utf8))
        ]
    }

    private func styleFiles(version: String) -> [CatalogPayloadFile] {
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

    private func widgetFolder(_ context: Context) -> URL {
        context.shell.appendingPathComponent(ShellStyleInstaller.widgetsFolder, isDirectory: true)
            .appendingPathComponent(widget, isDirectory: true)
    }

    private func place(_ widget: String?, in context: Context) async throws {
        let trailing = widget.map { "\"\($0)\"" } ?? ""
        try Data("""
        return { profiles = { default = { trailing = { \(trailing) } } } }
        """.utf8).write(to: context.shell.appendingPathComponent("shell.luau"))
        try await context.configuration.refresh()
    }
}
