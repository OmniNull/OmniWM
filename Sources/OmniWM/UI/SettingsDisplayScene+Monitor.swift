// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension SettingsDisplayScene {
    private static let drawnWidth: CGFloat = 1100

    @MainActor
    init(
        monitor: Monitor, layout: LayoutType, showsOneWindow: Bool = false, oneWindow: SingleWindowFit? = nil,
        controller: WMController, isDark: Bool, isLaptop: Bool? = nil
    ) {
        let settings = controller.settings
        let working = controller.computeMonitorWorkingFrame(for: monitor)
        let niri = settings.niri.resolved(for: monitor)
        let dwindle = settings.dwindle.resolved(for: monitor)
        let span = niri.defaultContainerPrimarySpan ?? settings.niri.automaticShare(niri)
        let windows: Windows = if showsOneWindow {
            .single(
                oneWindow ?? (layout == .dwindle ? dwindle.singleWindowFit : niri.singleWindowFit),
                columnSpan: span
            )
        } else if layout == .dwindle {
            .splits(ratio: Double(dwindle.defaultSplitRatio))
        } else {
            .columns(visible: niri.fitsVisibleContainerCount ? niri.visibleContainerCount : nil, span: span)
        }
        let gap: CGFloat = if case let .single(fit, _) = windows, fit.mode != .containerPrimarySpan {
            0
        } else if layout == .dwindle, !dwindle.useGlobalGaps {
            dwindle.innerGap
        } else {
            settings.gaps.resolved(for: monitor).innerGap
        }
        let zoom = max(1, monitor.frame.width / Self.drawnWidth)
        let menuBar = max(0, monitor.frame.maxY - monitor.visibleFrame.maxY)
        let left = (working.minX - monitor.frame.minX) * zoom
        let right = (monitor.frame.maxX - working.maxX) * zoom
        let top = menuBar + max(0, monitor.frame.maxY - working.maxY - menuBar) * zoom
        let bottom = (working.minY - monitor.frame.minY) * zoom
        var border = BorderConfig.from(settings: settings, isDark: isDark)
        border.width *= zoom
        self.init(
            displaySize: monitor.frame.size,
            workingFrame: CGRect(
                x: left, y: top, width: max(1, monitor.frame.width - left - right),
                height: max(1, monitor.frame.height - top - bottom)
            ),
            menuBarHeight: menuBar,
            isLaptop: isLaptop ?? (CGDisplayIsBuiltin(monitor.displayId) != 0),
            hasNotch: monitor.hasNotch,
            orientation: settings.monitors.effectiveOrientation(for: monitor),
            windows: windows,
            gap: gap * zoom,
            border: border
        )
    }
}

extension Monitor {
    func pictureWidth(fitting size: CGSize) -> CGFloat {
        min(size.width, size.height * frame.width / max(1, frame.height))
    }
}
