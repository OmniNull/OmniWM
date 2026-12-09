// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    func testCommunityAddedRepositoriesExcludeOfficialsAndKeepOtherReceipts() async throws {
        let context = try await originContext()
        await context.catalog.requestInstall(context.listing)
        await context.catalog.install(context.listing)
        XCTAssertNil(context.catalog.notice)
        let repository = try ShellGitHubStyleSource.Repository(context.remote.address)
        let name = context.listing.name + "-official"
        let official = ShellGitHubStyleSource.officialRepositoryName
        let source = "github:\(official.uppercased())@v\(context.version)"
        try await installCopy(context, named: name, source: source)

        XCTAssertEqual(context.local.configuration.style(name).receipt?.source, source)
        XCTAssertEqual(context.catalog.addedRepositories, [repository])
        XCTAssertEqual(
            try ShellGitHubStyleSource.Repository("https://github.com/\(official)"),
            ShellGitHubStyleSource.Repository(source: source)
        )
    }

    func testCommunityShowsTheCheckedProgramsOnTheInstallAndUpdateSheets() async throws {
        let context = try await originContext(program: true)
        let programs = context.remote.programs
        XCTAssertEqual(context.listing.programs, programs)
        await context.catalog.requestInstall(context.listing)
        XCTAssertEqual(context.catalog.confirmingInstall, context.listing)
        XCTAssertEqual(context.catalog.programs(confirming: context.listing), programs)
        await context.catalog.install(context.listing)
        XCTAssertNil(context.catalog.notice)
        XCTAssertNil(context.catalog.prepared)
        for program in programs {
            XCTAssertTrue(FileManager.default.isExecutableFile(atPath: context.installed.appending(path: program).path))
        }

        let newer = try await publishOffer(context, version: nextVersion(context.version)).listing
        await context.catalog.requestUpdate(newer)
        XCTAssertEqual(context.catalog.pendingUpdate?.programs, programs)
        XCTAssertEqual(context.catalog.status(of: newer), .update(installed: context.version))
        await context.catalog.update(newer, confirmedEdits: false)
        XCTAssertEqual(context.catalog.status(of: newer), .installed)
    }

    func testCommunityShowsTheCheckedProgramsOnTheReplaceSheet() async throws {
        let context = try await originContext(program: true)
        try await installCopy(context, source: "github:another/collection@main")
        await context.catalog.requestReplace(context.listing)
        XCTAssertEqual(context.catalog.confirmingReplace, context.listing)
        XCTAssertEqual(context.catalog.programs(confirming: context.listing), context.remote.programs)
        await context.catalog.replace(context.listing)
        XCTAssertNil(context.catalog.prepared)
        XCTAssertEqual(context.catalog.status(of: context.listing), .installed)
    }

    func testCommunityRestoresDeduplicatesAndDropsGitHubOriginsWithTheirLastStyle() async throws {
        let context = try await originContext()
        let source = trackingSource(context.remote)
        let repository = try XCTUnwrap(ShellGitHubStyleSource.Repository(source: source))
        XCTAssertEqual(repository.id, "\(context.remote.owner)/\(context.remote.repository)")
        XCTAssertEqual(repository.url.absoluteString, context.remote.address)
        XCTAssertEqual(
            ShellGitHubStyleSource.Repository(source: "github:\(repository.id.uppercased())@another@branch"), repository
        )
        XCTAssertNil(ShellGitHubStyleSource.Repository(source: "checkout:/styles"))
        XCTAssertNil(ShellGitHubStyleSource.Repository(source: "github:not-a-repository@main"))
        XCTAssertTrue(context.catalog.addedRepositories.isEmpty)

        let sibling = context.listing.name + "-sibling"
        await context.catalog.requestInstall(context.listing)
        await context.catalog.install(context.listing)
        try await installCopy(context, named: sibling, source: source)
        XCTAssertEqual(context.catalog.addedRepositories, [repository])

        let configuration = ShellConfigurationCoordinator(shellDirectory: context.local.shell)
        try await configuration.ensureLoaded()
        let reopened = styleCatalog(configuration)
        XCTAssertEqual(reopened.addedRepositories, [repository])
        let next = try nextVersion(context.version)
        let offer = try await publishOffer(context, version: next, to: reopened)
        reopened.onlyInstalled = true
        let restored = try offeredStyle(in: reopened, named: context.listing.name)
        XCTAssertEqual(restored.version, next)
        XCTAssertEqual(restored, offer.listing)
        guard case let .style(style) = restored else { return XCTFail("Expected a repository offer") }
        XCTAssertEqual((style.provider as? ShellGitHubStyleSource)?.ref, offer.commit)

        let other = try XCTUnwrap(reopened.results.first { $0.name == sibling })
        guard case .installed = other else { return XCTFail("Expected a fallback for the installed sibling") }
        await reopened.remove(restored)
        XCTAssertEqual(reopened.addedRepositories, [repository])
        await reopened.remove(other)
        XCTAssertTrue(reopened.addedRepositories.isEmpty)
    }

    func testCommunityMatchesGitHubAcrossRefsAndDoesNotDownloadAnEqualVersion() async throws {
        let context = try await originContext()
        let tracking = "github:\(context.remote.owner.uppercased())/\(context.remote.repository.uppercased())@older-ref"
        try await installCopy(context, source: tracking)
        XCTAssertEqual(context.catalog.status(of: context.listing), .installed)
        let same = try await publishOffer(context, version: context.version, edited: true).listing
        XCTAssertEqual(context.catalog.status(of: same), .installed)
        let requests = context.remote.requests

        await context.catalog.requestUpdate(same)

        XCTAssertEqual(context.remote.requests, requests)
        XCTAssertNil(context.catalog.pendingUpdate)
        try assertContents(context.remote.files, in: context.installed)
    }

    func testCommunityAsksBeforeReplacingAnotherRepositoryAndKeepsItsBackup() async throws {
        let context = try await originContext()
        let oldRepository = "another/collection"
        let oldSource = "github:\(oldRepository)@main"
        let marker = try marker(in: context)
        let oldData = marker.data + Data("\n".utf8)
        let oldFiles = context.remote.files.map {
            $0.path == marker.path ? ShellStyleFile(path: $0.path, data: oldData, executable: $0.executable) : $0
        }
        try await installCopy(context, source: oldSource, files: oldFiles)
        XCTAssertEqual(context.catalog.status(of: context.listing), .otherCopy(from: oldRepository))
        XCTAssertEqual(context.listing.repositoryName, "\(context.remote.owner)/\(context.remote.repository)")
        let newer = try await publishOffer(context, version: nextVersion(context.version)).listing
        XCTAssertEqual(context.catalog.status(of: newer), .otherCopy(from: oldRepository))
        let requests = context.remote.requests
        await context.catalog.requestUpdate(newer)
        XCTAssertEqual(context.remote.requests, requests)
        XCTAssertNil(context.catalog.pendingUpdate)

        await context.catalog.requestReplace(context.listing)
        XCTAssertEqual(context.catalog.confirmingReplace, context.listing)
        XCTAssertEqual(try Data(contentsOf: context.installed.appending(path: marker.path)), oldData)
        await context.catalog.replace(context.listing)
        XCTAssertEqual(context.catalog.status(of: context.listing), .installed)
        XCTAssertEqual(try Data(contentsOf: context.installed.appending(path: marker.path)), marker.data)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: context.installed)?.origin, context.remote.styleOrigin)
        let backup = try XCTUnwrap(backupFolders(context.local.shell).first)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: backup)?.source, oldSource)
        XCTAssertEqual(try Data(contentsOf: backup.appending(path: marker.path)), oldData)
        let expected = context.local.shell.appendingPathComponent(ShellStyleInstaller.backupsFolder, isDirectory: true)
            .appendingPathComponent(backup.lastPathComponent, isDirectory: true)
        XCTAssertEqual(backup.resolvingSymlinksInPath(), expected.resolvingSymlinksInPath())
        let notice = try XCTUnwrap(context.catalog.notice)
        XCTAssertTrue(notice.contains(expected.path), notice)
    }

    func testCommunityTreatsAnUnreceiptedStyleAsALocalReplacement() async throws {
        let context = try await originContext()
        await context.catalog.requestInstall(context.listing)
        await context.catalog.install(context.listing)
        let receipt = context.installed.appending(path: ShellStyleInstaller.receiptName)
        try FileManager.default.removeItem(at: receipt)
        try await context.local.configuration.refresh()
        XCTAssertEqual(context.catalog.status(of: context.listing), .otherCopy(from: nil))
        XCTAssertTrue(context.catalog.addedRepositories.isEmpty)

        await context.catalog.requestReplace(context.listing)
        XCTAssertEqual(context.catalog.confirmingReplace, context.listing)
        await context.catalog.replace(context.listing)

        XCTAssertEqual(context.catalog.status(of: context.listing), .installed)
        XCTAssertNotNil(try ShellStyleInstaller.receipt(in: context.installed))
        XCTAssertNil(try ShellStyleInstaller.receipt(in: XCTUnwrap(backupFolders(context.local.shell).first)))
    }

    func testCommunityUpdatesGitHubStylesAndAsksBeforeBackingUpLocalEdits() async throws {
        let context = try await originContext()
        await context.catalog.requestInstall(context.listing)
        await context.catalog.install(context.listing)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: context.installed)?.origin, context.remote.styleOrigin)
        let next = try nextVersion(context.version)
        let newer = try await publishOffer(context, version: next).listing
        XCTAssertEqual(context.catalog.status(of: newer), .update(installed: context.version))
        await context.catalog.requestUpdate(newer)
        XCTAssertNil(context.catalog.pendingUpdate)
        XCTAssertEqual(context.catalog.status(of: newer), .installed)
        let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: context.installed))
        XCTAssertEqual(receipt.version, next)
        XCTAssertEqual(receipt.origin, context.remote.styleOrigin)

        let marker = try marker(in: context)
        let localData = marker.data + Data("\n".utf8)
        try localData.write(to: context.installed.appending(path: marker.path))
        let newest = try await publishOffer(context, version: nextVersion(next)).listing
        let backupsBefore = try backupFolders(context.local.shell)
        await context.catalog.requestUpdate(newest)
        XCTAssertEqual(context.catalog.pendingUpdate?.listing, newest)
        XCTAssertEqual(context.catalog.pendingUpdate?.editedLocally, true)
        XCTAssertEqual(try Data(contentsOf: context.installed.appending(path: marker.path)), localData)
        XCTAssertEqual(try backupFolders(context.local.shell), backupsBefore)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: context.installed)?.version, next)

        await context.catalog.update(newest, confirmedEdits: true)

        XCTAssertEqual(context.catalog.status(of: newest), .installed)
        let created = try backupFolders(context.local.shell).filter { !backupsBefore.contains($0) }
        let backup = try XCTUnwrap(created.first)
        XCTAssertEqual(try Data(contentsOf: backup.appending(path: marker.path)), localData)
    }

    func testCommunityUpdateRecordsTheOriginForAnOlderGitHubReceipt() async throws {
        let context = try await originContext()
        try await installCopy(context, source: trackingSource(context.remote))
        XCTAssertNil(try XCTUnwrap(ShellStyleInstaller.receipt(in: context.installed)).origin)
        let version = try nextVersion(context.version)
        let newer = try await publishOffer(context, version: version).listing

        await context.catalog.requestUpdate(newer)

        let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: context.installed))
        XCTAssertEqual(receipt.version, version)
        XCTAssertEqual(receipt.origin, context.remote.styleOrigin)
    }

    func testAFailedCommunityGitHubDownloadKeepsInstalledFilesAndTheReceiptUntouched() async throws {
        let context = try await originContext()
        await context.catalog.requestInstall(context.listing)
        await context.catalog.install(context.listing)
        let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: context.installed))
        let newer = try await publishOffer(context, version: nextVersion(context.version))
        let missing = try XCTUnwrap(context.remote.files.last)
        context.remote.reply(Data(), at: "\(newer.raw)/\(missing.path)", status: 404)

        await context.catalog.requestUpdate(newer.listing)

        XCTAssertNotNil(context.catalog.notice)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: context.installed), receipt)
        try assertContents(context.remote.files, in: context.installed)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: context.local.shell.appending(path: ShellStyleInstaller.backupsFolder).path
        ))
        XCTAssertFalse(
            try FileManager.default.contentsOfDirectory(atPath: context.local.shell.path)
                .contains { $0.hasPrefix(".install-") }
        )
    }

    func testAnActiveCommunityGitHubUpdateKeepsProfileSettingsAndUnsavedEditorText() async throws {
        let context = try await originContext()
        context.local.editor.attach(SettingsNavigationModel())
        await context.catalog.requestInstall(context.listing)
        await context.catalog.install(context.listing)
        await context.catalog.use(context.listing)
        let selected = await context.local.editor.selectStyle(context.listing.name)
        XCTAssertTrue(selected)
        try await context.local.configuration.setWidgetValue(
            .string("#123456FF"), widget: "omniwm", key: "iconColor", profile: context.listing.name
        )
        await context.local.editor.reload()
        let draft = await dirtyText(context.local.editor, value: "#654321FF")
        let draftBefore = context.local.editor.draft(draft)
        XCTAssertTrue(context.local.editor.hasUnsavedChanges)
        let settings = context.local.shell.appending(path: "shell.luau")
        let saved = try Data(contentsOf: settings)
        let next = try nextVersion(context.version)
        let newer = try await publishOffer(context, version: next).listing

        await context.catalog.requestUpdate(newer)
        await context.local.editor.reload()

        XCTAssertEqual(context.local.configuration.config.profile, context.listing.name)
        XCTAssertEqual(context.local.editor.snapshot?.style.manifest?.version, next)
        XCTAssertEqual(context.local.editor.draft(draft), draftBefore)
        XCTAssertTrue(context.local.editor.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: settings), saved)
        await context.catalog.remove(newer)
        XCTAssertNotNil(context.catalog.notice)
        XCTAssertEqual(context.local.editor.pendingTransition, .style(ShellDefaults.profile))
        XCTAssertTrue(FileManager.default.fileExists(atPath: context.installed.path))
    }
}

