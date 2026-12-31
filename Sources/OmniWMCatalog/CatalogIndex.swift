// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

package struct CatalogRemoval: Codable, Equatable, Sendable {
    package let id: String
    package let reason: String
    package let critical: Bool

    package init(id: String, reason: String, critical: Bool) {
        self.id = id
        self.reason = reason
        self.critical = critical
    }
}

package struct CatalogSkip: Codable, Equatable, Sendable {
    package let source: String
    package let reason: String

    package init(source: String, reason: String) {
        self.source = source
        self.reason = reason
    }
}

package struct CatalogIndex: Codable, Equatable, Sendable {
    package static let currentFormat = 1

    package let format: Int
    package let generatedAt: Date
    package let packages: [CatalogPackage]
    package let removed: [CatalogRemoval]
    package let skipped: [CatalogSkip]
    package let styleSponsors: [String: String]

    package init(
        generatedAt: Date, packages: [CatalogPackage], removed: [CatalogRemoval] = [], skipped: [CatalogSkip] = [],
        styleSponsors: [String: String] = [:]
    ) {
        format = Self.currentFormat
        self.generatedAt = generatedAt
        self.packages = packages.sorted { $0.id < $1.id }
        self.removed = removed.sorted {
            ($0.id, $0.reason, $0.critical ? 1 : 0) < ($1.id, $1.reason, $1.critical ? 1 : 0)
        }
        self.skipped = skipped.sorted { ($0.source, $0.reason) < ($1.source, $1.reason) }
        self.styleSponsors = styleSponsors
    }

    private enum CodingKeys: String, CodingKey {
        case format, generatedAt, packages, removed, skipped, styleSponsors
    }

    private enum PackageKey: String, CodingKey {
        case kind
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let format = try container.decode(Int.self, forKey: .format)
        guard format == Self.currentFormat else { throw CatalogVerification.Failure.unsupportedIndexFormat(format) }
        var list = try container.nestedUnkeyedContainer(forKey: .packages)
        var packages: [CatalogPackage] = []
        while !list.isAtEnd {
            let entry = try list.superDecoder()
            let kind = try entry.container(keyedBy: PackageKey.self).decode(String.self, forKey: .kind)
            guard CatalogKind(rawValue: kind) != nil else { continue }
            var package = try CatalogPackage(from: entry)
            package.sortFiles()
            packages.append(package)
        }
        try Self.checkPackageIDs(packages)
        self.init(
            generatedAt: try container.decode(Date.self, forKey: .generatedAt),
            packages: packages,
            removed: try container.decode([CatalogRemoval].self, forKey: .removed),
            skipped: try container.decode([CatalogSkip].self, forKey: .skipped),
            styleSponsors: try container.decodeIfPresent([String: String].self, forKey: .styleSponsors) ?? [:]
        )
    }

    static func checkPackageIDs(_ packages: [CatalogPackage]) throws {
        var ids = Set<String>()
        for package in packages {
            guard ids.insert(package.id).inserted else {
                throw CatalogVerification.Failure.duplicatePackageID(package.id)
            }
        }
    }
}

package enum CatalogCodec {
    package static func encode(_ index: CatalogIndex) throws -> Data {
        try CatalogIndex.checkPackageIDs(index.packages)
        let data = try encoder().encode(index)
        guard data.count <= CatalogLimits.indexBytes else { throw CatalogVerification.Failure.indexTooLarge }
        return data
    }

    package static func encode(_ payload: CatalogPayload) throws -> Data {
        let data = try encoder().encode(payload)
        guard data.count <= CatalogLimits.encodedPackageBytes else {
            throw CatalogVerification.Failure.encodedPackageTooLarge
        }
        return data
    }

    package static func decodeIndex(_ data: Data) throws -> CatalogIndex {
        guard data.count <= CatalogLimits.indexBytes else { throw CatalogVerification.Failure.indexTooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CatalogIndex.self, from: data)
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}
