// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Synchronization

struct ShellPicture: Sendable {
    enum Source: Hashable, Sendable {
        case symbol(name: String, style: UInt32)
        case mark(NSImage)
        case lockedMark(NSImage, tint: CGColor)
        case icon(NSImage, revision: UInt64)
    }

    let source: Source
    var tint: CGColor?
    var drawing = 0
}

enum ShellPictureStore {
    static let byteLimit = 8 << 20
    static let detail = 2
    static let sideLimit = 1024 / detail

    private struct Key: Hashable {
        let source: ShellPicture.Source
        let width: Int
        let height: Int
        var tint: CGColor?
        var space: CGColorSpace?
    }

    private struct State {
        var recent: [Key: CGImage] = [:]
        var older: [Key: CGImage] = [:]
        var recentBytes = 0

        mutating func insert(_ image: CGImage, for key: Key) {
            let bytes = image.bytesPerRow * image.height
            guard bytes <= byteLimit / 2 else { return }
            if recentBytes + bytes > byteLimit / 2 {
                older = recent
                recent = [:]
                recentBytes = 0
            }
            recent[key] = image
            recentBytes += bytes
        }

        mutating func find(_ key: Key) -> CGImage? {
            if let image = recent[key] { return image }
            guard let image = older.removeValue(forKey: key) else { return nil }
            insert(image, for: key)
            return image
        }
    }

    private static let state = Mutex(State())

    static var retainedBytes: Int {
        state.withLock { state in
            state.older.values.reduce(state.recentBytes) { $0 + $1.bytesPerRow * $1.height }
        }
    }

    static func image(_ picture: ShellPicture, width: Int, height: Int, space: CGColorSpace) -> CGImage? {
        let plain = Key(source: picture.source, width: width, height: height)
        var key = plain
        key.tint = picture.tint
        key.space = space
        return kept(key) {
            let shape = picture.tint == nil ? draw(plain) : kept(plain) { draw(plain) }
            return shape.flatMap { paint($0, picture, space: space) }
        }
    }

    static func bitmap(width: Int, height: Int, space: CGColorSpace) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGBitmapInfo(alpha: .premultipliedFirst, byteOrder: .order32Little)
        )
    }

    private static func kept(_ key: Key, make: () -> CGImage?) -> CGImage? {
        if let image = state.withLock({ $0.find(key) }) { return image }
        guard let image = make() else { return nil }
        state.withLock { $0.insert(image, for: key) }
        return image
    }

    private static func draw(_ key: Key) -> CGImage? {
        let source: NSImage
        var rect = CGRect(x: 0, y: 0, width: max(key.width, key.height), height: max(key.width, key.height))
        switch key.source {
        case let .symbol(name, style):
            guard let symbol = symbol(name, style: style) else { return nil }
            source = symbol
            rect.size = enlarged(symbol.size, key)
        case let .mark(mark):
            source = mark
            rect.size = enlarged(mark.size, key)
        case let .lockedMark(mark, tint):
            source = OmniWMBrandMark.lockedImage(template: mark, tint: tint)
            rect.size = enlarged(mark.size, key)
        case let .icon(icon, _):
            source = icon
        }
        return source.cgImage(forProposedRect: &rect, context: nil, hints: nil).map {
            shrink($0, width: key.width * detail, height: key.height * detail)
        }
    }

    private static func symbol(_ name: String, style: UInt32) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(
                pointSize: CGFloat(ShellTextStyle.symbolSize(for: style)),
                weight: ShellTextStyle.symbolWeight(for: style)
            ))
    }

    private static func enlarged(_ size: CGSize, _ key: Key) -> CGSize {
        let fit = CGFloat(detail) * min(CGFloat(key.width) / size.width, CGFloat(key.height) / size.height)
        return CGSize(width: size.width * fit, height: size.height * fit)
    }

    private static func shrink(_ image: CGImage, width: Int, height: Int) -> CGImage {
        let fit = min(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
        guard fit < 1, let context = context(like: image, width: width, height: height) else { return image }
        let size = CGSize(width: CGFloat(image.width) * fit, height: CGFloat(image.height) * fit)
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(
            x: (CGFloat(width) - size.width) / 2, y: (CGFloat(height) - size.height) / 2,
            width: size.width, height: size.height
        ))
        return context.makeImage() ?? image
    }

    private static func context(like image: CGImage, width: Int, height: Int) -> CGContext? {
        guard let space = image.colorSpace, space.model == .rgb,
              image.alphaInfo == .premultipliedFirst || image.alphaInfo == .premultipliedLast
        else {
            return CGColorSpace(name: CGColorSpace.sRGB).flatMap { bitmap(width: width, height: height, space: $0) }
        }
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: image.bitsPerComponent,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: image.bitmapInfo
        )
    }

    private static func paint(_ image: CGImage, _ picture: ShellPicture, space: CGColorSpace) -> CGImage? {
        guard let context = bitmap(width: image.width, height: image.height, space: space) else { return image }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: rect)
        if let tint = picture.tint {
            if case let .icon(icon, _) = picture.source, tint.alpha > 0 || !icon.isTemplate {
                context.setBlendMode(.sourceAtop)
            } else {
                context.setBlendMode(.sourceIn)
            }
            context.setFillColor(tint)
            context.fill(rect)
        }
        return context.makeImage()
    }
}
