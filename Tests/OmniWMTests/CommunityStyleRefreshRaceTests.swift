// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import Synchronization
import XCTest

extension CommunityCatalogTests {
    func testInitialCommunityLoadKeepsTheNewerSnapshotFromAnOverlappingBrowse() async throws {
        let local = try await context()
        let remote = try ShellGitHubStyleBrowseFixture()
        let repository = try ShellGitHubStyleSource.Repository(remote.address)
        let held = try ShellGitHubStyleSource.Repository("https://github.com/\(remote.owner)/held-\(remote.repository)")
        let catalog = CommunityCatalog(
            configuration: local.configuration, source: nil, service: local.service, officialSource: nil
        )
        let oldRequest = expectation(description: "Initial load requests A's old manifest")
        let heldRequest = expectation(description: "Initial load requests B's metadata")
        let oldManifest = try styleManifest(firstVersion)
        ObservedCommunityStyleRequest.responses.withLock {
            $0 = [
                "\(remote.raw)/\(ShellStyleManifest.fileName)": .init(started: oldRequest, data: oldManifest),
                "https://api.github.com/repos/\(held.id)": .init(started: heldRequest, data: nil)
            ]
        }
        let session = observedStyleSession(basedOn: remote)
        let heldSession = observedStyleSession(basedOn: remote)
        defer {
            session.invalidateAndCancel()
            heldSession.invalidateAndCancel()
            remote.session.invalidateAndCancel()
            ObservedCommunityStyleRequest.responses.withLock { $0.removeAll() }
        }
        local.service.styles.remember(repository, session: session)
        local.service.styles.remember(held, session: heldSession)
        let initial = Task { await catalog.load() }
        defer { initial.cancel() }
        await fulfillment(of: [oldRequest, heldRequest], timeout: Self.styleRefreshRequestDeadline)
        let request = CommunityStyleRequest.repository(repository, session)
        let old = try await local.service.styles.load(request, refreshing: false)
        XCTAssertEqual(old.batch?.offers.first?.listing.manifest.version, firstVersion)
        XCTAssertTrue(catalog.loading)

        let newCommit = "\(remote.commit)-next"
        let newTree = "\(remote.rootTree)-next"
        try remote.reply(["sha": newCommit, "commit": ["tree": ["sha": newTree]]], at: remote.commitURL)
        try remote.reply(
            ["tree": [[String: String]](), "truncated": false],
            at: remote.rootTreeURL.replacingOccurrences(of: remote.rootTree, with: newTree)
        )
        let raw = try XCTUnwrap(URL(string: remote.raw)).deletingLastPathComponent()
        let newManifestURL = raw.appending(path: newCommit).appending(path: ShellStyleManifest.fileName)
        try remote.reply(styleManifest(secondVersion), at: newManifestURL.absoluteString)
        let added = await catalog.addRepository(remote.address, session: session)
        XCTAssertTrue(added)
        XCTAssertTrue(catalog.loading)
        XCTAssertEqual(catalog.results.filter { $0.repositoryName == repository.id }.map(\.version), [secondVersion])

        heldSession.invalidateAndCancel()
        await initial.value
        XCTAssertFalse(catalog.loading)
        XCTAssertNil(catalog.problem)
        XCTAssertEqual(catalog.results.filter { $0.repositoryName == repository.id }.map(\.version), [secondVersion])
    }

    private static var styleRefreshRequestDeadline: TimeInterval {
        20
    }

    private func styleManifest(_ version: String) throws -> Data {
        try XCTUnwrap(styleFiles(version: version).first { $0.path == ShellStyleManifest.fileName }).data
    }

    private func observedStyleSession(basedOn fixture: ShellGitHubStyleBrowseFixture) -> URLSession {
        let configuration = fixture.session.configuration
        configuration.protocolClasses = [ObservedCommunityStyleRequest.self] + (configuration.protocolClasses ?? [])
        return URLSession(configuration: configuration)
    }
}

private final class ObservedCommunityStyleRequest: URLProtocol {
    struct Response: Sendable {
        let started: XCTestExpectation
        let data: Data?
    }

    static let responses = Mutex<[String: Response]>([:])

    override static func canInit(with request: URLRequest) -> Bool {
        guard let url = request.url else { return false }
        return responses.withLock { $0[url.absoluteString] != nil }
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url, let response = Self.responses.withLock({ $0[url.absoluteString] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        response.started.fulfill()
        guard let data = response.data,
              let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
