// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct WorkspaceBarSplitLayout: Equatable {
    let activeFrame: CGRect
    let secondaryFrame: CGRect?
}

struct WorkspaceBarZones: Equatable {
    let notch: ClosedRange<CGFloat>?
    let mode: WorkspaceBarFullWidthNotchMode

    func resizeAnchor(for lane: ShellLane, vertical: Bool) -> CGPoint? {
        let fraction: CGFloat
        switch lane {
        case .leading: fraction = 0
        case .trailing: fraction = 1
        case .center:
            switch mode {
            case .leftOfNotch where notch != nil: fraction = 1
            case .rightOfNotch where notch != nil: fraction = 0
            case .splitAroundNotch where notch != nil: return nil
            default: fraction = 0.5
            }
        }
        return vertical ? CGPoint(x: 0, y: fraction) : CGPoint(x: fraction, y: 0)
    }
}

struct WorkspaceBarSplitAvailableWidths: Equatable {
    let active: CGFloat
    let secondary: CGFloat
}

private struct WorkspaceBarSplitMetrics {
    let frame: CGRect
    let activeAnchor: CGFloat
    let secondaryAnchor: CGFloat
    let availableActive: CGFloat
    let availableSecondary: CGFloat
    let inverted: Bool
}

struct WorkspaceBarGeometry: Equatable {
    static let cornerRadius: CGFloat = 8
    static let notchGap: CGFloat = 8
    static let minimumSplitSideSpace: CGFloat = 60
    static let minimumIslandWidth: CGFloat = 40
    let effectivePosition: WorkspaceBarPosition
    let menuBarHeight: CGFloat
    let barHeight: CGFloat
    let reservedInsets: Struts

    static func resolve(
        monitor: Monitor,
        resolved: ResolvedBarSettings,
        isVisible: Bool,
        menuBarHeight: CGFloat? = nil
    ) -> WorkspaceBarGeometry {
        let resolvedMenuBarHeight = menuBarHeight ?? self.menuBarHeight(for: monitor)
        let isFill = resolved.notchMode == .fillLeftOfNotch
        let effectivePosition = isFill ? WorkspaceBarPosition.overlappingMenuBar : effectivePosition(
            for: monitor,
            resolved: resolved
        )
        let barHeight = isFill ? resolvedMenuBarHeight : max(0, CGFloat(resolved.height))
        let reservedInset = resolved.autoHide ? 0 : (isVisible && resolved.reserveLayoutSpace ? barHeight : 0)

        var insets = Struts.zero
        switch effectivePosition {
        case .overlappingMenuBar:
            if reservedInset > 0 {
                let y = isFill
                    ? monitor.frame.maxY - barHeight
                    : overMenuBarOriginY(monitor: monitor, resolved: resolved, barHeight: barHeight)
                insets.top = max(0, monitor.visibleFrame.maxY - y)
            }
        case .belowMenuBar:
            if reservedInset > 0 {
                let visibleMenuBarHeight = max(0, monitor.frame.maxY - monitor.visibleFrame.maxY)
                insets.top = reservedInset + max(0, resolvedMenuBarHeight - visibleMenuBarHeight)
            }
        case .bottom: insets.bottom = reservedInset
        case .left: insets.left = reservedInset
        case .right: insets.right = reservedInset
        }
        return WorkspaceBarGeometry(
            effectivePosition: effectivePosition,
            menuBarHeight: resolvedMenuBarHeight,
            barHeight: barHeight,
            reservedInsets: insets
        )
    }

    static func overMenuBarOriginY(monitor: Monitor, resolved: ResolvedBarSettings, barHeight: CGFloat) -> CGFloat {
        let top = resolved.fullWidth ? monitor.frame.maxY - barHeight : monitor.visibleFrame.maxY
        return constrainedOriginY(top + CGFloat(resolved.yOffset), height: barHeight, screenFrame: monitor.frame)
    }

    static func constrainedOriginY(_ originY: CGFloat, height: CGFloat, screenFrame: CGRect) -> CGFloat {
        max(screenFrame.minY, min(originY, screenFrame.maxY - height))
    }

    func frame(
        fittingLength: CGFloat,
        monitor: Monitor,
        resolved: ResolvedBarSettings
    ) -> CGRect {
        if resolved.notchMode == .fillLeftOfNotch {
            return fillLeftOfNotchFrame(for: monitor, requestedWidth: resolved.fillLeftOfNotchWidth?.points)
        }
        if resolved.fullWidth {
            return fullWidthFrame(monitor: monitor, resolved: resolved)
        }

        if effectivePosition.isVertical {
            let length = min(max(fittingLength, Self.minimumIslandWidth), monitor.visibleFrame.height)
            return CGRect(
                x: (effectivePosition == .left ? monitor.visibleFrame.minX : monitor.visibleFrame.maxX - barHeight)
                    + CGFloat(resolved.xOffset),
                y: monitor.visibleFrame.midY - length / 2 + CGFloat(resolved.yOffset),
                width: barHeight, height: length
            )
        }
        let width = min(
            max(fittingLength, Self.minimumIslandWidth),
            availableWidth(monitor: monitor, resolved: resolved)
        )
        let centerX = effectivePosition == .bottom ? monitor.visibleFrame.midX : monitor.frame.midX
        var x = centerX - width / 2
        if let anchor = rightOfNotchAnchor(monitor: monitor, resolved: resolved) {
            x = anchor
        }
        var y = originY(for: monitor)

        x += CGFloat(resolved.xOffset)
        y += CGFloat(resolved.yOffset)

        return CGRect(x: x, y: y, width: width, height: barHeight)
    }

