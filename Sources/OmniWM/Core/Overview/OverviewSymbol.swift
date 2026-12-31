// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
enum OverviewSymbol {
    private struct Key: Hashable {
        let name: String
        let size: CGFloat
        let color: CGColor
        let scale: CGFloat
    }

    private static var drawn: [Key: CGImage] = [:]

    static func image(_ name: String, size: CGFloat, color: CGColor, scale: CGFloat) -> CGImage? {
        let key = Key(name: name, size: size, color: color, scale: scale)
        if let image = drawn[key] { return image }
        let image = draw(name, size: size, color: color, scale: scale)
        drawn[key] = image
        return image
    }

    private static func draw(_ name: String, size: CGFloat, color: CGColor, scale: CGFloat) -> CGImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return nil }
        let pixels = CGSize(width: ceil(symbol.size.width * scale), height: ceil(symbol.size.height * scale))
        guard let context = CGContext(
            data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let frame = CGRect(origin: .zero, size: pixels)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        symbol.draw(in: frame)
        NSGraphicsContext.restoreGraphicsState()
        context.setBlendMode(.sourceIn)
        context.setFillColor(color)
        context.fill(frame)
        return context.makeImage()
    }
}

extension OverviewControl {
    var symbolName: String? {
        switch self {
        case .zoom(.closer): "plus.magnifyingglass"
        case .zoom(.farther): "minus.magnifyingglass"
        case .move,
             .newWorkspace,
             .workspace,
             .zoom: nil
        }
    }
}
