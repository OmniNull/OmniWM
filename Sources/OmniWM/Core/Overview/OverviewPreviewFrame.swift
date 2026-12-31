// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import IOSurface

final class OverviewPreviewFrame: Sendable {
    let surface: IOSurface
    let contentsRect: CGRect

    var pixelSize: CGSize {
        CGSize(width: surface.width, height: surface.height)
    }

    init(surface: IOSurface, contentsRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) {
        self.surface = surface
        self.contentsRect = contentsRect
        surface.incrementUseCount()
    }

    convenience init?(surface: IOSurface, windowSize: CGSize) {
        guard windowSize.hasFinitePositiveDimensions(), surface.width > 0, surface.height > 0 else { return nil }
        let widthScale = CGFloat(surface.width) / windowSize.width
        let heightScale = CGFloat(surface.height) / windowSize.height
        let scale = min(widthScale, heightScale)
        self.init(
            surface: surface,
            contentsRect: CGRect(x: 0, y: 0, width: scale / widthScale, height: scale / heightScale)
        )
    }

    deinit {
        surface.decrementUseCount()
    }
}

extension OverviewPreviewFrame {
    var layerContentsRect: CGRect {
        CGRect(
            x: contentsRect.minX, y: 1 - contentsRect.maxY,
            width: contentsRect.width, height: contentsRect.height
        )
    }

    var pixelWidth: CGFloat {
        CGFloat(surface.width) * contentsRect.width
    }

    func covers(_ request: OverviewPreviewRequest) -> Bool {
        pixelWidth + 1 >= CGFloat(request.pixelWidth)
            && CGFloat(surface.height) * contentsRect.height + 1 >= CGFloat(request.pixelHeight)
    }
}