    func zones(frame: CGRect, monitor: Monitor, resolved: ResolvedBarSettings) -> WorkspaceBarZones? {
        if resolved.notchMode == .fillLeftOfNotch {
            return WorkspaceBarZones(notch: nil, mode: .off)
        }
        guard resolved.fullWidth else { return nil }
        let notch = effectivePosition == .overlappingMenuBar && monitor.hasNotch ? monitor.notchRange : nil
        return WorkspaceBarZones(
            notch: notch.map { $0.lowerBound - frame.minX ... $0.upperBound - frame.minX },
            mode: resolved.fullWidthNotchMode
        )
    }

    private func fullWidthFrame(monitor: Monitor, resolved: ResolvedBarSettings) -> CGRect {
        let visible = monitor.visibleFrame
        if effectivePosition.isVertical {
            return CGRect(
                x: (effectivePosition == .left ? visible.minX : visible.maxX - barHeight) + CGFloat(resolved.xOffset),
                y: visible.minY,
                width: barHeight,
                height: visible.height
            )
        }
        let overMenuBar = effectivePosition == .overlappingMenuBar
        let span = overMenuBar || resolved.fullWidthIgnoresDock ? monitor.frame : visible
        return CGRect(
            x: span.minX,
            y: overMenuBar
                ? Self.overMenuBarOriginY(monitor: monitor, resolved: resolved, barHeight: barHeight)
                : Self.constrainedOriginY(
                    originY(for: monitor) + CGFloat(resolved.yOffset),
                    height: barHeight,
                    screenFrame: monitor.frame
                ),
            width: span.width,
            height: barHeight
        )
    }

