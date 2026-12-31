// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct CatalogCrawl: Codable {
    var topic: String
    var policy: String
    var search: CatalogSearchState
    var nextRepository = 0
    var finished = false
    var checks: [String: CatalogRepositoryCheck] = [:]
    var active: CatalogRepositoryPreparation?
    var styleCredits: CatalogStyleCredits?

    init(topic: String, policy: String, startedAt: Date) {
        self.topic = topic
        self.policy = policy
        search = .init(startedAt: startedAt)
    }

    mutating func complete(_ repository: CatalogGitHubRepository, with check: CatalogRepositoryCheck) {
        checks[String(repository.id)] = check
        nextRepository += 1
        active = nil
    }
}

struct CatalogRepositoryCheck: Codable {
    var head: String?
    var packageIDs: [String] = []
    var skipped: [CatalogSkip] = []
    var retry = false
}

struct CatalogRepositoryPreparation: Codable {
    let head: CatalogGitHubHead
    var nextCandidate = 0
    var check: CatalogRepositoryCheck

    init(head: CatalogGitHubHead) {
        self.head = head
        check = CatalogRepositoryCheck(head: head.sha)
    }
}
