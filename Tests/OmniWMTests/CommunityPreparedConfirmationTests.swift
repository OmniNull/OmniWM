// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    func testALateOfficialInstallKeepsAnotherListingsOpenConfirmation() async throws {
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

        let late = Task { await catalog.requestInstall(withoutProgram) }
        await gate.arrival()
        await catalog.requestInstall(withProgram)
        let programs = ShellGitHubStyleBrowseFixture.programFiles.filter(\.executable).map(\.path)
        XCTAssertEqual(catalog.confirmingInstall, withProgram)
        XCTAssertEqual(catalog.programs(confirming: withProgram), programs)

        await gate.open()
        await late.value

        XCTAssertEqual(catalog.status(of: withoutProgram), .installed)
        XCTAssertEqual(catalog.confirmingInstall, withProgram)
        XCTAssertEqual(catalog.prepared?.listing, withProgram)
        await catalog.install(withProgram)
        XCTAssertNil(catalog.prepared)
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

        await catalog.requestInstall(open)
        await catalog.requestInstall(other)

        XCTAssertEqual(catalog.confirmingInstall, open)
        XCTAssertEqual(catalog.prepared?.listing, open)
        await catalog.install(other)
        XCTAssertEqual(catalog.status(of: other), .available)
        XCTAssertEqual(catalog.confirmingInstall, open)
        XCTAssertEqual(catalog.prepared?.listing, open)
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
