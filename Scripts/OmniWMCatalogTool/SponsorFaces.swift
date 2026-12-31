// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import ImageIO
import OmniWMCatalog
import UniformTypeIdentifiers

enum SponsorFaces {
    private static let quality = 0.9
    private static let failure = CatalogToolFailure("A sponsor's picture can't be drawn")

    static func face(from data: Data) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: SponsorList.facePixels
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw failure }
        return image
    }

    static func sheet(for list: SponsorList, from old: Data, drawing faces: [Int: CGImage]) throws -> Data {
        guard let source = CGImageSourceCreateWithData(old as CFData, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { throw failure }
        let side = SponsorList.facePixels
        let used = Set(list.sponsors.compactMap(\.face?.cell))
        let rows = (used.max() ?? 0) / SponsorList.facesPerRow + 1
        let height = rows * side
        guard let context = CGContext(
            data: nil, width: SponsorList.facesPerRow * side, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw failure }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.interpolationQuality = .high
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: height))
        context.draw(
            picture, in: CGRect(x: 0, y: height - picture.height, width: picture.width, height: picture.height)
        )
        for cell in 0 ..< rows * SponsorList.facesPerRow {
            guard faces[cell] != nil || !used.contains(cell) else { continue }
            let (row, column) = cell.quotientAndRemainder(dividingBy: SponsorList.facesPerRow)
            let place = CGRect(x: column * side, y: height - (row + 1) * side, width: side, height: side)
            context.fill(place)
            if let face = faces[cell] { context.draw(face, in: place) }
        }
        let data = NSMutableData()
        guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil
        ) else { throw failure }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else { throw failure }
        return data as Data
    }
}
