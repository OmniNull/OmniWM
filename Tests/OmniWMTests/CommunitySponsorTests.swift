// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import Synchronization
import XCTest

private final class OwnerAnswer: URLProtocol {
    static let answer = Mutex<(status: Int, owner: String)?>(nil)
    static let asked = Mutex<[URL]>([])

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OwnerAnswer.self]
        return URLSession(configuration: configuration)
    }

    override static func canInit(with _: URLRequest) -> Bool {
        true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url else { return }
        Self.asked.withLock { $0.append(url) }
        guard let answer = Self.answer.withLock(\.self),
              let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"owner":{"login":"\#(answer.owner)"}}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension CommunityCatalogTests {
    private func clock(_ name: String, owner: String, sponsor: String?, in context: Context) throws -> CatalogPackage {
        try publish(
            id: "\(owner)/things/widgets/\(name)", kind: .widget, name: name, version: firstVersion,
            files: widgetFiles(version: firstVersion), in: context,
            repository: CatalogRepository(id: 77, fullName: "\(owner)/things"), sponsor: sponsor
        )
    }

    private func listing(_ name: String, in store: CommunityStore) throws -> CommunityListing {
        try XCTUnwrap(store.catalog.sorted.first { $0.name == name })
    }

    func testTheButtonNamesWhoGetsTheMoney() async throws {
        let context = try await context()
        let store = try await store([
            clock("paid", owner: "maker", sponsor: "maker", in: context),
            clock("free", owner: "someone", sponsor: nil, in: context),
            clock("odd", owner: "odd", sponsor: "../evil", in: context),
            clock("ours", owner: ShellGitHubStyleSource.officialOwner, sponsor: nil, in: context)
        ], official: ourStyles, in: context)
        func sponsor(_ name: String) throws -> CommunitySponsor? {
            store.catalog.sponsor(of: try listing(name, in: store))
        }
        XCTAssertEqual(try sponsor("paid")?.name, "maker")
        XCTAssertEqual(try sponsor("paid")?.page.absoluteString, "https://github.com/sponsors/maker")
        XCTAssertNil(try sponsor("free"))
        XCTAssertNil(try sponsor("odd"))
        XCTAssertEqual(try sponsor("ours"), .ours)
        XCTAssertEqual(try sponsor("lake"), .ours)
        XCTAssertNil(try sponsor("lefty"))
    }

    func testAGuestsStyleLeadsOnlyToTheGuestItNames() async throws {
        let context = try await context()
        for (listed, shown) in [("csavur", "csavur"), ("CSavur", "CSavur"), ("somebody-else", nil)] {
            try CatalogCodec.encode(CatalogIndex(
                generatedAt: Date(timeIntervalSinceReferenceDate: 0), packages: [], styleSponsors: ["lefty": listed]
            )).write(to: context.index)
            let catalog = CommunityCatalog(
                configuration: context.configuration, source: CommunityCatalogSource(index: context.index),
                service: context.service, officialSource: ourStyles
            )
            await catalog.load()
            let lefty = try XCTUnwrap(catalog.sorted.first { $0.name == "lefty" })
            XCTAssertEqual(catalog.sponsor(of: lefty)?.name, shown, listed)
        }
    }

    func testThePageOpensOnlyForTheOwnerGitHubNamesNow() async throws {
        let context = try await context()
        var pages: [URL] = []
        let store = try await store(
            [clock("paid", owner: "maker", sponsor: "maker", in: context)], in: context,
            session: OwnerAnswer.session, openPage: { pages.append($0) }
        )
        let sponsor = try XCTUnwrap(store.catalog.sponsor(of: listing("paid", in: store)))
        OwnerAnswer.asked.withLock { $0 = [] }

        OwnerAnswer.answer.withLock { $0 = (200, "Maker") }
        await store.sponsor(sponsor)
        XCTAssertEqual(pages, [sponsor.page])
        XCTAssertNil(store.catalog.notice)

        for answer in [(200, "stranger"), (404, "maker"), nil] as [(status: Int, owner: String)?] {
            store.catalog.notice = nil
            OwnerAnswer.answer.withLock { $0 = answer }
            await store.sponsor(sponsor)
            XCTAssertNotNil(store.catalog.notice)
        }
        XCTAssertEqual(pages, [sponsor.page])
        XCTAssertEqual(
            Set(OwnerAnswer.asked.withLock(\.self).map(\.absoluteString)), ["https://api.github.com/repositories/77"]
        )

        await store.sponsor(.ours)
        XCTAssertEqual(pages.last, CommunitySponsor.ours.page)
    }
}
