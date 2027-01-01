// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import XCTest

@MainActor
final class CommunityCatalogTests: XCTestCase {
    struct Context {
        let root: URL
        let shell: URL
        let catalog: URL
        let configuration: ShellConfigurationCoordinator
        let service: CommunityCatalogService

        var index: URL {
            catalog.appendingPathComponent("index.json")
        }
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

    let widget = "catalog-test-clock"
    let widgetID = "omniwm-tests/catalog-test-clock"
    let firstVersion = "1.0.0"
    let secondVersion = "1.1.0"
    let reference = Date(timeIntervalSinceReferenceDate: 0)
    let style = "catalog-test-style"
    let host = "api.example.com"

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

        await catalog.installConfirmed(.catalog(package))

        XCTAssertNil(catalog.notice)
        let folder = widgetFolder(context)
        let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: folder))
        XCTAssertEqual(receipt.catalog, package.id)
        XCTAssertEqual(receipt.version, package.version)
        XCTAssertEqual(receipt.origin, ShellStyleInstaller.Catalog(package).origin)
        XCTAssertEqual(receipt.capabilities, package.capabilities)
        XCTAssertEqual(Set(receipt.files.keys), Set(package.files.map(\.path)))
        XCTAssertEqual(catalog.status(of: .catalog(package)), .installed)
    }

    func testAPlainWidgetListsWhatItCanDoWithoutDeclaringIt() async throws {
        let context = try await context()
        let everything = CatalogCapabilities(files: true, clipboard: true)
        let component = try publishWidget(firstVersion, in: context)
        XCTAssertEqual(
            CommunityListing.catalog(component).capabilityLines,
            CatalogPackage.capabilityLines(kind: .widget, capabilities: .init())
        )

        let script = CatalogPayloadFile(path: "init.luau", data: Data("function render() return nil end".utf8))
        let files = widgetFiles(version: firstVersion) + [script]
        let plain = try publish(kind: .widget, name: widget, version: firstVersion, files: files, in: context)
        XCTAssertEqual(plain.capabilities, CatalogCapabilities())
        XCTAssertEqual(
            CommunityListing.catalog(plain).capabilityLines,
            CatalogPackage.capabilityLines(kind: .widget, capabilities: everything)
        )
        XCTAssertNotEqual(
            CommunityListing.catalog(plain).capabilityLines,
            CommunityListing.catalog(component).capabilityLines
        )

        let catalog = try await load([plain], in: context)
        await catalog.installConfirmed(.catalog(plain))
        let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: widgetFolder(context)))
        XCTAssertEqual(CommunityCatalog.addedCapabilities(plain, since: receipt), [])
    }

    func testAPlainWidgetIsRecognizedHoweverItsFileNameIsSpelled() {
        for path in ["init.luau", "Init.luau", "INIT.LUAU"] {
            XCTAssertTrue(CatalogPackage.isPlainWidget(.widget, paths: ["component.luau", path]), path)
            XCTAssertFalse(CatalogPackage.isPlainWidget(.app, paths: [path]), path)
        }
        XCTAssertFalse(CatalogPackage.isPlainWidget(.widget, paths: ["component.luau", "lib/init.luau"]))
    }

    func testPaletteStatusUsesItsSidecarForInstallUpdateAndRemoval() async throws {
        let context = try await context()
        let name = "catalog-test-colors"
        let firstColor = paletteFile(color: "#183050")
        let secondColor = paletteFile(color: "#153060")
        let first = try publish(
            kind: .palette,
            name: name,
            version: firstVersion,
            files: [firstColor],
            in: context
        )
        let catalog = try await load([first], in: context)

        XCTAssertEqual(catalog.status(of: .catalog(first)), .available)
        await catalog.installConfirmed(.catalog(first))
        XCTAssertNil(catalog.notice)
        XCTAssertEqual(catalog.status(of: .catalog(first)), .installed)
        let installed = ShellStyleInstaller.paletteFile(name, in: context.shell)
        XCTAssertEqual(try Data(contentsOf: installed), firstColor.data)
        let firstReceipt = try XCTUnwrap(ShellStyleInstaller.paletteReceipt(name, in: context.shell))
        XCTAssertEqual(firstReceipt.capabilities, first.capabilities)

        let second = try publish(
            kind: .palette,
            name: name,
            version: secondVersion,
            files: [secondColor],
            in: context
        )
        let refreshed = try await load([second], in: context)
        XCTAssertEqual(refreshed.status(of: .catalog(second)), .update(installed: firstVersion))
        await refreshed.requestUpdate(.catalog(second))
        XCTAssertNil(refreshed.pendingUpdate)
        XCTAssertEqual(refreshed.status(of: .catalog(second)), .installed)
        XCTAssertEqual(try Data(contentsOf: installed), secondColor.data)
        XCTAssertEqual(try ShellStyleInstaller.paletteReceipt(name, in: context.shell)?.version, secondVersion)

        await refreshed.takeOrNote(.catalog(second))
        XCTAssertEqual(refreshed.status(of: .catalog(second)), .available)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.path))
        XCTAssertNil(try ShellStyleInstaller.paletteReceipt(name, in: context.shell))
    }

    func testAWidgetNameUsedInAnotherLayerIsRefusedBeforeAnythingIsWritten() async throws {
        let context = try await context()
        let other = context.shell.appendingPathComponent("glass", isDirectory: true)
            .appendingPathComponent(ShellStyleInstaller.widgetsFolder, isDirectory: true)
            .appendingPathComponent(widget, isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let package = try publishWidget(firstVersion, in: context)
        let catalog = try await load([package], in: context)

        await catalog.requestReview([.catalog(package)])

        XCTAssertEqual(catalog.review?.items.map(\.id), [])
        XCTAssertEqual(catalog.review?.failures.map(\.id), [package.id])
        XCTAssertEqual(catalog.status(of: .catalog(package)), .otherCopy(from: nil))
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

        await catalog.requestReview([.catalog(package)])

        let failure = CatalogVerification.Failure.assetHash
        let review = try XCTUnwrap(catalog.review)
        XCTAssertTrue(review.items.isEmpty)
        XCTAssertEqual(review.failures.map(\.listing), [.catalog(package)])
        XCTAssertEqual(
            review.failures.first?.message,
            "The download didn't match the catalog, so nothing was installed: \(failure.localizedDescription)"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))
    }

    func testAnUpdateOfAnEditedWidgetWaitsForConfirmationAndKeepsTheEditedCopy() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        var catalog = try await load([first], in: context)
        await catalog.installConfirmed(.catalog(first))
        let edited = widgetFolder(context).appendingPathComponent(ShellComponentCatalog.sourceName)
        let editedBytes = try Data(contentsOf: edited) + Data("\n".utf8)
        try editedBytes.write(to: edited)
        let second = try publishWidget(secondVersion, in: context)
        catalog = try await load([second], in: context)
        XCTAssertEqual(catalog.status(of: .catalog(second)), .update(installed: firstVersion))

        await catalog.requestUpdate(.catalog(second))
        XCTAssertEqual(catalog.pendingUpdate?.listing, .catalog(second))
        XCTAssertEqual(catalog.pendingUpdate?.editedLocally, true)
        XCTAssertEqual(catalog.pendingUpdate?.addedCapabilities, [])
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: widgetFolder(context))?.version, firstVersion)

        await catalog.update(.catalog(second), confirmedEdits: true)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: widgetFolder(context))?.version, secondVersion)
        let backups = context.shell.appendingPathComponent(ShellStyleInstaller.backupsFolder, isDirectory: true)
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: backups.path).first)
        XCTAssertEqual(
            try Data(
                contentsOf: backups.appendingPathComponent(backup)
                    .appendingPathComponent(ShellComponentCatalog.sourceName)
            ),
            editedBytes
        )
    }

    func testAReceiptThatChangedAfterLoadingStopsTheUpdate() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        var catalog = try await load([first], in: context)
        await catalog.installConfirmed(.catalog(first))
        let second = try publishWidget(secondVersion, in: context)
        catalog = try await load([second], in: context)
        let folder = widgetFolder(context)
        var receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: folder))
        receipt.commit = secondVersion
        try JSONEncoder().encode(receipt).write(to: folder.appendingPathComponent(ShellStyleInstaller.receiptName))

        await catalog.update(.catalog(second), confirmedEdits: true)

        XCTAssertNotNil(catalog.notice)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: folder)?.version, firstVersion)
    }

    func testRemovingAWidgetIsRefusedWhileTheCurrentStylePlacesIt() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context)
        let catalog = try await load([package], in: context)
        await catalog.installConfirmed(.catalog(package))
        try await place(widget, in: context)

        await catalog.takeOrNote(.catalog(package))
        XCTAssertNotNil(catalog.notice)
        XCTAssertTrue(FileManager.default.fileExists(atPath: widgetFolder(context).path))

        try await place(nil, in: context)
        await catalog.takeOrNote(.catalog(package))
        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))
        XCTAssertEqual(catalog.status(of: .catalog(package)), .available)
    }

    func testRemovingTheSelectedStyleSwitchesToDefaultInTheSameOperation() async throws {
        let context = try await context()
        let package = try publish(
            id: "omniwm-tests/\(style)", kind: .style, name: style, version: firstVersion,
            files: styleFiles(version: firstVersion), in: context
        )
        let catalog = try await load([package], in: context)
        await catalog.installConfirmed(.catalog(package))
        XCTAssertNil(catalog.notice)
        try await context.configuration.selectProfile(style)
        XCTAssertEqual(context.configuration.config.profile, style)

        let removal = await catalog.takeOrNote(.catalog(package))

        let backup = context.shell.appendingPathComponent(ShellStyleInstaller.backupsFolder, isDirectory: true)
            .appendingPathComponent("\(style)-\(ShellDefaults.today)", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertEqual(removal?.backup.standardizedFileURL, backup.standardizedFileURL)
        XCTAssertNil(catalog.notice)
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
        await catalog.installConfirmed(.catalog(package))
        let caseSensitive = try XCTUnwrap(
            context.shell.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                .volumeSupportsCaseSensitiveNames
        )
        let spelled = style.uppercased()
        XCTAssertTrue(try ShellProfiles.setNodes([(["profile"], .string(spelled))], in: context.shell))

        await catalog.takeOrNote(.catalog(package))

        XCTAssertFalse(FileManager.default.fileExists(atPath: context.shell.appendingPathComponent(style).path))
        XCTAssertEqual(try ShellProfiles.selected(in: context.shell), caseSensitive ? spelled : ShellDefaults.profile)
    }

    func testAPlacementSpelledInAnotherCaseBlocksRemovalWhereTheVolumeIgnoresCase() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context)
        let catalog = try await load([package], in: context)
        await catalog.installConfirmed(.catalog(package))
        let caseSensitive = try XCTUnwrap(
            context.shell.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                .volumeSupportsCaseSensitiveNames
        )
        try await place(widget.uppercased(), in: context)

        await catalog.takeOrNote(.catalog(package))

        XCTAssertEqual(FileManager.default.fileExists(atPath: widgetFolder(context).path), !caseSensitive)
    }
}
