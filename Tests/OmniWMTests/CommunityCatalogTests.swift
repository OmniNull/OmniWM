// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import Synchronization
import XCTest

@MainActor
final class CommunityCatalogTests: XCTestCase {
    private struct Context {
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

    private let widget = "catalog-test-clock"
    private let widgetID = "omniwm-tests/catalog-test-clock"
    private let firstVersion = "1.0.0"
    private let secondVersion = "1.1.0"
    private let reference = Date(timeIntervalSinceReferenceDate: 0)
    private let style = "catalog-test-style"
    private let host = "api.example.com"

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
        XCTAssertEqual(receipt.capabilities, package.capabilities)
        XCTAssertEqual(Set(receipt.files.keys), Set(package.files.map(\.path)))
        XCTAssertEqual(catalog.status(of: package), .installed)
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

        XCTAssertEqual(catalog.status(of: first), .available)
        await catalog.install(first)
        XCTAssertNil(catalog.notice)
        XCTAssertEqual(catalog.status(of: first), .installed)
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
        XCTAssertEqual(refreshed.status(of: second), .update(installed: firstVersion))
        await refreshed.requestUpdate(second)
        XCTAssertNil(refreshed.pendingUpdate)
        XCTAssertEqual(refreshed.status(of: second), .installed)
        XCTAssertEqual(try Data(contentsOf: installed), secondColor.data)
        XCTAssertEqual(try ShellStyleInstaller.paletteReceipt(name, in: context.shell)?.version, secondVersion)

        await refreshed.remove(second)
        XCTAssertEqual(refreshed.status(of: second), .available)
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

        let failure = CatalogVerification.Failure.assetHash
        XCTAssertEqual(
            catalog.notice,
            String(
                localized: "The download didn't match the catalog, so nothing was installed: \(failure.localizedDescription)"
            )
        )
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
        XCTAssertEqual(catalog.pendingUpdate?.package, second)
        XCTAssertEqual(catalog.pendingUpdate?.editedLocally, true)
        XCTAssertEqual(catalog.pendingUpdate?.addedCapabilities, [])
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

    func testAFirstInstallWaitsForConfirmation() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context)
        let catalog = try await load([package], in: context)

