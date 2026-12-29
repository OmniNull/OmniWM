// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

enum NiriPictureContent {
    case image(CGImage)
    case preview(OverviewPreviewFrame)

    var image: CGImage? {
        if case let .image(image) = self { image } else { nil }
    }

    var preview: OverviewPreviewFrame? {
        if case let .preview(frame) = self { frame } else { nil }
    }

    var layerContents: AnyObject {
        switch self {
        case let .image(image): image
        case let .preview(frame): frame.surface
        }
    }

    func contentsRect(filling size: CGSize) -> CGRect {
        let crop: CGRect
        let pixelSize: CGSize
        switch self {
        case let .image(image):
            crop = CGRect(x: 0, y: 0, width: 1, height: 1)
            pixelSize = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
        case let .preview(frame):
            crop = frame.layerContentsRect
            pixelSize = frame.pixelSize
        }
        guard size.hasFinitePositiveDimensions() else { return crop }

        let widthScale = size.width / (pixelSize.width * crop.width)
        let heightScale = size.height / (pixelSize.height * crop.height)
        if widthScale > heightScale {
            return crop.insetBy(dx: 0, dy: crop.height * (1 - heightScale / widthScale) / 2)
        }
        if heightScale > widthScale {
            return crop.insetBy(dx: crop.width * (1 - widthScale / heightScale) / 2, dy: 0)
        }
        return crop
    }

    func matches(_ other: Self?) -> Bool {
        switch (self, other) {
        case let (.image(lhs), .image(rhs)): lhs === rhs
        case let (.preview(lhs), .preview(rhs)): lhs === rhs
        default: false
        }
    }
}
