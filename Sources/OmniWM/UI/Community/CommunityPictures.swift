// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import ImageIO
import OmniWMCatalog

struct CommunityPicture: Equatable {
    let image: CGImage
    let header: CommunityLook.Swatch?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.image === rhs.image && lhs.header == rhs.header
    }
}

@MainActor
final class CommunityPictures {
    private static let memory = 48 << 20

    private final class Entry {
        let picture: CommunityPicture

        init(_ picture: CommunityPicture) {
            self.picture = picture
        }
    }

    private let kept = NSCache<NSURL, Entry>()
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
        kept.totalCostLimit = Self.memory
    }

    func picture(at url: URL) async throws -> CommunityPicture {
        if let entry = kept.object(forKey: url as NSURL) { return entry.picture }
        let (data, response) = try await session.data(from: url)
        if let response = response as? HTTPURLResponse, response.statusCode != 200 {
            throw URLError(.badServerResponse)
        }
        let picture = try await Self.decode(data)
        kept.setObject(Entry(picture), forKey: url as NSURL, cost: picture.image.bytesPerRow * picture.image.height)
        return picture
    }

    @concurrent
    nonisolated static func decode(_ data: Data) async throws -> CommunityPicture {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: CatalogBlockPicture.large.pixels.width,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw URLError(.cannotDecodeContentData) }
        return CommunityPicture(image: image, header: header(above: image))
    }

    private nonisolated static func header(above image: CGImage) -> CommunityLook.Swatch? {
        guard let edge = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: 1)),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        context.interpolationQuality = .high
        context.draw(edge, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self), bytes[3] == .max else { return nil }
        let red = Int(bytes[0]), green = Int(bytes[1]), blue = Int(bytes[2]), color = red << 16 | green << 8 | blue
        let isBright = 299 * red + 587 * green + 114 * blue > 150 * 1000
        return CommunityLook.Swatch(top: color, bottom: color, ink: isBright ? 0x15171C : 0xFFFFFF)
    }
}
