// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import Synchronization
import XCTest

extension CommunityCatalogTests {
    func testAFirstInstallWaitsForConfirmation() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context)
        let catalog = try await load([package], in: context)

        let listing = CommunityListing.catalog(package)
        await catalog.requestReview([listing])
        let review = try XCTUnwrap(catalog.review)
        XCTAssertEqual(review.items.filter(\.needsApproval).map(\.listing), [listing])
        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))

        let installed = await catalog.install(review, approved: [package.id])
        XCTAssertEqual(installed, [package.id: .installed])
        XCTAssertNil(catalog.review)
        XCTAssertEqual(catalog.status(of: listing), .installed)
        await catalog.requestReview([listing])
        XCTAssertEqual(catalog.review?.items.map(\.id), [])
        XCTAssertEqual(catalog.review?.failures.map(\.id), [package.id])
    }

    func testAnUpdateThatAddsACapabilityWaitsForConfirmationWithoutLocalEdits() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        var catalog = try await load([first], in: context)
        await catalog.installConfirmed(.catalog(first))
        let second = try publishWidget(secondVersion, in: context, capabilities: CatalogCapabilities(network: [host]))
        catalog = try await load([second], in: context)

        await catalog.requestUpdate(.catalog(second))

        let pending = try XCTUnwrap(catalog.pendingUpdate)
        XCTAssertEqual(pending.listing, .catalog(second))
        XCTAssertFalse(pending.editedLocally)
        XCTAssertEqual(pending.addedCapabilities, [])
        XCTAssertEqual(pending.addedHosts.map(\.added), [[host]])
        XCTAssertEqual(pending.addedHosts.map(\.principal.role), [.component])
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: widgetFolder(context))?.version, firstVersion)
    }

    func testAReceiptWithoutACapabilitySnapshotListsEveryCapabilityOnItsFirstUpdate() async throws {
        let context = try await context()
        let capabilities = CatalogCapabilities(network: [host])
        let first = try publishWidget(firstVersion, in: context, capabilities: capabilities)
        var catalog = try await load([first], in: context)
        await catalog.installConfirmed(.catalog(first))
        let folder = widgetFolder(context)
        var receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: folder))
        let second = try publishWidget(secondVersion, in: context, capabilities: capabilities)
        XCTAssertEqual(CommunityCatalog.addedCapabilities(second, since: receipt), [])
        receipt.capabilities = nil
        try JSONEncoder().encode(receipt).write(to: folder.appendingPathComponent(ShellStyleInstaller.receiptName))
        catalog = try await load([second], in: context)

        await catalog.requestUpdate(.catalog(second))

        XCTAssertEqual(
            catalog.pendingUpdate?.addedCapabilities,
            CatalogPackage.capabilityLines(kind: .widget, capabilities: CatalogCapabilities())
        )
        XCTAssertEqual(catalog.pendingUpdate?.addedHosts, [])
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
        await catalog.installConfirmed(.catalog(first))
        XCTAssertEqual(context.service.updateCount, 0)

        let second = try publishWidget(secondVersion, in: context)
        catalog = try await load([second, other], in: context)
        XCTAssertEqual(catalog.updateCount, 1)
        XCTAssertEqual(context.service.updateCount, 1)
        catalog.onlyUpdates = true
        XCTAssertEqual(catalog.results, [.catalog(second)])

        await catalog.requestUpdate(.catalog(second))
        XCTAssertEqual(context.service.updateCount, 0)
        XCTAssertEqual(catalog.results, [])
    }

    func testAPackageTheCatalogRemovedIsListedWithItsReasonAndCanBeRemoved() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context)
        var catalog = try await load([package], in: context)
        await catalog.installConfirmed(.catalog(package))
        let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: widgetFolder(context)))
        let removal = CatalogRemoval(id: package.id, reason: "Taken down by its author", critical: true)
        catalog = try await load([], removed: [removal], in: context)

        XCTAssertEqual(catalog.removedInstalled, [CommunityCatalog.RemovedEntry(
            id: removal.id, name: widget, kind: .widget, reason: removal.reason, critical: removal.critical,
            receipt: receipt
        )])
        catalog.onlyUpdates = true
        XCTAssertEqual(catalog.removedInstalled.map(\.id), [removal.id])
        catalog.onlyUpdates = false
        catalog.kind = .style
        XCTAssertEqual(catalog.removedInstalled.map(\.id), [removal.id])
        catalog.kind = .widget
        catalog.query = style
        XCTAssertEqual(catalog.removedInstalled.map(\.id), [removal.id])
        catalog.onlyInstalled = true
        XCTAssertEqual(catalog.removedInstalled.map(\.id), [removal.id])
        let entry = try XCTUnwrap(catalog.removedInstalled.first)

        let taken = try await catalog.take(catalog.thing(entry))

        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))
        XCTAssertEqual(catalog.removedInstalled, [])
        let backup = context.shell.appendingPathComponent(ShellStyleInstaller.backupsFolder, isDirectory: true)
            .appendingPathComponent(
                "\(ShellStyleInstaller.widgetsFolder)-\(widget)-\(ShellDefaults.today)", isDirectory: true
            )
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertEqual(taken.backup.standardizedFileURL, backup.standardizedFileURL)
    }

    func testAPackageForAnotherPackageAPIIsIncompatible() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context, api: CatalogPackage.defaultAPI + 1)
        let catalog = try await load([package], in: context)

        guard case .incompatible = catalog.status(of: .catalog(package)) else {
            return XCTFail("\(catalog.status(of: .catalog(package)))")
        }
        await catalog.requestReview([.catalog(package)])
        XCTAssertEqual(catalog.review?.items.map(\.id), [])
        XCTAssertEqual(catalog.review?.failures.map(\.id), [package.id])
    }

    func testRefreshesWhileOneRunsShareItAndTheNextOneLoadsAgain() async throws {
        let service = CommunityCatalogService()
        let loads = Mutex(0)
        let index = CatalogIndex(generatedAt: reference, packages: [])
        let load: @Sendable () async throws -> CommunityCatalogSource.Fetch = {
            loads.withLock { $0 += 1 }
            return CommunityCatalogSource.Fetch(index: index)
        }

        let first = service.refresh(load)
        XCTAssertEqual(service.refresh(load), first)
        let firstIndex = try await first.value.index
        XCTAssertEqual(firstIndex, index)
        XCTAssertEqual(loads.withLock { $0 }, 1)

        let next = service.refresh(load)
        XCTAssertNotEqual(next, first)
        let nextIndex = try await next.value.index
        XCTAssertEqual(nextIndex, index)
        XCTAssertEqual(loads.withLock { $0 }, 2)
    }

    func testTheAutomaticCheckRunsAtMostOncePerInterval() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        let catalog = try await load([first], in: context)
        await catalog.installConfirmed(.catalog(first))
        let second = try publishWidget(secondVersion, in: context)
        try writeIndex([second], in: context)
        let state = RuntimeStateStore(directory: context.root.appendingPathComponent("state"), deferSaves: false)
        let source = CommunityCatalogSource(index: context.index)
        let interval = CommunityCatalogService.automaticCheckInterval

        await context.service.checkAutomatically(
            configuration: context.configuration, runtimeState: state, fetches: true, source: source,
            officialSource: nil,
            now: reference
        )
        XCTAssertEqual(context.service.updateCount, 1)
        XCTAssertEqual(state.communityLastCheckedAt, reference)

        try writeIndex([first], in: context)
        await context.service.checkAutomatically(
            configuration: context.configuration, runtimeState: state, fetches: true, source: source,
            officialSource: nil,
            now: reference.addingTimeInterval(interval.nextDown)
        )
        XCTAssertEqual(context.service.updateCount, 1)
        XCTAssertEqual(state.communityLastCheckedAt, reference)

        await context.service.checkAutomatically(
            configuration: context.configuration, runtimeState: state, fetches: true, source: source,
            officialSource: nil,
            now: reference.addingTimeInterval(interval)
        )
        XCTAssertEqual(context.service.updateCount, 0)
        XCTAssertEqual(state.communityLastCheckedAt, reference.addingTimeInterval(interval))
    }

    func testALaunchThatSkipsTheFetchRestoresTheLastCountForTheSameSource() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        let catalog = try await load([first], in: context)
        await catalog.installConfirmed(.catalog(first))
        try writeIndex([try publishWidget(secondVersion, in: context)], in: context)
        let state = RuntimeStateStore(directory: context.root.appendingPathComponent("state"), deferSaves: false)
        let source = CommunityCatalogSource(index: context.index)
        await context.service.checkAutomatically(
            configuration: context.configuration, runtimeState: state, fetches: true, source: source,
            officialSource: nil,
            now: reference
        )
        XCTAssertEqual(state.communityUpdates, RuntimeCommunityUpdates(source: source.id, count: 1))
        try writeIndex([first], in: context)

        for fetches in [true, false] {
            let relaunched = CommunityCatalogService()
            await relaunched.checkAutomatically(
                configuration: context.configuration, runtimeState: state, fetches: fetches, source: source,
                officialSource: nil,
                now: reference
            )
            XCTAssertEqual(relaunched.updateCount, 1, "\(fetches)")
        }
        let elsewhere = CommunityCatalogService()
        await elsewhere.checkAutomatically(
            configuration: context.configuration, runtimeState: state, fetches: false,
            source: CommunityCatalogSource(index: context.root.appendingPathComponent("index.json")),
            officialSource: nil, now: reference
        )
        XCTAssertEqual(elsewhere.updateCount, 0)

        let counted = CommunityCatalogService()
        await CommunityCatalog(
            configuration: context.configuration,
            source: source,
            service: counted,
            officialSource: nil
        ).load()
        await counted.checkAutomatically(
            configuration: context.configuration, runtimeState: state, fetches: false, source: source,
            officialSource: nil,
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
            (firstVersion, .incompatible("Needs OmniWM \(secondVersion) or later")),
            (secondVersion, .available)
        ]
        for (version, expected) in expectations {
            let catalog = CommunityCatalog(
                configuration: context.configuration,
                source: CommunityCatalogSource(index: context.index, appVersion: ReleaseVersion(version)),
                service: context.service, appVersion: nil, officialSource: nil
            )
            await catalog.load()
            XCTAssertEqual(catalog.status(of: .catalog(package)), expected, version)
        }
    }

    func testACheckoutUsesThePublicCatalogUnlessALocalIndexExists() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CommunityCheckout-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("Package.swift"))
        try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": firstVersion], format: .xml, options: 0
        ).write(to: root.appendingPathComponent("Info.plist"))

        let executable = root.appending(path: ".build/debug/OmniWM")
        let folder = root.appending(path: CommunityCatalogSource.developmentFolder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let remote = try XCTUnwrap(CommunityCatalogSource.checkout(executable: executable))
        XCTAssertEqual(remote.index, CommunityCatalogSource.productionIndex)
        let state = OmniWMStoragePaths.live.stateDirectory
        XCTAssertEqual(remote.cache, state.appendingPathComponent(CommunityCatalogSource.cacheName))
        XCTAssertEqual(remote.appVersion, ReleaseVersion(firstVersion))

        let index = folder.appending(path: "index.json")
        try Data().write(to: index)
        let source = try XCTUnwrap(CommunityCatalogSource.checkout(executable: executable))
        XCTAssertEqual(source.appVersion, ReleaseVersion(firstVersion))
        XCTAssertEqual(source.index.standardizedFileURL, index.standardizedFileURL)
        XCTAssertNil(source.cache)
    }

    func testAnIncompatibleNewerListingKeepsTheInstalledCopyListedAndRemovable() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        var catalog = try await load([first], in: context)
        await catalog.installConfirmed(.catalog(first))
        let api = CatalogPackage.defaultAPI + 1
        let second = try publishWidget(secondVersion, in: context, api: api)
        catalog = try await load([second], in: context)

        XCTAssertEqual(catalog.status(of: .catalog(second)), .installed)
        XCTAssertEqual(catalog.updateCount, 0)
        XCTAssertEqual(
            catalog.blockedUpdate(of: .catalog(second)),
            "Made for package API \(api); this OmniWM supports \(CatalogPackage.defaultAPI)"
        )
        catalog.onlyInstalled = true
        XCTAssertEqual(catalog.results, [.catalog(second)])

        await catalog.takeOrNote(.catalog(second))

        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))
    }
}

