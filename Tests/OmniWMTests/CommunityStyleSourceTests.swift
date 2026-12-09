// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import Synchronization
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    func testCommunityReplacesUsesAndRemovesAStyleWhileTheEditorFollows() async throws {
        let local = try await fixture()
        let source = ShellStyleRepository(folder: ShellStyleFixture.directory)
        let catalog = styleCatalog(local.configuration, official: source)
        local.editor.attach(SettingsNavigationModel())
        await catalog.load()
        XCTAssertNil(catalog.problem)
        let style = try offeredStyle(in: catalog, named: local.editor.selectedStyle)
        XCTAssertTrue(style.isOfficial)
        XCTAssertEqual(catalog.status(of: style), .otherCopy(from: nil))

        await catalog.requestReplace(style)
        XCTAssertEqual(catalog.confirmingReplace, style)
        await catalog.replace(style)
        XCTAssertEqual(catalog.status(of: style), .installed)
        XCTAssertTrue(try XCTUnwrap(catalog.notice).contains(ShellStyleInstaller.backupsFolder))

        await catalog.use(style)
        XCTAssertTrue(catalog.isActive(style))
        await catalog.remove(style)
        XCTAssertEqual(local.configuration.config.profile, ShellDefaults.profile)
        XCTAssertEqual(local.editor.selectedStyle, ShellDefaults.profile)
        XCTAssertEqual(local.editor.snapshot?.config.profile, ShellDefaults.profile)
        XCTAssertEqual(catalog.status(of: style), .available)
        XCTAssertNotNil(try document(local)["profiles"]?[style.name]?["workspaceBar"])
    }

    func testADevelopmentCheckoutStyleWithAProgramIsLabeledAndShowsItOnTheSheet() async throws {
        let local = try await fixture()
        let root = local.shell.deletingLastPathComponent().appending(path: "checkout-programs")
        let style = root.appending(path: local.editor.selectedStyle, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: ShellStyleFixture.source(local.editor.selectedStyle), to: style)
        for file in ShellGitHubStyleBrowseFixture.programFiles {
            let url = style.appending(path: file.path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try file.data.write(to: url)
            if file.executable { XCTAssertEqual(chmod(url.path, S_IRWXU), 0) }
        }
        let catalog = styleCatalog(local.configuration, official: ShellStyleRepository(folder: root))
        await catalog.load()
        let listing = try offeredStyle(in: catalog, named: local.editor.selectedStyle)
        let programs = ShellGitHubStyleBrowseFixture.programFiles.filter(\.executable).map(\.path)
        XCTAssertTrue(listing.isOfficial)
        XCTAssertEqual(listing.programs, programs)

        await catalog.requestReplace(listing)
        XCTAssertEqual(catalog.confirmingReplace, listing)
        XCTAssertEqual(catalog.programs(confirming: listing), programs)
        await catalog.replace(listing)

        XCTAssertNil(catalog.prepared)
        XCTAssertEqual(catalog.status(of: listing), .installed)
    }

    func testAReleaseTagStyleWithAProgramIsRefusedBeforeItsSheet() async throws {
        let local = try await fixture()
        let remote = try githubFixture(root: false, program: true)
        let official = ShellGitHubStyleSource(
            owner: remote.owner, repository: remote.repository, ref: remote.commit, session: remote.session
        )
        let catalog = styleCatalog(local.configuration, official: official)
        await catalog.load()
        let listing = try offeredStyle(in: catalog, named: remote.name)
        XCTAssertTrue(listing.isOfficial)
        XCTAssertEqual(listing.programs, [])

        await catalog.requestInstall(listing)

        XCTAssertNil(catalog.confirmingInstall)
        XCTAssertNil(catalog.prepared)
        XCTAssertTrue(try XCTUnwrap(catalog.notice).contains("official styles never include programs"))
        XCTAssertEqual(catalog.status(of: listing), .available)
    }

    func testCommunityCheckoutUpdatesUnchangedFilesAndAsksBeforeReplacingLocalEdits() async throws {
        let local = try await fixture()
        let root = local.shell.deletingLastPathComponent().appending(path: "checkout-styles")
        let revision = root.appending(path: local.editor.selectedStyle, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: ShellStyleFixture.source(local.editor.selectedStyle), to: revision)
        let catalog = styleCatalog(local.configuration, official: ShellStyleRepository(folder: root))
        await catalog.load()
        var style = try offeredStyle(in: catalog, named: local.editor.selectedStyle)
        await catalog.requestReplace(style)
        await catalog.replace(style)
        XCTAssertEqual(catalog.status(of: style), .installed)

        let offeredManifest = revision.appending(path: ShellStyleManifest.fileName)
        let firstVersion = try XCTUnwrap(style.version)
        let secondVersion = try advanceManifest(at: offeredManifest)
        await catalog.reload()
        style = try offeredStyle(in: catalog, named: style.name)
        XCTAssertEqual(catalog.status(of: style), .update(installed: firstVersion))
        await catalog.requestUpdate(style)
        XCTAssertNil(catalog.pendingUpdate)
        XCTAssertEqual(local.configuration.style(style.name).receipt?.version, secondVersion)
        XCTAssertTrue(try XCTUnwrap(catalog.notice).contains(ShellStyleInstaller.backupsFolder))

        let installed = local.shell.appending(path: style.name).appending(path: ShellStyleManifest.fileName)
        let edited = try Data(contentsOf: installed) + Data("\n".utf8)
        try edited.write(to: installed)
        _ = try advanceManifest(at: offeredManifest)
        await catalog.reload()
        style = try offeredStyle(in: catalog, named: style.name)
        await catalog.requestUpdate(style)
        XCTAssertEqual(catalog.pendingUpdate?.listing, style)
        XCTAssertEqual(catalog.pendingUpdate?.editedLocally, true)
        XCTAssertEqual(try Data(contentsOf: installed), edited)
    }

    func testCommunityKeepsAStyleWhoseEditsAreUnsaved() async throws {
        let local = try await fixture()
        let catalog = styleCatalog(
            local.configuration,
            official: ShellStyleRepository(folder: ShellStyleFixture.directory)
        )
        local.editor.attach(SettingsNavigationModel())
        await catalog.load()
        let style = try offeredStyle(in: catalog, named: local.editor.selectedStyle)
        _ = await dirtyText(local.editor)
        let activeProfile = local.configuration.config.profile

        await catalog.remove(style)

        XCTAssertNotNil(catalog.notice)
        XCTAssertEqual(local.editor.selectedStyle, style.name)
        XCTAssertEqual(local.editor.pendingTransition, .style(activeProfile))
        XCTAssertTrue(FileManager.default.fileExists(atPath: local.shell.appending(path: style.name).path))
    }

    func testCommunityGitHubBrowseWritesNothingUntilInstallAndUsesTheExistingInstaller() async throws {
        let local = try await fixture()
        let remote = try githubFixture()
        let catalog = styleCatalog(local.configuration)
        let before = try FileManager.default.contentsOfDirectory(atPath: local.shell.path).sorted()
        let settings = local.shell.appending(path: "shell.luau")
        let savedSettings = try Data(contentsOf: settings)

        await catalog.addRepository(remote.address, session: remote.session)

        XCTAssertFalse(catalog.browsing)
        XCTAssertNil(catalog.browseProblem)
        let listing = try offeredStyle(in: catalog, named: remote.name)
        XCTAssertEqual(listing.repositoryName, "\(remote.owner)/\(remote.repository)")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: local.shell.path).sorted(), before)
        XCTAssertEqual(try Data(contentsOf: settings), savedSettings)

        let installed = local.shell.appending(path: listing.name)
        await catalog.requestInstall(listing)
        XCTAssertEqual(catalog.confirmingInstall, listing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.path))
        await catalog.install(listing)
        XCTAssertNil(catalog.notice)
        XCTAssertEqual(catalog.status(of: listing), .installed)
        XCTAssertEqual(try Data(contentsOf: settings), savedSettings)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: installed)?.source, trackingSource(remote))
        try assertContents(remote.files, in: installed)
        await catalog.use(listing)
        XCTAssertNil(catalog.notice)
        XCTAssertTrue(catalog.isActive(listing))
    }

    func testLeavingCommunityGitHubBrowseCancelsTheRequestAndDoesNotAddItsSource() async throws {
        let local = try await fixture()
        let catalog = styleCatalog(local.configuration)
        let held = heldGitHub()
        let load = Task { await catalog.addRepository(held.address, session: held.session) }
        await fulfillment(of: [held.started], timeout: Self.githubRequestDeadline)
        catalog.cancelBrowse()
        let added = await load.value
        XCTAssertFalse(added)
        await fulfillment(of: [held.stopped], timeout: Self.githubRequestDeadline)
        XCTAssertTrue(catalog.results.isEmpty)
        XCTAssertNil(catalog.browseProblem)
        XCTAssertFalse(catalog.browsing)
    }

    func testANewerCommunityGitHubBrowseOwnsTheResultAfterCancellingTheOldLoad() async throws {
        let local = try await fixture()
        let catalog = styleCatalog(local.configuration)
        let held = heldGitHub()
        let old = Task { await catalog.addRepository(held.address, session: held.session) }
        await fulfillment(of: [held.started], timeout: Self.githubRequestDeadline)
        let remote = try githubFixture()
        let added = await catalog.addRepository(remote.address, session: remote.session)
        XCTAssertTrue(added)
        let oldAdded = await old.value
        XCTAssertFalse(oldAdded)
        await fulfillment(of: [held.stopped], timeout: Self.githubRequestDeadline)
        XCTAssertEqual(catalog.results.compactMap(\.repositoryName), ["\(remote.owner)/\(remote.repository)"])
        XCTAssertNil(catalog.browseProblem)
        XCTAssertFalse(catalog.browsing)
    }

    func testAnInvalidCommunityGitHubURLCanBeCorrectedInTheSameBrowse() async throws {
        let local = try await fixture()
        let catalog = styleCatalog(local.configuration)
        let remote = try githubFixture()
        await catalog.addRepository("https://example.com/\(remote.owner)/\(remote.repository)", session: remote.session)
        XCTAssertNotNil(catalog.browseProblem)
        XCTAssertTrue(catalog.results.isEmpty)
        XCTAssertFalse(catalog.browsing)
        XCTAssertTrue(remote.requests.isEmpty)

        await catalog.addRepository(remote.address, session: remote.session)

        XCTAssertNil(catalog.browseProblem)
        XCTAssertFalse(catalog.browsing)
        XCTAssertEqual(catalog.results.map(\.name), [remote.name])
    }
}