extension ShellDesktopEditorTests {
    private struct CommunityStyleContext {
        let local: Fixture
        let remote: ShellGitHubStyleBrowseFixture
        let catalog: CommunityCatalog
        let listing: CommunityListing
        let version: String

        var installed: URL {
            local.shell.appending(path: listing.name)
        }
    }

    private struct PublishedCommunityStyleOffer {
        let listing: CommunityListing
        let commit: String
        let raw: String
    }

    private func originContext(program: Bool = false) async throws -> CommunityStyleContext {
        let local = try await fixture()
        let remote = try githubFixture(program: program)
        let catalog = styleCatalog(local.configuration)
        await catalog.addRepository(remote.address, session: remote.session)
        let listing = try offeredStyle(in: catalog, named: remote.name)
        return try CommunityStyleContext(
            local: local, remote: remote, catalog: catalog, listing: listing, version: XCTUnwrap(listing.version)
        )
    }

    private func installCopy(
        _ context: CommunityStyleContext, named name: String? = nil, source: String,
        files local: [ShellStyleFile]? = nil
    ) async throws {
        var files = local ?? context.remote.files
        if let name {
            files.removeAll { $0.path == ShellStyleManifest.fileName }
            files.append(ShellStyleFile(
                path: ShellStyleManifest.fileName,
                data: ShellGitHubStyleBrowseFixture.manifest(name: name), executable: false
            ))
        }
        let payload = ShellStylePayload(name: name ?? context.listing.name, source: source, files: files)
        let previous = try await context.local.configuration.installStyle(payload, replacing: false)
        XCTAssertNil(previous)
    }