extension CommunityCatalogTests {
    func testStyleCollisionsFollowTheReceiptAndRemovalsOverrideEitherOffer() async throws {
        let context = try await context()
        let official = try officialStyle(secondVersion, in: context)
        let id = "\(ShellGitHubStyleSource.officialRepositoryName.lowercased())/styles/\(style)"
        let first = try publish(
            id: id, kind: .style, name: style, version: firstVersion, files: styleFiles(version: firstVersion),
            in: context
        )
        let second = try publish(
            id: "\(ShellGitHubStyleSource.officialRepositoryName)/styles/\(style)",
            kind: .style, name: style, version: secondVersion, files: styleFiles(version: secondVersion), in: context
        )
        let catalog = CommunityCatalog(
            configuration: context.configuration, source: CommunityCatalogSource(index: context.index),
            service: context.service, officialSource: official
        )
        try writeIndex([first], in: context)
        await catalog.load()
        XCTAssertEqual(catalog.results.map(\.isOfficial), [true])

        _ = try await context.configuration.installStyle(
            try catalogPayload(first, in: context), replacing: false, catalog: .init(first)
        )
        try writeIndex([second], in: context)
        await catalog.reload()
        XCTAssertEqual(catalog.results, [.catalog(second)])
        XCTAssertEqual(catalog.status(of: .catalog(second)), .update(installed: first.version))

        let removal = CatalogRemoval(id: id, reason: "Withdrawn", critical: true)
        try writeIndex([], removed: [removal], in: context)
        await catalog.reload()
        XCTAssertTrue(catalog.results.isEmpty)
        XCTAssertEqual(catalog.removedInstalled.map(\.id), [removal.id])
    }