extension ShellDesktopEditorTests {
    private static var githubRequestDeadline: TimeInterval {
        20
    }

    private struct HeldGitHubRequest {
        let address = "https://github.com/author/held"
        let session: URLSession
        let started: XCTestExpectation
        let stopped: XCTestExpectation
    }

    func styleCatalog(
        _ configuration: ShellConfigurationCoordinator, official: (any ShellStyleSource)? = nil
    ) -> CommunityCatalog {
        CommunityCatalog(
            configuration: configuration,
            source: nil,
            service: CommunityCatalogService(),
            officialSource: official
        )
    }

    func offeredStyle(in catalog: CommunityCatalog, named name: String) throws -> CommunityListing {
        try XCTUnwrap(catalog.results.first {
            if case .style = $0 { return $0.name == name }
            return false
        })
    }

    func githubFixture(root: Bool = true, program: Bool = false) throws -> ShellGitHubStyleBrowseFixture {
        let remote = try ShellGitHubStyleBrowseFixture(root: root, program: program)
        addTeardownBlock { remote.session.invalidateAndCancel() }
        return remote
    }

    func trackingSource(_ remote: ShellGitHubStyleBrowseFixture) -> String {
        "github:\(remote.owner)/\(remote.repository)@\(remote.branch)"
    }

