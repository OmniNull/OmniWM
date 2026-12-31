// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct CatalogDiscovery {
    private static let publishRequestsPerRelease = 8
    private static let releaseLimit = CatalogGitHubClient.publishingReserve / publishRequestsPerRelease

    let topic: String
    let generatedAt: Date
    var programsFloor: String?
    let github: CatalogGitHubClient

    func run(previous: URL, removed: URL, output: URL) async throws {
        let state = try CatalogPrevious(folder: previous, generatedAt: generatedAt)
        let removals = try CatalogBlocklist(at: removed)
        let writer = try CatalogDiscoveryOutput(folder: output)
        if state.pending != nil {
            try CatalogRecovery(generatedAt: generatedAt).run(state: state, removals: removals, writer: writer)
            return
        }
        var crawl = try checkpoint(state.crawl, removed: removed)
        var ledger = state.ledger
        var releases: [CatalogRelease] = []
        var note: String?
        do {
            try await github.search(topic: topic, state: &crawl.search)
            if crawl.search.isComplete {
                try await checkRepositories(
                    &crawl, ledger: &ledger, releases: &releases, priorIndex: state.index, removals: removals,
                    writer: writer
                )
            }
        } catch let error as CatalogGitHubError {
            if let retryAt = error.retryAt { crawl.search.retryAt = retryAt }
            note = error.localizedDescription
        }
        var proposed = state.index
        if crawl.finished {
            let notes: [String]
            (proposed, notes) = try await listing(&crawl, ledger: &ledger, published: state.index)
            if !notes.isEmpty { note = notes.joined(separator: " ") }
        }
        var index = removals.applying(to: proposed, ledger: ledger, generatedAt: generatedAt)
        if crawl.finished, releases.isEmpty {
            index = ledger.recordListings(in: index, at: generatedAt)
        }
        let publication = CatalogPublication(releases: releases, index: index, ledger: ledger, crawl: crawl)
        let completedSkips =
            crawl.search.repositories.prefix(crawl.nextRepository)
                .flatMap { crawl.checks[String($0.id)]?.skipped ?? [] }
        let remainingSkips = crawl.finished ? [] : completedSkips + (crawl.active?.check.skipped ?? [])
        try writer.write(
            index: index, ledger: ledger, crawl: crawl, publication: publication,
            note: note ?? (crawl.finished ? nil : "Discovery is paused. The next run will resume from crawl.json."),
            additionalSkips: remainingSkips
        )
    }

    private func checkpoint(_ previous: CatalogCrawl?, removed: URL) throws -> CatalogCrawl {
        let policy = CatalogVerification.sha256(
            try Data(contentsOf: removed) + Data((programsFloor ?? "").utf8)
        )
        if let previous, previous.topic == topic, previous.policy == policy {
            if !previous.finished { return previous }
            var next = CatalogCrawl(topic: topic, policy: policy, startedAt: generatedAt)
            next.checks = previous.checks
            next.styleCredits = previous.styleCredits
            next.search.retryAt = previous.search.retryAt
            return next
        }
        var next = CatalogCrawl(topic: topic, policy: policy, startedAt: generatedAt)
        next.search.retryAt = previous?.search.retryAt
        return next
    }

    private func checkRepositories(
        _ crawl: inout CatalogCrawl, ledger: inout CatalogLedger, releases: inout [CatalogRelease],
        priorIndex: CatalogIndex, removals: CatalogBlocklist, writer: CatalogDiscoveryOutput
    ) async throws {
        let repositories = crawl.search.repositories
        while crawl.nextRepository < repositories.count, releases.count < Self.releaseLimit {
            try Task.checkCancellation()
            let repository = repositories[crawl.nextRepository]
            if repository.archived || removals.blocks(repository: repository.fullName) {
                crawl.complete(repository, with: CatalogRepositoryCheck())
                continue
            }
            let priorIDs = priorIndex.packages.filter { $0.repository.id == repository.id }.map(\.id)
            do {
                if crawl.active == nil {
                    let head = try await github.head(for: repository)
                    if let cached = crawl.checks[String(repository.id)], cached.head == head.sha, !cached.retry {
                        crawl.complete(repository, with: cached)
                        continue
                    }
                    crawl.active = CatalogRepositoryPreparation(head: head)
                }
                guard var current = crawl.active else { throw CatalogToolFailure("Missing repository preparation") }
                let source = try await github.source(for: repository, head: current.head)
                let completed: Bool
                do {
                    completed = try await checkSource(
                        source, current: &current, ledger: &ledger, releases: &releases,
                        priorIDs: Set(priorIDs.map(CatalogVerification.pathKey)), removals: removals, writer: writer
                    )
                } catch {
                    crawl.active = current
                    throw error
                }
                if completed {
                    crawl.complete(repository, with: current.check)
                } else {
                    crawl.active = current
                    return
                }
            } catch let error as CatalogGitHubError {
                if error.isRateLimited { throw error }
                var check = crawl.active?.check ?? CatalogRepositoryCheck()
                check.retry = true
                check.packageIDs += priorIDs
                check.skipped.append(.init(source: repository.fullName, reason: error.localizedDescription))
                crawl.complete(repository, with: check)
            }
        }
        crawl.finished = crawl.nextRepository == repositories.count
        if crawl.finished {
            let seen = Set(repositories.map { String($0.id) })
            crawl.checks = crawl.checks.filter { seen.contains($0.key) }
        }
    }

    private func checkSource(
        _ source: CatalogSource, current: inout CatalogRepositoryPreparation, ledger: inout CatalogLedger,
        releases: inout [CatalogRelease], priorIDs: Set<String>, removals: CatalogBlocklist,
        writer: CatalogDiscoveryOutput
    ) async throws -> Bool {
        let candidates = CatalogCandidate.discover(in: source)
        if candidates.isEmpty {
            current.check.skipped.append(.init(source: source.label, reason: "No Community package manifest found"))
            return true
        }
        let logicalIDs = candidates.map { CatalogVerification.pathKey($0.identity(in: source)) }
        if Set(logicalIDs).count != logicalIDs.count {
            current.check.skipped.append(.init(
                source: source.label,
                reason: "Package ids must be unique regardless of case"
            ))
            return true
        }
        while current.nextCandidate < candidates.count, releases.count < Self.releaseLimit {
            try Task.checkCancellation()
            let candidate = candidates[current.nextCandidate]
            let id = candidate.identity(in: source)
            let package: CatalogCandidate.Built?
            if removals.blocks(package: id, repository: source.repository.fullName) {
                package = nil
            } else {
                do {
                    package = try await candidate.build(from: source, programsFloor: programsFloor, publicCatalog: true)
                } catch let error as CatalogGitHubError where error.isRateLimited {
                    throw error
                } catch {
                    try Task.checkCancellation()
                    current.check.retry = current.check.retry || error is CatalogGitHubError
                    current.check.skipped.append(.init(
                        source: source.label + candidate.prefix,
                        reason: error.localizedDescription
                    ))
                    if ledger.latest(for: id)?.repository.id == source.repository
                        .id { current.check.packageIDs.append(id) }
                    package = nil
                }
            }
            if let package {
                try record(package, in: &current.check, ledger: &ledger, releases: &releases, writer: writer)
            }
            current.nextCandidate += 1
        }
        return current.nextCandidate == candidates.count
    }

    private func record(
        _ built: CatalogCandidate.Built, in check: inout CatalogRepositoryCheck, ledger: inout CatalogLedger,
        releases: inout [CatalogRelease], writer: CatalogDiscoveryOutput
    ) throws {
        let package = built.package
        if let latest = ledger.latest(for: package.id) {
            guard latest.repository.id == package.repository.id else {
                check.skipped.append(.init(
                    source: package.id,
                    reason: "Package id is already pinned to another repository"
                ))
                return
            }
            if CatalogManifest.versionOrder(package.version, latest.version) != .orderedDescending {
                check.packageIDs.append(package.id)
                return
            }
        }
        let release = CatalogRelease(package: package)
        try writer.asset(built.data, release: release, package: package)
        ledger.pin(release, package: package, at: generatedAt)
        releases.append(release)
        check.packageIDs.append(package.id)
    }

    private func listing(
        _ crawl: inout CatalogCrawl, ledger: inout CatalogLedger, published: CatalogIndex
    ) async throws -> (CatalogIndex, notes: [String]) {
        var packages: [String: (package: CatalogPackage, stars: Int)] = [:]
        var skipped: [CatalogSkip] = []
        var listed: [CatalogGitHubRepository] = []
        for repository in crawl.search.repositories {
            guard let check = crawl.checks[String(repository.id)] else { continue }
            skipped += check.skipped
            let count = packages.count
            for id in check.packageIDs {
                guard let pinned = try await ledger.pinned(id, from: repository.id, using: github) else { continue }
                packages[pinned.id] = (pinned, repository.stargazersCount)
            }
            if packages.count > count { listed.append(repository) }
        }
        var notes: [String] = []
        do {
            crawl.styleCredits = try await CatalogStyleCredits.load(using: github, cached: crawl.styleCredits)
        } catch {
            try Task.checkCancellation()
            notes.append("The authors of the official styles stay as they were: \(error.localizedDescription).")
        }
        let sponsors = try await CatalogSponsors.find(
            using: github, repositories: listed, authors: crawl.styleCredits?.authors ?? [:], published: published
        )
        if sponsors.unanswered > 0 {
            notes.append("Sponsors pages without an answer: \(sponsors.unanswered). What was listed before stays.")
        }
        let listings = packages.values.map { package, stars in
            package.listing(stars: stars, sponsor: sponsors.login(for: package.repository))
        }
        return (
            CatalogIndex(
                generatedAt: generatedAt, packages: listings, skipped: skipped, styleSponsors: sponsors.styles
            ),
            notes
        )
    }
}