        catalog.requestInstall(package)
        XCTAssertEqual(catalog.confirmingInstall, package)
        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))

        await catalog.install(package)
        XCTAssertNil(catalog.confirmingInstall)
        XCTAssertEqual(catalog.status(of: package), .installed)
        catalog.requestInstall(package)
        XCTAssertNil(catalog.confirmingInstall)
    }

    func testAnUpdateThatAddsACapabilityWaitsForConfirmationWithoutLocalEdits() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        var catalog = try await load([first], in: context)
        await catalog.install(first)
        let second = try publishWidget(secondVersion, in: context, capabilities: CatalogCapabilities(network: [host]))
        catalog = try await load([second], in: context)

        await catalog.requestUpdate(second)

        let pending = try XCTUnwrap(catalog.pendingUpdate)
        XCTAssertEqual(pending.package, second)
        XCTAssertFalse(pending.editedLocally)
        XCTAssertEqual(pending.addedCapabilities, [String(localized: "Network: \(host), after you allow it")])
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: widgetFolder(context))?.version, firstVersion)
    }

    func testAReceiptWithoutACapabilitySnapshotListsEveryCapabilityOnItsFirstUpdate() async throws {
        let context = try await context()
        let capabilities = CatalogCapabilities(network: [host])
        let first = try publishWidget(firstVersion, in: context, capabilities: capabilities)
        var catalog = try await load([first], in: context)
        await catalog.install(first)
        let folder = widgetFolder(context)
        var receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: folder))
        let second = try publishWidget(secondVersion, in: context, capabilities: capabilities)
        XCTAssertEqual(CommunityCatalog.addedCapabilities(second, since: receipt), [])
        receipt.capabilities = nil
        try JSONEncoder().encode(receipt).write(to: folder.appendingPathComponent(ShellStyleInstaller.receiptName))
        catalog = try await load([second], in: context)

        await catalog.requestUpdate(second)

        XCTAssertEqual(catalog.pendingUpdate?.addedCapabilities, second.capabilityLines)
        XCTAssertEqual(catalog.pendingUpdate?.editedLocally, false)
    }

    func testTheUpdateCountFollowsInstalledPackagesAndTheUpdatesFilter() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        let other = try publish(
            kind: .widget, name: "catalog-test-other", version: firstVersion,
            files: widgetFiles(version: firstVersion), in: context
        )
        var catalog = try await load([first, other], in: context)
        await catalog.install(first)
        XCTAssertEqual(context.service.updateCount, 0)

        let second = try publishWidget(secondVersion, in: context)
        catalog = try await load([second, other], in: context)
        XCTAssertEqual(catalog.updateCount, 1)
        XCTAssertEqual(context.service.updateCount, 1)
        catalog.onlyUpdates = true
        XCTAssertEqual(catalog.results, [second])

        await catalog.requestUpdate(second)
        XCTAssertEqual(context.service.updateCount, 0)
        XCTAssertEqual(catalog.results, [])
    }

    func testAPackageTheCatalogRemovedIsListedWithItsReasonAndCanBeRemoved() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context)
        var catalog = try await load([package], in: context)
        await catalog.install(package)
        let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: widgetFolder(context)))
        let removal = CatalogRemoval(id: package.id, reason: "Taken down by its author", critical: true)
        catalog = try await load([], removed: [removal], in: context)

        XCTAssertEqual(catalog.removedInstalled, [CommunityCatalog.RemovedEntry(
            id: removal.id, name: widget, kind: .widget, reason: removal.reason, critical: removal.critical,
            receipt: receipt
        )])
        XCTAssertEqual(catalog.removedResults.map(\.id), [removal.id])
        catalog.onlyUpdates = true
        XCTAssertEqual(catalog.removedResults, [])
        catalog.onlyUpdates = false
        catalog.kind = .style
        XCTAssertEqual(catalog.removedResults, [])
        catalog.kind = .widget
        catalog.query = style
        XCTAssertEqual(catalog.removedResults, [])
        catalog.showRemoved()
        XCTAssertEqual(catalog.removedResults.map(\.id), [removal.id])
        XCTAssertTrue(catalog.onlyInstalled)
        let entry = try XCTUnwrap(catalog.removedInstalled.first)

        await catalog.remove(entry)

        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))
        XCTAssertEqual(catalog.removedInstalled, [])
        let backup = context.shell.appendingPathComponent(ShellStyleInstaller.backupsFolder, isDirectory: true)
            .appendingPathComponent(
                "\(ShellStyleInstaller.widgetsFolder)-\(widget)-\(ShellDefaults.today)", isDirectory: true
            )
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertEqual(catalog.notice?.contains(backup.path), true)
    }

    func testAPackageForAnotherPackageAPIIsIncompatible() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context, api: CatalogPackage.defaultAPI + 1)
        let catalog = try await load([package], in: context)

        guard case .incompatible = catalog.status(of: package) else {
            return XCTFail("\(catalog.status(of: package))")
        }
        catalog.requestInstall(package)
        XCTAssertNil(catalog.confirmingInstall)
    }

    func testRefreshesWhileOneRunsShareItAndTheNextOneLoadsAgain() async throws {
        let service = CommunityCatalogService()
        let loads = Mutex(0)
        let index = CatalogIndex(generatedAt: reference, packages: [])
        let load: @Sendable () async throws -> CatalogIndex = {
            loads.withLock { $0 += 1 }
            return index
        }

        let first = service.refresh(load)
        XCTAssertEqual(service.refresh(load), first)
        let firstIndex = try await first.value
        XCTAssertEqual(firstIndex, index)
        XCTAssertEqual(loads.withLock { $0 }, 1)

        let next = service.refresh(load)
        XCTAssertNotEqual(next, first)
        let nextIndex = try await next.value
        XCTAssertEqual(nextIndex, index)
        XCTAssertEqual(loads.withLock { $0 }, 2)
    }

    func testTheAutomaticCheckRunsAtMostOncePerInterval() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        let catalog = try await load([first], in: context)
        await catalog.install(first)
        let second = try publishWidget(secondVersion, in: context)
        try writeIndex([second], in: context)
        let state = RuntimeStateStore(directory: context.root.appendingPathComponent("state"), deferSaves: false)
        let source = CommunityCatalogSource(index: context.index)
        let interval = CommunityCatalogService.automaticCheckInterval

        await context.service.checkAutomatically(
            configuration: context.configuration, runtimeState: state, fetches: true, source: source,
            now: reference
        )
        XCTAssertEqual(context.service.updateCount, 1)
        XCTAssertEqual(state.communityLastCheckedAt, reference)

        try writeIndex([first], in: context)
        await context.service.checkAutomatically(
            configuration: context.configuration, runtimeState: state, fetches: true, source: source,
            now: reference.addingTimeInterval(interval.nextDown)
        )
        XCTAssertEqual(context.service.updateCount, 1)
        XCTAssertEqual(state.communityLastCheckedAt, reference)

        await context.service.checkAutomatically(
            configuration: context.configuration, runtimeState: state, fetches: true, source: source,
            now: reference.addingTimeInterval(interval)
        )
        XCTAssertEqual(context.service.updateCount, 0)
        XCTAssertEqual(state.communityLastCheckedAt, reference.addingTimeInterval(interval))
    }

    func testALaunchThatSkipsTheFetchRestoresTheLastCountForTheSameSource() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        let catalog = try await load([first], in: context)
        await catalog.install(first)
        try writeIndex([try publishWidget(secondVersion, in: context)], in: context)
        let state = RuntimeStateStore(directory: context.root.appendingPathComponent("state"), deferSaves: false)
        let source = CommunityCatalogSource(index: context.index)
        await context.service.checkAutomatically(
            configuration: context.configuration, runtimeState: state, fetches: true, source: source,
            now: reference
        )
        XCTAssertEqual(state.communityUpdates, RuntimeCommunityUpdates(source: source.id, count: 1))
        try writeIndex([first], in: context)

        for fetches in [true, false] {
            let relaunched = CommunityCatalogService()
            await relaunched.checkAutomatically(
                configuration: context.configuration, runtimeState: state, fetches: fetches, source: source,
                now: reference
            )
            XCTAssertEqual(relaunched.updateCount, 1, "\(fetches)")
        }
        let elsewhere = CommunityCatalogService()
        await elsewhere.checkAutomatically(
            configuration: context.configuration, runtimeState: state, fetches: false,
            source: CommunityCatalogSource(index: context.root.appendingPathComponent("index.json")), now: reference
        )
        XCTAssertEqual(elsewhere.updateCount, 0)

        let counted = CommunityCatalogService()
        await CommunityCatalog(configuration: context.configuration, source: source, service: counted).load()
        await counted.checkAutomatically(
            configuration: context.configuration, runtimeState: state, fetches: false, source: source,
            now: reference
        )
        XCTAssertEqual(counted.updateCount, 0)
        XCTAssertEqual(state.communityUpdates, RuntimeCommunityUpdates(source: source.id, count: 0))
    }

    func testMinimumVersionsUseTheCheckoutVersionWhenTheBuildHasNone() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context, minOmniWM: secondVersion)
        try writeIndex([package], in: context)
        let expectations: [(String, CommunityCatalog.Status)] = [
            (firstVersion, .incompatible(String(localized: "Needs OmniWM \(secondVersion) or later"))),
            (secondVersion, .available)
        ]
        for (version, expected) in expectations {
            let catalog = CommunityCatalog(
                configuration: context.configuration,
                source: CommunityCatalogSource(index: context.index, appVersion: ReleaseVersion(version)),
                service: context.service, appVersion: nil
            )
            await catalog.load()
            XCTAssertEqual(catalog.status(of: package), expected, version)
        }
    }

    func testACheckoutSourceReadsTheCheckoutVersion() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CommunityCheckout-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("Package.swift"))
        try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": firstVersion], format: .xml, options: 0
        ).write(to: root.appendingPathComponent("Info.plist"))

        let source = try XCTUnwrap(CommunityCatalogSource.checkout(
            executable: root.appending(path: ".build/debug/OmniWM")
        ))

        XCTAssertEqual(source.appVersion, ReleaseVersion(firstVersion))
        XCTAssertEqual(
            source.index.standardizedFileURL,
            root.appending(path: CommunityCatalogSource.developmentFolder).appending(path: "index.json")
                .standardizedFileURL
        )
    }

    func testAnIncompatibleNewerListingKeepsTheInstalledCopyListedAndRemovable() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        var catalog = try await load([first], in: context)
        await catalog.install(first)
        let api = CatalogPackage.defaultAPI + 1
        let second = try publishWidget(secondVersion, in: context, api: api)
        catalog = try await load([second], in: context)

        XCTAssertEqual(catalog.status(of: second), .installed)
        XCTAssertEqual(catalog.updateCount, 0)
        XCTAssertEqual(
            catalog.blockedUpdate(of: second),
            String(localized: "Made for package API \(api); this OmniWM supports \(CatalogPackage.defaultAPI)")
        )
        catalog.onlyInstalled = true
        XCTAssertEqual(catalog.results, [second])

        await catalog.remove(second)

        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))
    }
}

