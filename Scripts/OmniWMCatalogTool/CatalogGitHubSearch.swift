// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct CatalogSearchState: Codable {
    static let pageSize = 100
    static let resultLimit = 1_000

    fileprivate struct Range: Codable {
        let start: Int64
        let end: Int64

        var qualifier: String {
            let startDate = Date(timeIntervalSince1970: TimeInterval(start)).formatted(.iso8601)
            let endDate = Date(timeIntervalSince1970: TimeInterval(end)).formatted(.iso8601)
            return "created:\(startDate)..\(endDate)"
        }

        func split() -> (Range, Range)? {
            guard start < end else { return nil }
            let midpoint = start + (end - start) / 2
            return (Range(start: start, end: midpoint), Range(start: midpoint + 1, end: end))
        }
    }

    fileprivate struct Page: Decodable {
        let totalCount: Int
        let incompleteResults: Bool
        let items: [CatalogGitHubRepository]
    }

    fileprivate struct Shard: Codable {
        let range: Range
        var repositories: [CatalogGitHubRepository] = []
        var nextPage = 1
        var expectedCount: Int?

        func url(topic: String) -> URL {
            CatalogGitHubClient.api.appending(path: "search/repositories").appending(queryItems: [
                URLQueryItem(name: "q", value: "topic:\(topic) is:public \(range.qualifier)"),
                URLQueryItem(name: "per_page", value: String(CatalogSearchState.pageSize)),
                URLQueryItem(name: "page", value: String(nextPage))
            ])
        }

        mutating func append(_ page: Page) -> Bool {
            guard page.totalCount >= repositories.count,
                  page.items.count == min(page.totalCount - repositories.count, CatalogSearchState.pageSize),
                  expectedCount == nil || expectedCount == page.totalCount, page.items.allSatisfy(\.isValid)
            else { return false }
            var seen = Set(repositories.map(\.id))
            guard page.items.allSatisfy({ seen.insert($0.id).inserted }) else { return false }
            repositories.append(contentsOf: page.items)
            nextPage += 1
            expectedCount = page.totalCount
            return true
        }
    }

    fileprivate var pending: [Shard]
    private var completed: [Shard] = []
    var retryAt: Date?

    init(startedAt: Date) {
        let end = Int64(max(0, startedAt.timeIntervalSince1970.rounded(.down)))
        pending = [Shard(range: Range(start: 0, end: end))]
    }

    var isComplete: Bool {
        pending.isEmpty
    }

    var repositories: [CatalogGitHubRepository] {
        var unique: [Int64: CatalogGitHubRepository] = [:]
        for shard in completed {
            for repository in shard.repositories { unique[repository.id] = repository }
        }
        return unique.values.sorted { $0.id < $1.id }
    }

    fileprivate mutating func record(_ page: Page) throws {
        guard var shard = pending.popLast() else { return }
        if page.totalCount >= Self.resultLimit, let (older, newer) = shard.range.split() {
            pending.append(Shard(range: newer))
            pending.append(Shard(range: older))
            return
        }
        if page.totalCount >= Self.resultLimit || page.incompleteResults || !shard.append(page) {
            pending.append(Shard(range: shard.range))
            throw CatalogGitHubError.unavailable("Incomplete GitHub repository search for \(shard.range.qualifier)")
        }
        if shard.repositories.count == page.totalCount {
            completed.append(shard)
        } else {
            pending.append(shard)
        }
    }
}

extension CatalogGitHubClient {
    func search(topic: String, state: inout CatalogSearchState) async throws {
        try resume(after: state.retryAt)
        state.retryAt = nil
        while let shard = state.pending.last {
            do {
                let page: CatalogSearchState.Page = try await decode(shard.url(topic: topic))
                try state.record(page)
            } catch let error as CatalogGitHubError {
                state.retryAt = error.retryAt
                throw error
            }
        }
    }
}