    func testAnOfficialReleaseLoadsItsTagOnceAcrossWindowOpensWithoutAnIndex() async throws {
        let context = try await context()
        let fixture = try ShellGitHubStyleBrowseFixture()
        addTeardownBlock { fixture.session.invalidateAndCancel() }
        let ref = "v\(firstVersion)"
        let repository = ShellGitHubStyleSource.officialRepositoryName
        let folder = ShellGitHubStyleSource.folder
        let contents = "https://api.github.com/repos/\(repository)/contents/\(folder)?ref=\(ref)"
        let raw = "https://raw.githubusercontent.com/\(repository)/\(ref)/\(folder)/\(fixture.name)/"
            + ShellStyleManifest.fileName
        try fixture.reply([["name": fixture.name, "type": "dir", "sha": fixture.styleTree]], at: contents)
        fixture.reply(ShellGitHubStyleBrowseFixture.manifest(name: fixture.name), at: raw)
        let official = ShellGitHubStyleSource(
            owner: ShellGitHubStyleSource.officialOwner, repository: ShellGitHubStyleSource.officialRepository,
            ref: ref, session: fixture.session
        )
        for window in ["first open", "reopen"] {
            let catalog = CommunityCatalog(
                configuration: context.configuration, source: nil, service: context.service, officialSource: official
            )
            await catalog.load()
            let listing = try XCTUnwrap(catalog.results.first)
            XCTAssertTrue(listing.isOfficial)
            XCTAssertEqual(listing.id, "\(repository)/\(folder)/\(fixture.name)")
            XCTAssertEqual(fixture.requests, [contents, raw], window)
        }
    }