    func autoHideRegions(
        frame: CGRect,
        monitor: Monitor,
        resolved: ResolvedBarSettings
    ) -> (activation: CGRect, retention: CGRect) {
        let activation: CGRect
        let retention: CGRect
        switch effectivePosition {
        case .overlappingMenuBar,
             .belowMenuBar:
            let edge = resolved.yOffset == 0 || resolved.notchMode == .fillLeftOfNotch
                ? monitor.frame.maxY : frame.maxY
            activation = CGRect(x: frame.minX, y: edge - 1, width: frame.width, height: 1)
            retention = CGRect(
                x: monitor.frame.minX,
                y: frame.minY,
                width: monitor.frame.width,
                height: edge - frame.minY
            )
        case .bottom:
            activation = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 1)
            retention = CGRect(x: monitor.frame.minX, y: frame.minY, width: monitor.frame.width, height: frame.height)
        case .left:
            activation = CGRect(x: frame.minX, y: frame.minY, width: 1, height: frame.height)
            retention = CGRect(x: frame.minX, y: monitor.frame.minY, width: frame.width, height: monitor.frame.height)
        case .right:
            activation = CGRect(x: frame.maxX - 1, y: frame.minY, width: 1, height: frame.height)
            retention = CGRect(x: frame.minX, y: monitor.frame.minY, width: frame.width, height: monitor.frame.height)
        }
        return (activation.intersection(monitor.frame), retention.intersection(monitor.frame))
    }

    func availableWidth(monitor: Monitor, resolved: ResolvedBarSettings) -> CGFloat {
        guard let anchor = rightOfNotchAnchor(monitor: monitor, resolved: resolved) else {
            return monitor.frame.width
        }
        return max(0, monitor.frame.maxX - anchor - CGFloat(resolved.xOffset))
    }

    private func rightOfNotchAnchor(monitor: Monitor, resolved: ResolvedBarSettings) -> CGFloat? {
        guard resolved.notchMode == .rightOfNotch, monitor.hasNotch,
              let notch = monitor.notchRange
        else { return nil }
        return notch.upperBound + Self.notchGap
    }

    func splitFrame(
        activeWidth: CGFloat,
        secondaryWidth: CGFloat?,
        monitor: Monitor,
        resolved: ResolvedBarSettings
    ) -> WorkspaceBarSplitLayout? {
        guard let metrics = splitMetrics(monitor: monitor, resolved: resolved) else { return nil }

        let zoneWidth = min(
            max(CGFloat(resolved.notchActiveZoneWidth), Self.minimumSplitSideSpace),
            metrics.availableActive
        )
        let y = originY(for: monitor)
        let activeSize = max(activeWidth, Self.minimumIslandWidth)
        var active = if activeSize <= zoneWidth {
            CGRect(
                x: metrics.activeAnchor - zoneWidth / 2 - activeSize / 2,
                y: y,
                width: activeSize,
                height: barHeight
            )
        } else {
            CGRect(
                x: metrics.activeAnchor - min(activeSize, metrics.availableActive),
                y: y,
                width: min(activeSize, metrics.availableActive),
                height: barHeight
            )
        }
        var secondary = secondaryWidth.map {
            CGRect(
                x: metrics.secondaryAnchor,
                y: y,
                width: min($0, metrics.availableSecondary),
                height: barHeight
            )
        }

        if metrics.inverted {
            active = Self.mirrored(active, in: metrics.frame)
            secondary = secondary.map { Self.mirrored($0, in: metrics.frame) }
        }

        let dx = CGFloat(resolved.xOffset)
        let dy = CGFloat(resolved.yOffset)
        return WorkspaceBarSplitLayout(
            activeFrame: active.offsetBy(dx: dx, dy: dy),
            secondaryFrame: secondary?.offsetBy(dx: dx, dy: dy)
        )
    }

    func splitAvailableWidths(
        monitor: Monitor,
        resolved: ResolvedBarSettings
    ) -> WorkspaceBarSplitAvailableWidths? {
        guard let metrics = splitMetrics(monitor: monitor, resolved: resolved) else { return nil }
        return WorkspaceBarSplitAvailableWidths(
            active: metrics.availableActive,
            secondary: metrics.availableSecondary
        )
    }

    func originY(for monitor: Monitor) -> CGFloat {
        switch effectivePosition {
        case .overlappingMenuBar: monitor.visibleFrame.maxY
        case .belowMenuBar:
            min(monitor.visibleFrame.maxY, monitor.frame.maxY - menuBarHeight) - barHeight
        case .bottom,
             .left,
             .right: monitor.visibleFrame.minY
        }
    }

    static func effectivePosition(
        for monitor: Monitor,
        resolved: ResolvedBarSettings
    ) -> WorkspaceBarPosition {
        if monitor.hasNotch,
           resolved.notchMode == .moveBelowMenuBar
           || (resolved.notchMode == .rightOfNotch && monitor.notchRange == nil),
           resolved.position == .overlappingMenuBar
        {
            return .belowMenuBar
        }
        return resolved.position
    }

    static let hiddenMenuBarHeight: CGFloat = 28

    static func menuBarHeight(for monitor: Monitor) -> CGFloat {
        let height = monitor.frame.maxY - monitor.visibleFrame.maxY
        return max(monitor.notchHeight, height > 1 ? height : hiddenMenuBarHeight)
    }

    private func splitMetrics(
        monitor: Monitor,
        resolved: ResolvedBarSettings
    ) -> WorkspaceBarSplitMetrics? {
        guard resolved.notchMode.isSplit else { return nil }

        let frame = monitor.frame
        let virtualNotch = frame.midX ... frame.midX
        let notch = monitor.hasNotch ? (monitor.notchRange ?? virtualNotch) : virtualNotch
        let inverted = resolved.notchMode == .splitActiveRight
        let oriented = inverted ? Self.mirrored(notch, in: frame) : notch
        let activeAnchor = oriented.lowerBound - Self.notchGap
        let secondaryAnchor = oriented.upperBound + Self.notchGap
        let availableActive = activeAnchor - frame.minX
        let availableSecondary = frame.maxX - secondaryAnchor
        guard availableActive >= Self.minimumSplitSideSpace,
              availableSecondary >= Self.minimumSplitSideSpace
        else {
            return nil
        }
        return WorkspaceBarSplitMetrics(
            frame: frame,
            activeAnchor: activeAnchor,
            secondaryAnchor: secondaryAnchor,
            availableActive: availableActive,
            availableSecondary: availableSecondary,
            inverted: inverted
        )
    }

    private static func mirroredX(_ x: CGFloat, in frame: CGRect) -> CGFloat {
        frame.minX + frame.maxX - x
    }

    private static func mirrored(_ range: ClosedRange<CGFloat>, in frame: CGRect) -> ClosedRange<CGFloat> {
        mirroredX(range.upperBound, in: frame) ... mirroredX(range.lowerBound, in: frame)
    }

    private static func mirrored(_ rect: CGRect, in frame: CGRect) -> CGRect {
        CGRect(x: mirroredX(rect.maxX, in: frame), y: rect.minY, width: rect.width, height: rect.height)
    }
}

extension WorkspaceBarGeometry {
    static func automaticFillLeftOfNotchWidth(on monitor: Monitor) -> CGFloat {
        let frame = monitor.frame
        let virtualNotch = frame.midX ... frame.midX
        let notch = monitor.hasNotch ? (monitor.notchRange ?? virtualNotch) : virtualNotch
        return max(0, notch.lowerBound - notchGap - frame.minX)
    }

    private func fillLeftOfNotchFrame(for monitor: Monitor, requestedWidth: Double?) -> CGRect {
        let frame = monitor.frame
        let available = Self.automaticFillLeftOfNotchWidth(on: monitor)
        let width = requestedWidth.map { min(available, max(CGFloat($0), Self.minimumIslandWidth)) } ?? available
        return CGRect(
            x: frame.minX,
            y: frame.maxY - menuBarHeight,
            width: width,
            height: menuBarHeight
        )
    }
}
