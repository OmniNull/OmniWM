// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension NiriWindow {
    func applyLayout(
        _ layout: NiriWindowLayout,
        sizingMode: SizingMode,
        within geometry: NiriContainerLayoutFrames,
        at time: TimeInterval
    ) -> CGRect {
        switch sizingMode {
        case .fullscreen,
             .maximized:
            applyUnanimatedLayout(layout, within: geometry)
        case .normal:
            applyAnimatedLayout(layout, within: geometry, at: time)
        }
    }

    private func applyUnanimatedLayout(
        _ layout: NiriWindowLayout,
        within geometry: NiriContainerLayoutFrames
    ) -> CGRect {
        applyResolvedLayout(layout, orientation: geometry.orientation)
        return applyRenderedFrame(layout.renderedBaseFrame, within: geometry)
    }

    private func applyAnimatedLayout(
        _ layout: NiriWindowLayout,
        within geometry: NiriContainerLayoutFrames,
        at time: TimeInterval
    ) -> CGRect {
        applyResolvedLayout(layout, orientation: geometry.orientation)
        let frame = animatedFrame(
            from: layout.renderedBaseFrame,
            within: geometry.renderedClampRect,
            at: time,
            orientation: geometry.orientation,
            staysBelowTopBar: geometry.topBarReserve > 0
        )
        return applyRenderedFrame(frame, within: geometry)
    }

    private func applyResolvedLayout(_ layout: NiriWindowLayout, orientation: Monitor.Orientation) {
        frame = layout.frame
        switch orientation {
        case .horizontal:
            resolvedHeight = layout.resolvedSpan
        case .vertical:
            resolvedWidth = layout.resolvedSpan
        }
    }

    private func applyRenderedFrame(
        _ frame: CGRect,
        within geometry: NiriContainerLayoutFrames
    ) -> CGRect {
        let clampedFrame = NiriMonitorPlaneGeometry.clampedFrame(
            frame,
            screenClampRect: geometry.viewFrame,
            orientation: geometry.orientation
        )
        let roundedFrame = clampedFrame.roundedToPhysicalPixels(scale: geometry.scale)
        renderedFrame = roundedFrame
        return roundedFrame
    }

    func animatedFrame(
        from renderedBaseFrame: CGRect,
        within containerRect: CGRect,
        at time: TimeInterval,
        orientation: Monitor.Orientation,
        staysBelowTopBar: Bool
    ) -> CGRect {
        let windowOffset = renderOffset(at: time)
        var offsetFrame = renderedBaseFrame.offsetBy(dx: windowOffset.x, dy: windowOffset.y)
        if heightAnimation != nil {
            offsetFrame.size.height = max(1, offsetFrame.height + renderHeightOffset(at: time))
        }
        if widthAnimation != nil {
            offsetFrame.size.width = max(1, offsetFrame.width + renderWidthOffset(at: time))
        }
        if let transferResize, transferResize.orientation == orientation {
            transferResize.apply(to: &offsetFrame, at: time)
        }
        var topLimit = containerRect.maxY
        if staysBelowTopBar {
            topLimit = min(topLimit, renderedBaseFrame.maxY)
            let room = max(renderedBaseFrame.height, topLimit - containerRect.minY)
            offsetFrame.size.height = min(offsetFrame.height, room)
        }
        switch orientation {
        case .horizontal:
            let maxY = topLimit - offsetFrame.height
            let minY = staysBelowTopBar ? min(containerRect.minY, maxY) : containerRect.minY
            if maxY >= minY, columnExitOrientation != .horizontal {
                offsetFrame.origin.y = min(max(offsetFrame.origin.y, minY), maxY)
            }
        case .vertical:
            let minX = containerRect.minX
            let maxX = containerRect.maxX - offsetFrame.width
            if maxX >= minX, columnExitOrientation != .vertical {
                offsetFrame.origin.x = min(max(offsetFrame.origin.x, minX), maxX)
            }
            if let containmentFrame = moveYContainmentFrame,
               renderedBaseFrame.minY >= containmentFrame.minY,
               renderedBaseFrame.maxY <= containmentFrame.maxY
            {
                let minY = containmentFrame.minY
                let maxY = containmentFrame.maxY - offsetFrame.height
                if maxY >= minY {
                    offsetFrame.origin.y = min(max(offsetFrame.origin.y, minY), maxY)
                }
            }
        }
        return offsetFrame
    }
}

extension NiriWindow {
    struct TransferCrossing {
        let leadingIndex: Int
        let trailingIndex: Int
        let distance: CGFloat
        let turn: CGFloat
    }

    struct TransferResize {
        var timing: SpringAnimation.UnitDecay
        let curve: CGFloat
        let orientation: Monitor.Orientation
        let origin: CGFloat
        let span: CGFloat
        let crossing: TransferCrossing?
        let stackedOrigin: CGFloat
        let stackedSpan: CGFloat

        var axis: AnimationAxes {
            orientation == .horizontal ? .vertical : .horizontal
        }

        func apply(to frame: inout CGRect, at time: TimeInterval) {
            let remaining = timing.remaining(at: time)
            let horizontal = orientation == .horizontal
            var position = horizontal ? frame.minY : frame.minX
            var size = horizontal ? frame.height : frame.width
            if let crossing {
                let incoming = remaining > crossing.turn
                let separation = (remaining - crossing.turn) / (incoming ? 1 - crossing.turn : crossing.turn)
                let growth = separation * separation
                position = stackedOrigin + ((incoming ? origin : position) - stackedOrigin) * growth
                size = stackedSpan + ((incoming ? span : size) - stackedSpan) * growth
            } else {
                let fraction = remaining * (1 - curve * (1 - remaining))
                position += (origin - position) * fraction
                size += (span - size) * fraction
            }
            if horizontal {
                frame.origin.y = position
                frame.size.height = size
            } else {
                frame.origin.x = position
                frame.size.width = size
            }
        }
    }
}
