// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWMCatalogTool
import Synchronization
import XCTest

final class CatalogGitHubTests: XCTestCase {
    private struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = ""
    }

    private struct Fixture {
        var reply: Reply
        var requests: [URLRequest] = []
    }

    private struct SearchPage: Encodable {
        let totalCount: Int
        let incompleteResults: Bool
        let items: [CatalogGitHubRepository]
    }

    private final class Transport: URLProtocol {
        static let fixtures = Mutex<[String: Fixture]>([:])

        static func key(_ url: URL) -> String {
            guard url.path == "/search/repositories" else { return url.absoluteString }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first {
                $0.name == "q"
            }?.value
            return query?.split(separator: " ").first.map(String.init) ?? url.absoluteString
        }

        override static func canInit(with _: URLRequest) -> Bool {
            true
        }

        override static func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {
            guard let url = request.url else { return fail() }
            let reply = Self.fixtures.withLock {
                let key = $0[url.absoluteString] != nil ? url.absoluteString : Self.key(url)
                $0[key]?.requests.append(request)
                return $0[key]?.reply
            }
            guard let reply, let response = HTTPURLResponse(
                url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers
            ) else { return fail() }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}

        private func fail() {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
        }
    }

    private let time = Date(timeIntervalSince1970: 1_700_000_000)
    private let token = "catalog-fixture-token"
    private let sha = String(repeating: "a", count: 40)
    private let tree = String(repeating: "b", count: 40)
    private let emptySearch = #"{"total_count":0,"incomplete_results":false,"items":[]}"#

    private func client(at time: Date) -> CatalogGitHubClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Transport.self]
        return CatalogGitHubClient(session: URLSession(configuration: config), token: token, now: { time })
    }

    func testSearchShardsTheInclusiveRangeAtTheGitHubCap() async throws {
        let topic = "inclusive-shards-test"
        let firstGitHubSecond = Date(timeIntervalSince1970: 0)
        let midpoint = firstGitHubSecond.addingTimeInterval(time.timeIntervalSince(firstGitHubSecond) / 2)
        let nextSecond = midpoint.addingTimeInterval(1)
        let entries = [
            CatalogGitHubRepository(
                id: 1, fullName: "fixture/older", archived: false, defaultBranch: "main", stargazersCount: 0
            ),
            CatalogGitHubRepository(
                id: 2, fullName: "fixture/newer", archived: false, defaultBranch: "main", stargazersCount: 0
            )
        ]
        let whole = searchAddress(topic: topic, range: firstGitHubSecond ... time)
        let older = searchAddress(topic: topic, range: firstGitHubSecond ... midpoint)
        let newer = searchAddress(topic: topic, range: nextSecond ... time)
        let replies = try [
            whole: searchReply([], total: CatalogSearchState.resultLimit),
            older: searchReply(Array(entries.prefix(1))),
            newer: searchReply(Array(entries.suffix(1)))
        ]
        Transport.fixtures.withLock { fixtures in
            for (address, reply) in replies { fixtures[address] = Fixture(reply: reply) }
        }

        var search = CatalogSearchState(startedAt: time)
        try await client(at: time).search(topic: topic, state: &search)
        XCTAssertTrue(search.isComplete)
        XCTAssertEqual(search.repositories, entries)
        let counts = Transport.fixtures.withLock { fixtures in
            replies.keys.map { fixtures[$0]?.requests.count }
        }
        XCTAssertTrue(counts.allSatisfy { $0 == 1 })
    }

    func testIncompleteSearchResultsDoNotCompleteTheShard() async throws {
        let topic = "incomplete-results-test"
        let key = "topic:\(topic)"
        let repository = CatalogGitHubRepository(
            id: 3, fullName: "fixture/incomplete", archived: false, defaultBranch: "main", stargazersCount: 0
        )
        let incomplete = try searchReply([repository], incomplete: true)
        Transport.fixtures.withLock { $0[key] = Fixture(reply: incomplete) }
        var search = CatalogSearchState(startedAt: time)
        do {
            try await client(at: time).search(topic: topic, state: &search)
            XCTFail("Accepted an incomplete search response")
        } catch let error as CatalogGitHubError {
            XCTAssertFalse(error.isRateLimited)
        }
        XCTAssertFalse(search.isComplete)
        XCTAssertTrue(search.repositories.isEmpty)

        let complete = try searchReply([repository])
        Transport.fixtures.withLock { $0[key]?.reply = complete }
        try await client(at: time).search(topic: topic, state: &search)
        XCTAssertTrue(search.isComplete)
        XCTAssertEqual(search.repositories, [repository])
        XCTAssertEqual(Transport.fixtures.withLock { $0[key]?.requests.count }, 2)
    }

    private func searchAddress(topic: String, range: ClosedRange<Date>) -> String {
        let start = range.lowerBound.formatted(.iso8601)
        let end = range.upperBound.formatted(.iso8601)
        return CatalogGitHubClient.api.appending(path: "search/repositories").appending(queryItems: [
            URLQueryItem(name: "q", value: "topic:\(topic) is:public created:\(start)..\(end)"),
            URLQueryItem(name: "per_page", value: String(CatalogSearchState.pageSize)),
            URLQueryItem(name: "page", value: "1")
        ]).absoluteString
    }

    private func searchReply(
        _ repositories: [CatalogGitHubRepository], total: Int? = nil, incomplete: Bool = false
    ) throws -> Reply {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let data = try encoder.encode(SearchPage(
            totalCount: total ?? repositories.count, incompleteResults: incomplete, items: repositories
        ))
        return Reply(body: String(decoding: data, as: UTF8.self))
    }

    func testCoreReserveLeavesSearchBudgetAvailable() async throws {
        let topic = "reserve-test"
        let ownerAndName = "fixture/core-reserve"
        let repository = CatalogGitHubRepository(
            id: 1, fullName: ownerAndName, archived: false, defaultBranch: "main", stargazersCount: 0
        )
        let repo = CatalogGitHubClient.api.appending(path: "repos/\(ownerAndName)")
        let head = repo.appending(path: "commits").appending(queryItems: [URLQueryItem(name: "per_page", value: "1")])
        let treeRequest = repo.appending(path: "git/trees/\(tree)")
            .appending(queryItems: [URLQueryItem(name: "recursive", value: "1")])
        let utcReset = time.addingTimeInterval(300)
        let headers = [
            "X-RateLimit-Remaining": String(CatalogGitHubClient.publishingReserve),
            "X-RateLimit-Reset": String(Int(utcReset.timeIntervalSince1970))
        ]
        let commits = """
        [{"sha":"\(sha)","commit":{"tree":{"sha":"\(tree)"},"committer":{"date":"\(time.formatted(.iso8601))"}}}]
        """
        Transport.fixtures.withLock {
            $0[head.absoluteString] = Fixture(reply: Reply(headers: headers, body: commits))
            $0[treeRequest.absoluteString] = Fixture(reply: Reply())
            $0["topic:\(topic)"] = Fixture(reply: Reply(body: emptySearch))
        }
        let github = client(at: time)
        let resolved = try await github.head(for: repository)
        XCTAssertEqual(resolved, CatalogGitHubHead(sha: sha, tree: tree, date: time))
        do {
            _ = try await github.source(for: repository, head: resolved)
            XCTFail("Used the REST publishing reserve")
        } catch let error as CatalogGitHubError {
            XCTAssertEqual(error.retryAt, utcReset)
        }
        var search = CatalogSearchState(startedAt: time)
        try await github.search(topic: topic, state: &search)
        XCTAssertTrue(search.isComplete)
        let seen = Transport.fixtures.withLock {
            (
                $0[head.absoluteString]?.requests,
                $0[treeRequest.absoluteString]?.requests,
                $0["topic:\(topic)"]?.requests
            )
        }
        XCTAssertEqual(seen.0?.first?.value(forHTTPHeaderField: "Authorization"), "Bearer \(token)")
        XCTAssertEqual(seen.1?.isEmpty, true)
        XCTAssertEqual(seen.2?.count, 1)
    }

    func testRateLimitPauseSurvivesSerializingTheSearchCheckpoint() async throws {
        let topic = "retry-after-test"
        let key = "topic:\(topic)"
        let delay = 120
        let deadline = time.addingTimeInterval(TimeInterval(delay))
        Transport.fixtures.withLock {
            $0[key] = Fixture(reply: Reply(status: 429, headers: ["Retry-After": String(delay)]))
        }
        var search = CatalogSearchState(startedAt: time)
        await assertPause(topic: topic, state: &search, deadline: deadline)
        XCTAssertFalse(search.isComplete)
        let data = try JSONEncoder().encode(search)
        search = try JSONDecoder().decode(CatalogSearchState.self, from: data)
        await assertPause(topic: topic, state: &search, deadline: deadline)
        let paused = Transport.fixtures.withLock {
            $0[key]?.reply = Reply(body: emptySearch)
            return $0[key]?.requests.count
        }
        XCTAssertEqual(paused, 1)
        try await client(at: deadline).search(topic: topic, state: &search)
        XCTAssertTrue(search.isComplete)
        XCTAssertEqual(Transport.fixtures.withLock { $0[key]?.requests.count }, 2)
    }

    private func assertPause(topic: String, state: inout CatalogSearchState, deadline: Date) async {
        do {
            try await client(at: time).search(topic: topic, state: &state)
            XCTFail("Ignored the requested pause")
        } catch let error as CatalogGitHubError {
            XCTAssertEqual(error.retryAt, deadline)
            XCTAssertEqual(state.retryAt, deadline)
        } catch {
            XCTFail("\(error)")
        }
    }

    func testForbiddenRawResponseDoesNotBecomeAThrottleOrReceiveTheToken() async {
        let url = CatalogGitHubClient.raw.appending(path: "fixture/raw-forbidden/\(sha)/LICENSE")
        let status = 403
        Transport.fixtures.withLock { $0[url.absoluteString] = Fixture(reply: Reply(status: status)) }
        do {
            _ = try await client(at: time).read(url, limit: 0)
            XCTFail("Accepted the forbidden download")
        } catch let CatalogGitHubError.response(path, actualStatus) {
            XCTAssertEqual(path, url.path)
            XCTAssertEqual(actualStatus, status)
        } catch {
            XCTFail("\(error)")
        }
        let request = Transport.fixtures.withLock { $0[url.absoluteString]?.requests.first }
        XCTAssertNotNil(request)
        XCTAssertNil(request?.value(forHTTPHeaderField: "Authorization"))
    }
}