    private func marker(in context: CommunityStyleContext) throws -> ShellStyleFile {
        try XCTUnwrap(context.remote.files.first { $0.path.hasPrefix("lib/") })
    }

    private func publishOffer(
        _ context: CommunityStyleContext, version: String, edited: Bool = false, to catalog: CommunityCatalog? = nil
    ) async throws -> PublishedCommunityStyleOffer {
        let remote = context.remote
        let commit = remote.commit + "-" + version
        let tree = remote.rootTree + "-" + version
        let raw = remote.raw.replacingOccurrences(of: remote.commit, with: commit)
        try remote.reply(["sha": commit, "commit": ["tree": ["sha": tree]]], at: remote.commitURL)
        for file in remote.files {
            var data = file.data
            if file.path == ShellStyleManifest.fileName {
                data = revisedManifest(data, replacing: context.version, with: version)
            } else if edited {
                data += Data("\n".utf8)
            }
            remote.reply(data, at: "\(raw)/\(file.path)")
        }
        let items = remote.files.map {
            remote.item(path: $0.path, mode: $0.executable ? "100755" : "100644")
        }
        try remote.reply(["tree": items, "truncated": false], at: "\(remote.api)/git/trees/\(tree)?recursive=1")
        let destination = catalog ?? context.catalog
        await destination.addRepository(remote.address, session: remote.session)
        return try PublishedCommunityStyleOffer(
            listing: offeredStyle(in: destination, named: remote.name), commit: commit, raw: raw
        )
    }

    private func backupFolders(_ shell: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: shell.appending(path: ShellStyleInstaller.backupsFolder), includingPropertiesForKeys: nil
        ).sorted { $0.path < $1.path }
    }
}
