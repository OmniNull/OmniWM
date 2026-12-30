// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct CatalogBlocklist {
    struct Rule: Decodable {
        enum Scope: String, Decodable {
            case owner
            case repository
            case package
        }

        let id: String
        let scope: Scope?
        let reason: String
        let critical: Bool

        var key: String {
            CatalogVerification.pathKey(id)
        }
    }

    let rules: [Rule]

    init(at file: URL) throws {
        let document = try CatalogBuilder.readLiteral(file)
        if let empty = try? JSONDecoder().decode([String: String].self, from: document), empty.isEmpty {
            rules = []
            return
        }
        rules = try JSONDecoder().decode([Rule].self, from: document)
        var seen: Set<String> = []
        for rule in rules {
            let scope = rule.scope ?? .package
            let parts = rule.id.split(separator: "/", omittingEmptySubsequences: false)
            let validID = switch scope {
            case .owner: parts.count == 1
            case .repository: parts.count == 2
            case .package: true
            }
            guard validID, CatalogVerification.isRelativePath(rule.id),
                  !rule.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  seen.insert("\(scope.rawValue):\(rule.key)").inserted
            else { throw CatalogToolFailure("removed.luau requires unique ids and nonempty reasons") }
        }
    }

    func blocks(repository: String) -> Bool {
        broadRule(for: repository) != nil
    }

    func blocks(package: String, repository: String) -> Bool {
        rule(for: package, repository: repository) != nil
    }

    func applying(to index: CatalogIndex, ledger: CatalogLedger, generatedAt: Date) -> CatalogIndex {
        var removals: [String: CatalogRemoval] = [:]
        for rule in rules where (rule.scope ?? .package) == .package {
            removals[rule.key] = .init(id: rule.id, reason: rule.reason, critical: rule.critical)
        }
        for package in ledger.latestPackages + index.packages {
            guard let rule = rule(for: package.id, repository: package.repository.fullName) else { continue }
            removals[CatalogVerification.pathKey(package.id)] = .init(
                id: package.id, reason: rule.reason, critical: rule.critical
            )
        }
        let packages = index.packages.filter { removals[CatalogVerification.pathKey($0.id)] == nil }
        let removed = removals.values.sorted { $0.id < $1.id }
        guard packages != index.packages || removed != index.removed else { return index }
        return CatalogIndex(
            generatedAt: generatedAt,
            packages: packages,
            removed: removed,
            skipped: index.skipped,
            styleSponsors: index.styleSponsors
        )
    }

    private func rule(for package: String, repository: String) -> Rule? {
        let key = CatalogVerification.pathKey(package)
        return rules.first { ($0.scope ?? .package) == .package && $0.key == key } ?? broadRule(for: repository)
    }

    private func broadRule(for repository: String) -> Rule? {
        let key = CatalogVerification.pathKey(repository)
        let owner = key.split(separator: "/").first.map(String.init)
        return rules.first { $0.scope == .repository && $0.key == key }
            ?? rules.first { $0.scope == .owner && $0.key == owner }
    }
}
