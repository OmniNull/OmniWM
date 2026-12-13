// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct CatalogRelease: Codable, Equatable {
    let id: String
    let version: String
    let commit: String
    let tag: String
    let file: String
    let size: Int
    let sha256: String
    let url: String
    var draftID: Int64?

    init(package: CatalogPackage) {
        id = package.id
        version = package.version
        commit = package.commit
        let stem = "\(CatalogVerification.sha256(Data(id.utf8)))-\(version)"
        tag = "package-\(stem)"
        file = "\(stem).json"
        size = package.asset.size
        sha256 = package.asset.sha256
        url = "https://github.com/OmniNull/OmniWM-Community/releases/download/\(tag)/\(file)"
    }

    var asset: CatalogAsset {
        .init(url: url, size: size, sha256: sha256)
    }
}

struct CatalogLedger: Codable {
    struct Entry: Codable {
        var latest: CatalogPackage
        var versions: [CatalogRelease]
        var firstListedAt: Date?
    }

    var format = 1
    private(set) var packages: [String: Entry] = [:]

    var latestPackages: [CatalogPackage] {
        packages.values.map(\.latest).sorted { $0.id < $1.id }
    }

    func latest(for id: String) -> CatalogPackage? {
        packages[CatalogVerification.pathKey(id)]?.latest
    }

    mutating func pin(_ release: CatalogRelease, package: CatalogPackage, at date: Date) {
        let key = CatalogVerification.pathKey(package.id)
        let published = package.published(
            asset: release.asset, firstListedAt: packages[key]?.firstListedAt ?? date, lastPublishedAt: date
        )
        var entry = packages[key] ?? Entry(latest: published, versions: [])
        entry.latest = published
        entry.versions.append(release)
        packages[key] = entry
    }

    mutating func recordListings(in index: CatalogIndex, at date: Date? = nil) -> CatalogIndex {
        var updated: [CatalogPackage] = []
        var changed = false
        for package in index.packages {
            let key = CatalogVerification.pathKey(package.id)
            if var entry = packages[key], entry.firstListedAt == nil {
                let first = date ?? package.firstListedAt
                entry.firstListedAt = first
                entry.latest = entry.latest.listing(firstListedAt: first)
                packages[key] = entry
                updated.append(package.listing(firstListedAt: first))
                changed = changed || first != package.firstListedAt
            } else {
                updated.append(package)
            }
        }
        guard changed else { return index }
        return CatalogIndex(
            generatedAt: date ?? index.generatedAt, packages: updated, removed: index.removed, skipped: index.skipped
        )
    }
}

struct CatalogReleaseProof: Codable {
    let tag: String
    let draftID: Int64
    let size: Int
    let sha256: String
    let immutable: Bool
}

struct CatalogPublication: Codable {
    var format = 1
    var releases: [CatalogRelease]
    let index: CatalogIndex
    let ledger: CatalogLedger
    let crawl: CatalogCrawl?

    func verify(_ proofs: [CatalogReleaseProof]) throws {
        var byTag: [String: CatalogReleaseProof] = [:]
        for proof in proofs {
            guard byTag.updateValue(proof, forKey: proof.tag) == nil else {
                throw CatalogToolFailure("Duplicate release proof for \(proof.tag)")
            }
        }
        guard format == 1, !releases.isEmpty, byTag.count == releases.count else {
            throw CatalogToolFailure("The verified releases do not match pending.json")
        }
        var draftIDs: Set<Int64> = []
        for release in releases {
            guard let proof = byTag.removeValue(forKey: release.tag),
                  proof.immutable, proof.draftID > 0, proof.draftID == release.draftID,
                  draftIDs.insert(proof.draftID).inserted, proof.size == release.size, proof.sha256 == release.sha256
            else { throw CatalogToolFailure("The verified release does not match \(release.tag)") }
        }
    }
}

extension CatalogPackage {
    func listing(stars: Int? = nil, firstListedAt: Date? = nil) -> Self {
        published(
            asset: asset,
            firstListedAt: firstListedAt ?? self.firstListedAt,
            lastPublishedAt: lastPublishedAt,
            stars: stars
        )
    }

    fileprivate func published(
        asset: CatalogAsset, firstListedAt: Date, lastPublishedAt: Date, stars: Int? = nil
    ) -> Self {
        Self(
            id: id, kind: kind, name: name, version: version, title: title, summary: summary, description: description,
            category: category, tags: tags, author: author, license: license, repository: repository, path: path,
            commit: commit, tree: tree, minOmniWM: minOmniWM, api: api, stars: stars ?? self.stars,
            firstListedAt: firstListedAt,
            lastPublishedAt: lastPublishedAt, capabilities: capabilities, previews: previews, files: files, asset: asset
        )
    }
}
