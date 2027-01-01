// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct CommunitySponsor: Equatable, Sendable {
    static let ours = Self(name: "OmniWM", login: "BarutSRB", repositoryID: nil)

    let name: String
    let login: String
    let repositoryID: Int64?

    init(name: String, login: String, repositoryID: Int64?) {
        self.name = name
        self.login = login
        self.repositoryID = repositoryID
    }

    init?(login: String, repositoryID: Int64?) {
        guard login.wholeMatch(of: /[A-Za-z0-9]+(-[A-Za-z0-9]+)*/) != nil else { return nil }
        self.init(name: login, login: login, repositoryID: repositoryID)
    }

    var page: URL {
        URL(string: "https://github.com/sponsors/")!.appending(component: login)
    }
}

private struct CommunityRepositoryAnswer: Decodable {
    let owner: CommunityOwnerAnswer
}

private struct CommunityOwnerAnswer: Decodable {
    let login: String
}

extension CommunitySponsor {
    enum Doubt: Error, Equatable {
        case newOwner
        case unreachable
    }

    func confirmedPage(session: URLSession = .shared) async throws(Doubt) -> URL {
        guard let repositoryID else { return page }
        var request = URLRequest(url: URL(string: "https://api.github.com/repositories/\(repositoryID)")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let owner: String
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            owner = try JSONDecoder().decode(CommunityRepositoryAnswer.self, from: data).owner.login
        } catch { throw .unreachable }
        guard owner.caseInsensitiveCompare(login) == .orderedSame else { throw .newOwner }
        return page
    }
}

extension CommunityCatalog {
    func sponsor(of listing: CommunityListing) -> CommunitySponsor? {
        let ours = ShellGitHubStyleSource.officialOwner
        if listing.isOfficial {
            guard let author = listing.author, author != ours else { return .ours }
            guard let login = index?.styleSponsors[listing.name],
                  login.caseInsensitiveCompare(author) == .orderedSame else { return nil }
            return CommunitySponsor(login: login, repositoryID: nil)
        }
        if listing.owner == ours { return .ours }
        guard let package = listing.package, package.repository.id != 0, let login = package.sponsor else { return nil }
        return CommunitySponsor(login: login, repositoryID: package.repository.id)
    }
}