    func assertContents(_ files: [ShellStyleFile], in folder: URL) throws {
        for file in files {
            XCTAssertEqual(try Data(contentsOf: folder.appending(path: file.path)), file.data, file.path)
        }
    }

    func nextVersion(_ version: String) throws -> String {
        var components = version.split(separator: ".").compactMap { Int($0) }
        let last = try XCTUnwrap(components.indices.last)
        components[last] += 1
        return components.map(String.init).joined(separator: ".")
    }

    private func advanceManifest(at path: URL) throws -> String {
        let data = try Data(contentsOf: path)
        let current = try ShellStyleManifest.parse(data).version
        let next = try nextVersion(current)
        try revisedManifest(data, replacing: current, with: next).write(to: path)
        return next
    }

    func revisedManifest(_ data: Data, replacing version: String, with next: String) -> Data {
        Data(
            String(decoding: data, as: UTF8.self)
                .replacingOccurrences(of: "version = \"\(version)\"", with: "version = \"\(next)\"").utf8
        )
    }

    private func heldGitHub() -> HeldGitHubRequest {
        let started = expectation(description: "GitHub metadata request started")
        let stopped = expectation(description: "GitHub metadata request cancelled")
        HeldCommunityGitHub.callbacks
            .withLock { $0 = .init(started: { started.fulfill() }, stopped: { stopped.fulfill() }) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeldCommunityGitHub.self]
        let session = URLSession(configuration: configuration)
        addTeardownBlock { session.invalidateAndCancel() }
        return HeldGitHubRequest(session: session, started: started, stopped: stopped)
    }
}

private final class HeldCommunityGitHub: URLProtocol {
    struct Callbacks: Sendable {
        var started: @Sendable () -> Void = {}
        var stopped: @Sendable () -> Void = {}
    }

    static let callbacks = Mutex(Callbacks())
    private let active = Mutex(Callbacks())

    override static func canInit(with _: URLRequest) -> Bool {
        true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let callbacks = Self.callbacks.withLock { $0 }
        active.withLock { $0 = callbacks }
        callbacks.started()
    }

    override func stopLoading() {
        active.withLock { $0.stopped }()
    }
}
