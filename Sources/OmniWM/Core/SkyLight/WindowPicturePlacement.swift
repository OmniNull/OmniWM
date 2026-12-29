// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct WindowShadowMargins: Equatable, Sendable {
    static let activeWindow = WindowShadowMargins(left: 56, top: 38, right: 56, bottom: 74)

    let left: CGFloat
    let top: CGFloat
    let right: CGFloat
    let bottom: CGFloat

    init(left: CGFloat, top: CGFloat, right: CGFloat, bottom: CGFloat) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    init(around window: CGRect, within frame: CGRect) {
        self.init(
            left: max(0, window.minX - frame.minX), top: max(0, window.minY - frame.minY),
            right: max(0, frame.maxX - window.maxX), bottom: max(0, frame.maxY - window.maxY)
        )
    }

    func enlarged(to other: Self) -> Self {
        Self(
            left: max(left, other.left), top: max(top, other.top),
            right: max(right, other.right), bottom: max(bottom, other.bottom)
        )
    }

    func whole(around size: CGSize) -> CGSize {
        CGSize(width: left + size.width + right, height: top + size.height + bottom)
    }
}

struct WindowOutline: Equatable, Sendable {
    let size: CGSize
    let margins: WindowShadowMargins
}

struct WindowPicturePlacement: Equatable, Sendable {
    let requestedPixels: CGSize
    let naturalScale: CGFloat?

    init(of window: WindowOutline, fitting windowPixels: CGSize) {
        self.init(of: window, windowPixels: windowPixels, naturalScale: nil)
    }

    init(of window: WindowOutline, naturalScale: CGFloat) {
        self.init(
            of: window,
            windowPixels: CGSize(width: window.size.width * naturalScale, height: window.size.height * naturalScale),
            naturalScale: naturalScale
        )
    }

    private init(of window: WindowOutline, windowPixels: CGSize, naturalScale: CGFloat?) {
        let whole = window.margins.enlarged(to: .activeWindow).whole(around: window.size)
        requestedPixels = CGSize(
            width: (windowPixels.width / window.size.width * whole.width).rounded(.up),
            height: (windowPixels.height / window.size.height * whole.height).rounded(.up)
        )
        self.naturalScale = naturalScale
    }

    func rect(of window: WindowOutline) -> CGRect {
        let whole = window.margins.whole(around: window.size)
        let fitting = min(requestedPixels.width / whole.width, requestedPixels.height / whole.height)
        let scale = min(naturalScale ?? fitting, fitting)
        return CGRect(
            x: window.margins.left * scale, y: window.margins.top * scale,
            width: window.size.width * scale, height: window.size.height * scale
        )
    }

    func size(_ current: CGSize, capturedAs wholePoints: CGSize?) -> CGSize {
        let rounding: CGFloat = 1
        guard let wholePoints else { return current }
        let isUnchanged = if naturalScale != nil {
            abs(wholePoints.width - current.width) <= rounding && abs(wholePoints.height - current.height) <= rounding
        } else {
            (wholePoints.width - rounding) * current.height <= current.width * wholePoints.height
                && (wholePoints.height - rounding) * current.width <= current.height * wholePoints.width
        }
        return isUnchanged ? current : wholePoints
    }
}
