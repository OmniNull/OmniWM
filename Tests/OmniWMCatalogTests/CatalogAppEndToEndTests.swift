// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
@testable import OmniWMCatalogTool
import Synchronization
import XCTest

@MainActor
final class CatalogAppEndToEndTests: XCTestCase {
    private typealias Fixture = CatalogDiscoveryFixture

    private final class Releases: URLProtocol {
        static let files = Mutex<[String: Data]>([:])
        static let requests = Mutex<[String]>([])

        override static func canInit(with _: URLRequest) -> Bool {
            true
        }

        override static func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {
            let address = request.url?.absoluteString ?? ""
            Self.requests.withLock { $0.append(address) }
            guard let url = request.url, let body = Self.files.withLock({ $0[address] }),
                  let response = HTTPURLResponse(
                      url: url,
                      statusCode: 200,
                      httpVersion: "HTTP/1.1",
                      headerFields: ["ETag": "\"published\""]
                  )
            else {
                client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    func testTheAppListsAndDownloadsWhatTheCatalogPublishes() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = fixture.primary
        try fixture.list([repository])
        try fixture.head(Fixture.Revision("a", version: fixture.current), for: repository)
        let proposed = try await fixture.discover()
        let pending = try fixture.pending(proposed)
        let published = try fixture.recover(previous: pending.folder, verified: fixture.verification(pending.proofs))
        let release = try XCTUnwrap(proposed.plan.releases.first)
        let index = try Data(contentsOf: published.folder.appending(path: "index.json"))
        let asset = try Data(contentsOf: proposed.folder.appending(path: "assets").appending(path: release.file))
        let indexAddress = CommunityCatalogSource.productionIndex.absoluteString
        Releases.files.withLock { $0 = [indexAddress: index, release.url: asset] }
        Releases.requests.withLock { $0.removeAll() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Releases.self]
        let source = CommunityCatalogSource(
            index: CommunityCatalogSource.productionIndex, session: URLSession(configuration: configuration),
            cache: fixture.root.appending(path: CommunityCatalogSource.cacheName)
        )

        let fetch = try await source.catalog()
        let package = try XCTUnwrap(fetch.index.packages.first)
        let payload = try await source.payload(for: package)

        XCTAssertNil(fetch.stale)
        XCTAssertEqual(fetch.index, published.index)
        XCTAssertEqual(package.id, repository.packageID)
        XCTAssertEqual(package.asset.url, release.url)
        XCTAssertEqual(payload.source, "catalog:\(package.id)")
        XCTAssertEqual(payload.files.map(\.path).sorted(), package.files.map(\.path).sorted())
        XCTAssertEqual(Releases.requests.withLock { $0 }, [indexAddress, release.url])
    }
}
