// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import ImageIO
import OmniWMCatalog
import UniformTypeIdentifiers
import zlib

extension CatalogBlockPicture {
    static func named(_ name: String) throws -> Self? {
        let lower = name.lowercased()
        guard lower.hasPrefix("block-") || lower.hasPrefix("block.") else { return nil }
        guard let size = Self(rawValue: name) else {
            throw CatalogToolFailure(
                "Save \(name) as block-small.png, block-medium.png or block-large.png using lowercase letters."
            )
        }
        return size
    }

    func validate(_ file: CatalogSourceFile) async throws {
        let data = try await file.read(limit: CatalogLimits.decodedPackageBytes)
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard Self.hasCompleteChunks(data), let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              info[kCGImagePropertyPixelWidth] as? Int == pixels.width,
              info[kCGImagePropertyPixelHeight] as? Int == pixels.height,
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceCreateImageAtIndex(source, 0, options) != nil,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else {
            throw CatalogToolFailure(
                "Save \(rawValue) as a still PNG exactly \(pixels.width) × \(pixels.height) pixels."
            )
        }
    }

    private static func hasCompleteChunks(_ data: Data) -> Bool {
        let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        guard data.starts(with: signature) else { return false }
        let field = MemoryLayout<UInt32>.size
        let chunkOverhead = field * 3
        var remaining = data.dropFirst(signature.count)
        while remaining.count >= chunkOverhead {
            let length = remaining.prefix(field).reduce(0) { ($0 << UInt8.bitWidth) | Int($1) }
            guard length <= remaining.count - chunkOverhead else { return false }
            let body = remaining.dropFirst(field).prefix(field + length)
            let expected = remaining.dropFirst(field + body.count).prefix(field).reduce(UInt(0)) {
                ($0 << UInt8.bitWidth) | UInt($1)
            }
            let checksum = body.withUnsafeBytes { crc32_z(0, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
            guard checksum == expected, !body.starts(with: "acTL".utf8) else { return false }
            remaining = remaining.dropFirst(chunkOverhead + length)
            if body.starts(with: "IEND".utf8) { return length == 0 && remaining.isEmpty }
        }
        return false
    }
}
