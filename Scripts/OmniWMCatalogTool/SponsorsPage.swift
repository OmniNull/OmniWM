// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct SponsorsPage: Equatable {
    struct Person: Equatable {
        let id: Int64
        let login: String
    }

    let people: [Person]
    let hidden: Int

    static func read(of account: String, using github: CatalogGitHubClient) async throws -> Self {
        let page = try await github.sponsorsPage("/sponsors/\(account)")
        let headings = page.matches(of: /(?:Current|Past) sponsors\s*<span[^>]*\stitle="([0-9,]+)"/)
        var people: [Person] = []
        var known: Set<Int64> = []
        var listed = 0
        for (index, heading) in headings.enumerated() {
            let end = index + 1 < headings.count ? headings[index + 1].range.lowerBound : page.endIndex
            var part = String(page[heading.range.upperBound ..< end])
            var visited: Set<String> = []
            while true {
                let found = try Self.people(in: part)
                listed += found.count
                people += found.filter { known.insert($0.id).inserted }
                guard let next = part.firstMatch(of: /data-pagination-src="?(\/sponsors\/[^\s">]+)/)?.output.1
                else { break }
                guard visited.insert(String(next)).inserted else { throw unreadable(account) }
                part = try await github.sponsorsPage(next.replacing("&amp;", with: "&"))
                guard try !Self.people(in: part).isEmpty else { throw unreadable(account) }
            }
        }
        let total = headings.compactMap { Int($0.output.1.replacing(",", with: "")) }.reduce(0, +)
        guard !people.isEmpty, listed <= total else {
            throw unreadable(account)
        }
        return Self(people: people, hidden: total - listed)
    }

    private static func unreadable(_ account: String) -> CatalogToolFailure {
        CatalogToolFailure("The Sponsors page of \(account) can't be read")
    }

    private static func people(in part: String) throws -> [Person] {
        let link = /href="\/([^"\/]+)"[^>]*>\s*<img[^>]*\ssrc="https:\/\/avatars\.githubusercontent\.com\/u\/([0-9]+)/
        return try part.matches(of: link).map { match in
            let login = String(match.output.1)
            guard let id = Int64(match.output.2), SponsorList.isLogin(login) else {
                throw CatalogToolFailure("The Sponsors page names somebody it can't name: \(login)")
            }
            return Person(id: id, login: login)
        }
    }
}
