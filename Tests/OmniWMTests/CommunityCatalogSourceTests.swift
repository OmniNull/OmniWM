// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import Synchronization
import XCTest

final class CommunityCatalogSourceTests: XCTestCase {
    private final class GitHub: URLProtocol {
        struct Reply {
            let status: Int
            var etag: String?
            var body = Data()
        }

        static let replies = Mutex<[Reply]>([])
        static let ifNoneMatch = Mutex<[String?]>([])

        override static func canInit(with _: URLRequest) -> Bool {
            true
        }

        override static func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {
            Self.ifNoneMatch.withLock { $0.append(request.value(forHTTPHeaderField: "If-None-Match")) }
            let reply = Self.replies.withLock { $0.isEmpty ? nil : $0.removeFirst() }
            guard let reply, let url = request.url, let response = HTTPURLResponse(
                url: url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                headerFields: reply.etag.map { ["ETag": $0] } ?? [:]
            ) else {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.body)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private let firstETag = "\"first\""
    private let reference = Date(timeIntervalSinceReferenceDate: 0)

    override func setUp() {
        super.setUp()
        GitHub.replies.withLock { $0.removeAll() }
        GitHub.ifNoneMatch.withLock { $0.removeAll() }
    }

    func testAFetchSavesTheIndexWithItsETagAndRevalidatesWithIt() async throws {
        let source = try makeSource()
        let index = try catalog(assetURL: CommunityCatalogSource.releaseDownloads + "tag/file.json")
        let body = try CatalogCodec.encode(index)
        let etag = firstETag
        GitHub.replies.withLock { $0 = [.init(status: 200, etag: etag, body: body), .init(status: 304)] }

        let fresh = try await source.catalog()
        let revalidated = try await source.catalog()

        XCTAssertEqual(fresh.index, index)
        XCTAssertNil(fresh.stale)
        XCTAssertEqual(revalidated.index, index)
        XCTAssertNil(revalidated.stale)
        XCTAssertEqual(GitHub.ifNoneMatch.withLock { $0 }, [nil, firstETag])
    }

    func testAFailedRefreshKeepsTheCachedIndexAndSaysSo() async throws {
        let source = try makeSource()
        let index = try catalog(assetURL: CommunityCatalogSource.releaseDownloads + "tag/file.json")
        let body = try CatalogCodec.encode(index)
        let etag = firstETag
        GitHub.replies.withLock { $0 = [.init(status: 200, etag: etag, body: body), .init(status: 500)] }

        _ = try await source.catalog()
        let stale = try await source.catalog()

        XCTAssertEqual(stale.index, index)
        XCTAssertNotNil(stale.stale)
    }

    func testWithoutAUsableCacheAFailedRefreshFails() async throws {
        let source = try makeSource()
        try Data("not a catalog".utf8).write(to: try XCTUnwrap(source.cache))
        GitHub.replies.withLock { $0 = [.init(status: 500)] }

        do {
            _ = try await source.catalog()
            XCTFail("A failed refresh without a usable cache should fail.")
        } catch {}
        XCTAssertEqual(GitHub.ifNoneMatch.withLock { $0 }, [nil])
    }

    func testOnlyATagAndAFileInTheCatalogReleasesAreDownloads() {
        let releases = CommunityCatalogSource.releaseDownloads
        XCTAssertNotNil(CommunityCatalogSource.releaseAssetURL(releases + "package-0a1b-1.2.3/0a1b-1.2.3.json"))
        for refused in [
            "https://example.com/file.json",
            releases + "file.json",
            releases + "tag/nested/file.json",
            releases + "tag/",
            releases + "../file.json",
            releases + "%2E%2E/%2E%2E/elsewhere/file.json",
            releases + "tag/file.json?download=1",
            releases + "tag/.hidden"
        ] {
            XCTAssertNil(CommunityCatalogSource.releaseAssetURL(refused), refused)
        }
    }

    func testAnIndexWithADownloadOutsideTheCatalogReleasesIsRefused() async throws {
        for assetURL in [
            "https://example.com/file.json",
            CommunityCatalogSource.releaseDownloads + "%2E%2E/%2E%2E/elsewhere/file.json"
        ] {
            let source = try makeSource()
            let foreign = try catalog(assetURL: assetURL)
            let body = try CatalogCodec.encode(foreign)
            let etag = firstETag
            GitHub.replies.withLock { $0 = [.init(status: 200, etag: etag, body: body)] }
            GitHub.ifNoneMatch.withLock { $0.removeAll() }

            do {
                _ = try await source.catalog()
                XCTFail("The index should refuse \(assetURL).")
            } catch {}
            XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(source.cache).path))
            do {
                _ = try await source.payload(for: try XCTUnwrap(foreign.packages.first))
                XCTFail("Community shouldn't download \(assetURL).")
            } catch {}
            XCTAssertEqual(GitHub.ifNoneMatch.withLock { $0.count }, 1)
        }
    }

    func testOutsideACheckoutCommunityReadsTheProductionCatalog() throws {
        let installed = URL(fileURLWithPath: "/Applications/OmniWM.app/Contents/MacOS/OmniWM")
        XCTAssertNil(CommunityCatalogSource.checkout(executable: installed))
        let state = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let production = CommunityCatalogSource.production(stateDirectory: state)
        XCTAssertEqual(production.index, CommunityCatalogSource.productionIndex)
        XCTAssertEqual(production.cache, state.appendingPathComponent(CommunityCatalogSource.cacheName))
    }

    func testReportOpensAPrefilledIssueInTheCatalogRepository() throws {
        let id = "owner/repository/widgets/clock+co & more"
        let url = try XCTUnwrap(CommunityCatalogSource.reportURL(for: id))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = try XCTUnwrap(components.percentEncodedQuery)
        XCTAssertTrue(query.contains("clock%2Bco"))
        XCTAssertFalse(query.contains("+"))
        XCTAssertEqual(components.host, "github.com")
        XCTAssertEqual(components.path, "/\(CommunityCatalogSource.repository)/issues/new")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
        XCTAssertEqual(items["template"], "report.yml")
        XCTAssertEqual(items["package"], id)
        XCTAssertEqual(items["title"], "Report: \(id)")
    }

    private func makeSource() throws -> CommunityCatalogSource {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GitHub.self]
        return CommunityCatalogSource(
            index: CommunityCatalogSource.productionIndex, session: URLSession(configuration: configuration),
            cache: folder.appendingPathComponent(CommunityCatalogSource.cacheName)
        )
    }

    private func catalog(assetURL: String) throws -> CatalogIndex {
        CatalogIndex(generatedAt: reference, packages: [CatalogPackage(
            id: "owner/repository/widgets/clock", kind: .widget, name: "clock", version: "1.0.0", license: "MIT",
            repository: CatalogRepository(id: 1, fullName: "owner/repository"), path: "widgets/clock",
            firstListedAt: reference, files: [], asset: CatalogAsset(url: assetURL, size: 0, sha256: "")
        )])
    }
}
