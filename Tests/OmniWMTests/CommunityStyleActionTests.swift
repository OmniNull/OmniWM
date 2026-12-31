// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import XCTest

extension CommunityCatalogTests {
    func testACatalogOfferCannotReplaceOrRemoveAnUnrelatedCopy() async throws {
        let context = try await context()
        let files = styleFiles(version: firstVersion)
        let installed = try publish(
            kind: .style, name: style, version: firstVersion, files: files, in: context
        )
        let catalog = try await load([installed], in: context)
        await catalog.installConfirmed(.catalog(installed))
        let folder = context.shell.appending(path: style, directoryHint: .isDirectory)
        let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: folder))
        XCTAssertEqual(receipt.catalog, installed.id)

        let other = try publish(
            id: "another-publisher/\(style)", kind: .style, name: style, version: secondVersion,
            files: styleFiles(version: secondVersion), in: context
        )
        try writeIndex([other], in: context)
        await catalog.reload()
        let listing = try XCTUnwrap(catalog.results.first { $0.id == other.id })
        XCTAssertEqual(catalog.status(of: listing), .otherCopy(from: installed.id))
        XCTAssertFalse(catalog.canReplace(listing))
        XCTAssertFalse(catalog.canRemove(listing))

        await catalog.requestReplace(listing)
        XCTAssertNil(catalog.confirmingReplace)
        await catalog.takeOrNote(listing)

        XCTAssertEqual(try ShellStyleInstaller.receipt(in: folder), receipt)
        for file in files {
            XCTAssertEqual(try Data(contentsOf: folder.appending(path: file.path)), file.data)
        }
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: context.shell.appending(path: ShellStyleInstaller.backupsFolder).path
        ))
    }

    func testADirectStyleOfferCanReplaceAndRemoveAnUnreceiptedCopy() async throws {
        let context = try await context()
        let remote = try ShellGitHubStyleBrowseFixture(root: false)
        let folder = context.shell.appending(path: remote.name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest = try XCTUnwrap(remote.files.first { $0.path == ShellStyleManifest.fileName })
        try manifest.data.write(to: folder.appending(path: manifest.path))
        try await context.configuration.refresh()
        let catalog = try await load([], in: context)
        let browsed = await catalog.addRepository(remote.address, session: remote.session)
        XCTAssertTrue(browsed)
        let listing = try XCTUnwrap(catalog.results.first { $0.name == remote.name })

        XCTAssertEqual(catalog.status(of: listing), .otherCopy(from: nil))
        XCTAssertTrue(catalog.canReplace(listing))
        XCTAssertTrue(catalog.canRemove(listing))

        try await catalog.putBack(try await catalog.take(try XCTUnwrap(catalog.thing(listing))))
        XCTAssertEqual(catalog.status(of: listing), .otherCopy(from: nil))

        let other = ShellStyleInstaller.Receipt(
            source: "github:someone/else", version: firstVersion, files: [:]
        )
        try JSONEncoder().encode(other).write(to: folder.appending(path: ShellStyleInstaller.receiptName))
        try await context.configuration.refresh()
        XCTAssertFalse(catalog.canRemove(listing))
    }

    func testABrowseShowsASurvivingStyleWhenTheFirstFetchedStyleWasRemoved() async throws {
        let context = try await context()
        let remote = try ShellGitHubStyleBrowseFixture(root: false)
        let repository = try ShellGitHubStyleSource.Repository(remote.address)
        let survivor = remote.name + "-survivor"
        let folder = ShellGitHubStyleSource.folder
        try remote.reply([
            ["name": remote.name, "type": "dir", "sha": remote.styleTree],
            ["name": survivor, "type": "dir", "sha": remote.styleTree + "-survivor"]
        ], at: remote.collectionURL)
        remote.reply(
            ShellGitHubStyleBrowseFixture.manifest(name: survivor),
            at: "\(remote.raw)/\(folder)/\(survivor)/\(ShellStyleManifest.fileName)"
        )
        let removed = CatalogRemoval(
            id: "\(repository.id)/\(folder)/\(remote.name)",
            reason: "Delisted",
            critical: false
        )
        let catalog = try await load([], removed: [removed], in: context)
        catalog.query = widget
        catalog.kind = .widget
        catalog.category = .other
        catalog.onlyInstalled = true
        catalog.onlyUpdates = true

        let browsed = await catalog.addRepository(remote.address, session: remote.session)

        let survivorID = "\(repository.id)/\(folder)/\(survivor)"
        XCTAssertTrue(browsed)
        XCTAssertNil(catalog.browseProblem)
        XCTAssertEqual(catalog.query, repository.id)
        XCTAssertNil(catalog.kind)
        XCTAssertNil(catalog.category)
        XCTAssertFalse(catalog.onlyInstalled)
        XCTAssertFalse(catalog.onlyUpdates)
        XCTAssertEqual(catalog.results.map(\.id), [survivorID])
        XCTAssertNil(catalog.listing(removed.id))
    }

    func testABrowseWithOnlyRemovedStylesFailsAndDoesNotRememberTheRepository() async throws {
        let context = try await context()
        let remote = try ShellGitHubStyleBrowseFixture(root: false)
        let repository = try ShellGitHubStyleSource.Repository(remote.address)
        let removed = CatalogRemoval(
            id: "\(repository.id)/\(ShellGitHubStyleSource.folder)/\(remote.name)", reason: "Delisted", critical: false
        )
        let catalog = try await load([], removed: [removed], in: context)

        let browsed = await catalog.addRepository(remote.address, session: remote.session)

        XCTAssertFalse(browsed)
        XCTAssertTrue(try XCTUnwrap(catalog.browseProblem).contains(repository.id))
        XCTAssertFalse(context.service.styles.browsedRepositories.contains(repository))
        XCTAssertTrue(catalog.results.isEmpty)
        XCTAssertNil(catalog.listing(removed.id))
    }
}
