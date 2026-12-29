// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import IOSurface

final class OverviewPreviewFrame: Sendable {
    let surface: IOSurface
    let contentsRect: CGRect
    let pixelsPerPoint: CGFloat

    var pixelSize: CGSize {
        CGSize(width: surface.width, height: surface.height)
    }

    init(
        surface: IOSurface, contentsRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), pixelsPerPoint: CGFloat = 1
    ) {
        self.surface = surface
        self.contentsRect = contentsRect
        self.pixelsPerPoint = pixelsPerPoint
        surface.incrementUseCount()
    }

    convenience init?(surface: IOSurface, windowSize: CGSize, windowRect: CGRect) {
        guard surface.width > 0, surface.height > 0,
              windowSize.hasFinitePositiveDimensions(), windowRect.size.hasFinitePositiveDimensions()
        else { return nil }
        let width = CGFloat(surface.width)
        let height = CGFloat(surface.height)
        self.init(
            surface: surface,
            contentsRect: CGRect(
                x: windowRect.minX / width, y: windowRect.minY / height,
                width: windowRect.width / width, height: windowRect.height / height
            ),
            pixelsPerPoint: windowRect.width / windowSize.width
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

    func frame(placingWindowAtTopLeftOf bounds: CGRect) -> CGRect {
        let size = CGSize(width: pixelSize.width / pixelsPerPoint, height: pixelSize.height / pixelsPerPoint)
        return CGRect(
            x: bounds.minX - contentsRect.minX * size.width,
            y: bounds.maxY - (1 - contentsRect.minY) * size.height,
            width: size.width, height: size.height
        )
    }

    func covers(_ request: OverviewPreviewRequest) -> Bool {
        CGFloat(surface.width) * contentsRect.width + 1 >= CGFloat(request.pixelWidth)
            && CGFloat(surface.height) * contentsRect.height + 1 >= CGFloat(request.pixelHeight)
    }
}