extension CommunityCatalogTests {
    private func context() async throws -> Context {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CommunityCatalogTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try FileManager.default.createDirectory(at: shell, withIntermediateDirectories: true)
        let configuration = ShellConfigurationCoordinator(shellDirectory: shell)
        try await configuration.ensureLoaded()
        let catalog = root.appendingPathComponent("catalog", isDirectory: true)
        try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: true)
        return Context(
            root: root, shell: shell, catalog: catalog, configuration: configuration,
            service: CommunityCatalogService()
        )
    }

    private func writeIndex(
        _ packages: [CatalogPackage], removed: [CatalogRemoval] = [], in context: Context
    ) throws {
        try CatalogCodec.encode(CatalogIndex(generatedAt: reference, packages: packages, removed: removed))
            .write(to: context.index)
    }

    private func load(
        _ packages: [CatalogPackage], removed: [CatalogRemoval] = [], in context: Context
    ) async throws -> CommunityCatalog {
        try writeIndex(packages, removed: removed, in: context)
        let catalog = CommunityCatalog(
            configuration: context.configuration,
            source: CommunityCatalogSource(index: context.index),
            service: context.service
        )
        await catalog.load()
        XCTAssertNil(catalog.problem)
        return catalog
    }

    private func publishWidget(
        _ version: String, in context: Context, capabilities: CatalogCapabilities = .init(),
        api: Int = CatalogPackage.defaultAPI, minOmniWM: String? = nil
    ) throws -> CatalogPackage {
        try publish(
            id: widgetID, kind: .widget, name: widget, version: version, files: widgetFiles(version: version),
            in: context, capabilities: capabilities, api: api, minOmniWM: minOmniWM
        )
    }

    private func publish(
        id: String? = nil, kind: CatalogKind, name: String, version: String, files: [CatalogPayloadFile],
        in context: Context,
        description: String? = nil, author: String? = nil, tags: [String] = [], stars: Int = 0,
        listed: Date = Date(timeIntervalSinceReferenceDate: 0), published: Date? = nil,
        capabilities: CatalogCapabilities = .init(), api: Int = CatalogPackage.defaultAPI, minOmniWM: String? = nil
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
            license: "MIT", repository: CatalogRepository(id: 0, fullName: id), minOmniWM: minOmniWM, api: api,
            stars: stars,
            firstListedAt: listed, lastPublishedAt: published, capabilities: capabilities,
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

    private func paletteFile(color: String) -> CatalogPayloadFile {
        CatalogPayloadFile(path: CatalogPalette.sourceName, data: Data("""
        return { light = { accent = "\(color)" }, dark = { accent = "\(color)" } }
        """.utf8))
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