    func testAnOfficialOnlyDailyCheckPersistsUpdatesAndInstalledRowsSurviveAnEmptySource() async throws {
        let context = try await context()
        let official = try officialStyle(firstVersion, in: context)
        let catalog = CommunityCatalog(
            configuration: context.configuration, source: nil, service: context.service, officialSource: official
        )
        await catalog.load()
        let first = try XCTUnwrap(catalog.results.first)
        await catalog.requestReview([first])
        let review = try XCTUnwrap(catalog.review)
        XCTAssertFalse(review.items.contains(where: \.needsApproval))
        let outcomes = await catalog.install(review, approved: [])
        XCTAssertEqual(outcomes, [first.id: .installed])
        XCTAssertNil(catalog.review)
        XCTAssertEqual(catalog.status(of: first), .installed)
        _ = try officialStyle(secondVersion, in: context)

        let state = RuntimeStateStore(directory: context.root.appendingPathComponent("state"), deferSaves: false)
        await context.service.checkAutomatically(
            configuration: context.configuration, runtimeState: state, fetches: true, source: nil,
            officialSource: official, now: reference
        )
        XCTAssertEqual(state.communityUpdates, RuntimeCommunityUpdates(source: official.source, count: 1))
        await catalog.load()
        let offered = try XCTUnwrap(catalog.results.first)
        XCTAssertEqual(offered.version, secondVersion)
        XCTAssertEqual(catalog.status(of: offered), .update(installed: firstVersion))

        try FileManager.default.removeItem(at: official.folder.appendingPathComponent(style))
        await catalog.reload()
        let installed = try XCTUnwrap(catalog.results.first)
        guard case .installed = installed else { return XCTFail("An unlisted style needs an installed row") }
        XCTAssertEqual(installed.version, firstVersion)
        await catalog.takeOrNote(installed)
        XCTAssertTrue(catalog.results.isEmpty)
    }

    private func officialStyle(_ version: String, in context: Context) throws -> ShellStyleRepository {
        let root = context.root.appendingPathComponent("official")
        let folder = root.appendingPathComponent(style)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in styleFiles(version: version) {
            try file.data.write(to: folder.appendingPathComponent(file.path))
        }
        return ShellStyleRepository(folder: root)
    }
}
