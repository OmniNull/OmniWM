// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    func testACancelledOfficialDownloadCannotReplaceAnotherListingsOpenReview() async throws {
        let local = try await fixture()
        let gate = CommunityPayloadGate()
        let program = "program-style", plain = "plain-style"
        let source = GatedCommunityStyleSource(
            payloads: [
                program: gatedPayload(program, extra: ShellGitHubStyleBrowseFixture.programFiles),
                plain: gatedPayload(plain)
            ],
            gated: plain, gate: gate
        )
        let catalog = styleCatalog(local.configuration, official: source)
        await catalog.load()
        let withProgram = try offeredStyle(in: catalog, named: program)
        let withoutProgram = try offeredStyle(in: catalog, named: plain)
        XCTAssertTrue(withProgram.isOfficial)
        XCTAssertTrue(withoutProgram.isOfficial)

        let late = Task { _ = await catalog.requestReview([withoutProgram]) }
        await gate.arrival()
        XCTAssertFalse(catalog.confirmationSlotIsFree)
        catalog.cancelReview()
        await catalog.requestReview([withProgram])
        let programs = ShellGitHubStyleBrowseFixture.programFiles.filter(\.executable).map(\.path)
        let review = try XCTUnwrap(catalog.review)
        XCTAssertEqual(review.items.filter(\.needsApproval).map(\.listing), [withProgram])
        let item = try XCTUnwrap(review.items.first)
        XCTAssertEqual(item.programs, programs)
        XCTAssertTrue(item.facts.contains { $0.tone == .warning && $0.text.contains("full rights") })

        await gate.open()
        await late.value

        XCTAssertEqual(catalog.status(of: withoutProgram), .available)
        XCTAssertEqual(catalog.review?.id, review.id)
        XCTAssertEqual(catalog.review?.items.first?.programs, programs)
        let outcomes = await catalog.install(review, approved: [withProgram.id])
        XCTAssertEqual(outcomes, [withProgram.id: .installed])
        XCTAssertTrue(catalog.confirmationSlotIsFree)
        XCTAssertEqual(catalog.status(of: withProgram), .installed)
        for path in programs {
            XCTAssertTrue(FileManager.default.isExecutableFile(
                atPath: local.shell.appending(path: "\(program)/\(path)").path
            ))
        }
    }

    func testAConfirmationPreparedWhileAnotherIsOpenDoesNotReplaceIt() async throws {
        let local = try await fixture()
        let first = "first-style", second = "second-style"
        let source = GatedCommunityStyleSource(
            payloads: [
                first: gatedPayload(first, extra: ShellGitHubStyleBrowseFixture.programFiles),
                second: gatedPayload(second, extra: ShellGitHubStyleBrowseFixture.programFiles)
            ],
            gated: nil, gate: CommunityPayloadGate()
        )
        let catalog = styleCatalog(local.configuration, official: source)
        await catalog.load()
        let open = try offeredStyle(in: catalog, named: first)
        let other = try offeredStyle(in: catalog, named: second)

        await catalog.requestReview([open])
        let review = try XCTUnwrap(catalog.review)
        await catalog.requestReview([other])

        XCTAssertEqual(catalog.review?.id, review.id)
        XCTAssertEqual(review.items.map(\.listing), [open])
        let otherReview = await catalog.prepareReview([other])
        XCTAssertEqual(otherReview.items.map(\.listing), [other])
        let wrong = await catalog.install(otherReview, approved: [other.id])
        XCTAssertTrue(wrong.isEmpty)
        XCTAssertEqual(catalog.status(of: other), .available)
        XCTAssertEqual(catalog.review?.id, review.id)
        XCTAssertEqual(catalog.review?.items.map(\.listing), [open])
    }

    func testASecondPickCannotReplaceTheDraftBeingPrepared() async throws {
        let local = try await fixture()
        let gate = CommunityPayloadGate()
        let first = "with-program", other = "other-style"
        let source = GatedCommunityStyleSource(
            payloads: [
                first: gatedPayload(first, extra: ShellGitHubStyleBrowseFixture.programFiles),
                other: gatedPayload(other)
            ],
            gated: first, gate: gate
        )
        let catalog = styleCatalog(local.configuration, official: source)
        await catalog.load()
        let store = CommunityStore(catalog: catalog, desktop: local.editor)
        let chosen = try offeredStyle(in: catalog, named: first)
        let second = try offeredStyle(in: catalog, named: other)
        let preparing = Task { await store.use(chosen) }
        await gate.arrival()
        await store.use(second)
        await gate.open()
        await preparing.value

        XCTAssertEqual(store.question?.items.map(\.listing), [chosen])
        XCTAssertEqual(store.pending?.picks, [chosen.id])
        store.cancelReview()
        XCTAssertEqual(catalog.status(of: chosen), .available)
        XCTAssertEqual(catalog.status(of: second), .available)
    }

    private func gatedPayload(_ name: String, extra: [ShellStyleFile] = []) -> ShellStylePayload {
        ShellStylePayload(name: name, source: GatedCommunityStyleSource.address, files: [
            ShellStyleFile(
                path: ShellStyleManifest.fileName, data: ShellGitHubStyleBrowseFixture.manifest(name: name),
                executable: false
            ),
            ShellStyleFile(path: "shell.luau", data: Data("return { workspaceBar = {} }\n".utf8), executable: false)
        ] + extra)
    }
}

private actor CommunityPayloadGate {
    private var waiting: CheckedContinuation<Void, Never>?
    private var arrived: CheckedContinuation<Void, Never>?
    private var hasArrived = false
    private var isOpen = false

    func pass() async {
        hasArrived = true
        arrived?.resume()
        arrived = nil
        guard !isOpen else { return }
        await withCheckedContinuation { waiting = $0 }
    }

    func arrival() async {
        guard !hasArrived else { return }
        await withCheckedContinuation { arrived = $0 }
    }

    func open() {
        isOpen = true
        waiting?.resume()
        waiting = nil
    }
}

private struct GatedCommunityStyleSource: ShellStyleSource {
    static let address = "checkout:/gated-styles"

    let payloads: [String: ShellStylePayload]
    let gated: String?
    let gate: CommunityPayloadGate

    var source: String {
        Self.address
    }

    func styles() throws -> [ShellStyleListing] {
        try payloads.keys.sorted().map { name in
            try ShellStyleListing(
                name: name, manifest: ShellStyleManifest.parse(ShellGitHubStyleBrowseFixture.manifest(name: name)),
                folder: URL(fileURLWithPath: "/gated-styles/\(name)", isDirectory: true)
            )
        }
    }

    func payload(for listing: ShellStyleListing) async throws -> ShellStylePayload {
        if listing.name == gated { await gate.pass() }
        guard let payload = payloads[listing.name]
        else { throw ShellStyleInstaller.Failure("\(listing.name) is missing") }
        return payload
    }
}
