// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import UniformTypeIdentifiers
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    private func trial(_ fetch: @escaping @Sendable (CommunityStyleOffer) async throws -> ShellStylePayload) -> (
        trial: CommunityTrial, parent: URL
    ) {
        let parent = FileManager.default.temporaryDirectory.appending(path: "CommunityTrial-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: parent) }
        return (CommunityTrial(parent: parent, fetch: fetch), parent)
    }

    private func offer(_ name: String, isOfficial: Bool = true) throws -> CommunityStyleOffer {
        let source = ShellStyleRepository(folder: ShellStyleFixture.directory)
        let listing = try XCTUnwrap(source.styles().first { $0.name == name })
        return CommunityStyleOffer(
            listing: listing, provider: source, repositoryName: ShellGitHubStyleSource.officialRepositoryName,
            path: "styles/\(name)", official: isOfficial
        )
    }

    func testEveryStyleOfOursHasItsBlock() async throws {
        let sources = try ShellStyleRepository(folder: ShellStyleFixture.directory).styles()
        XCTAssertEqual(Set(sources.map(\.name)), Set(CommunityLook.styles.map(\.key)))
        if ProcessInfo.processInfo.environment["OMNIWM_BLOCK_PICTURES"] != nil {
            let shell = FileManager.default.temporaryDirectory.appending(path: "Blocks-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: shell) }
            try ShellStyleFixture.prepare(into: shell)
            let configuration = ShellConfigurationCoordinator(shellDirectory: shell)
            for style in sources { try await drawBlock(of: style, with: configuration) }
        }
        for style in sources {
            let sizes = try [false, true].map { isDark in
                let url = style.blockPicture(dark: isDark)
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil), url.path)
                let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil), url.path)
                return CGSize(width: image.width, height: image.height)
            }
            XCTAssertEqual(sizes[0], sizes[1], style.name)
            XCTAssertEqual(sizes[0].height > sizes[0].width, style.manifest.tags.contains("vertical"), style.name)
        }
    }

    private func drawBlock(
        of style: ShellStyleListing, with configuration: ShellConfigurationCoordinator
    ) async throws {
        let config = try await configuration.previewConfig(profile: style.name)
        let settings = WorkspaceBarSettings()
        let look = ShellSettingsPreview.style(settings: settings, config: config)
        let isBar = !(config.leading + config.center + config.trailing).isEmpty
        let scale: CGFloat = 3, length = 480 * scale
        for isDark in [false, true] {
            let image = try await ShellSettingsPreview.render(.init(
                config: config, surface: isBar ? .bar : .island(expanded: false), style: look, scale: scale,
                dark: isDark, fullWidth: config.barOverride?.settings.fullWidth ?? settings.fullWidth,
                sourceGeneration: 0
            ))
            let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            let start = whole.intersection(CGRect(x: 0, y: 0, width: length, height: length))
            let end = whole.intersection(CGRect(
                x: whole.width - length, y: 0, width: length, height: CommunityDraftBar.thickness * scale
            ))
            let url = style.blockPicture(dark: isDark)
            let picture = try XCTUnwrap(image.cropping(to: isBar ? start : end))
            let file = try XCTUnwrap(CGImageDestinationCreateWithURL(
                url as CFURL,
                UTType.heic.identifier as CFString,
                1,
                nil
            ))
            CGImageDestinationAddImage(
                file,
                picture,
                [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary
            )
            XCTAssertTrue(CGImageDestinationFinalize(file), url.path)
        }
    }

    func testTryingEveryStyleOfOursLeavesTheShellFolderAlone() async throws {
        let local = try await fixture(style: ShellDefaults.profile)
        let names = try ShellStyleFixture.names()
        for name in names { try FileManager.default.removeItem(at: local.shell.appending(path: name)) }
        try await local.configuration.refresh()
        let before = try FileManager.default.subpathsOfDirectory(atPath: local.shell.path)
        let catalog = styleCatalog(
            local.configuration, official: ShellStyleRepository(folder: ShellStyleFixture.directory)
        )
        await catalog.load()
        let (trial, _) = trial { try await CommunityCatalog.fetchStyle($0).payload }
        let store = CommunityStore(catalog: catalog, desktop: local.editor, makeTrial: { trial })
        let place = CommunityStore.Surroundings(isDark: true, scale: 1)
        let own = try await store.picture(of: store.draft, in: place)
        var pictures = try [XCTUnwrap(own)]
        for name in names {
            var draft = CommunityDraft()
            draft.toggle(try offeredStyle(in: catalog, named: name))
            let drawn = try await store.picture(of: draft, in: place)
            let picture = try XCTUnwrap(drawn, name)
            XCTAssertEqual(picture.isVertical, try offeredStyle(in: catalog, named: name).isAtTheSide, name)
            XCTAssertFalse(pictures.contains(picture), name)
            pictures.append(picture)
        }
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: local.shell.path), before)
        XCTAssertEqual(local.configuration.config.profile, ShellDefaults.profile)
    }

    func testATrialRefusesOtherPeopleAndPrograms() async throws {
        let withProgram = ShellStyleFile(path: "bin/helper", data: Data("#!".utf8), executable: true)
        let (trial, _) = trial { offer in
            let payload = try await CommunityCatalog.fetchStyle(offer).payload
            return ShellStylePayload(name: payload.name, source: payload.source, files: payload.files + [withProgram])
        }
        for offer in try [offer("lake", isOfficial: false), offer("lake")] {
            do {
                _ = try await trial.config(for: offer)
                XCTFail("Tried \(offer.id)")
            } catch let error as ShellStyleInstaller.Failure {
                XCTAssertFalse(error.localizedDescription.isEmpty)
            }
        }
    }

    func testAFinishedTrialLeavesNothingBehind() async throws {
        let (trial, parent) = trial { try await CommunityCatalog.fetchStyle($0).payload }
        _ = try await trial.config(for: offer("sakura"))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: parent.path).isEmpty)
        await trial.finish()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: parent.path), [])
    }

    func testQuittingWaitsForEveryEndedTrial() async throws {
        let (first, firstParent) = trial { try await CommunityCatalog.fetchStyle($0).payload }
        let (second, secondParent) = trial { try await CommunityCatalog.fetchStyle($0).payload }
        for trial in [first, second] { _ = try await trial.config(for: offer("sakura")) }
        first.end()
        second.end()
        await CommunityTrial.allEnded()
        for parent in [firstParent, secondParent] {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: parent.path), [])
        }
    }

    func testFinishingATrialStopsItsDownload() async throws {
        let started = expectation(description: "The download runs")
        let (trial, _) = trial { _ in
            started.fulfill()
            for await _ in AsyncStream<Void>.makeStream().stream {}
            throw CancellationError()
        }
        let offer = try offer("sakura")
        let config = Task { try await trial.config(for: offer) }
        await fulfillment(of: [started], timeout: failureBound)
        await trial.finish()
        let result = await config.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertFalse(trial.has(offer))
    }

    func testATrialFetchesOnceAndAsksAgainAfterAFailure() async throws {
        let fetches = Fetches()
        let (trial, _) = trial { offer in
            if await fetches.next() == 1 { throw URLError(.timedOut) }
            return try await CommunityCatalog.fetchStyle(offer).payload
        }
        let offer = try offer("sakura")
        do {
            _ = try await trial.config(for: offer)
            XCTFail("The first try has no connection")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
        }
        let first = try await trial.config(for: offer), again = try await trial.config(for: offer)
        XCTAssertEqual(first, again)
        XCTAssertEqual(first.profile, "sakura")
        let count = await fetches.count
        XCTAssertEqual(count, 2)
    }
}

private actor Fetches {
    private(set) var count = 0

    func next() -> Int {
        count += 1
        return count
    }
}
