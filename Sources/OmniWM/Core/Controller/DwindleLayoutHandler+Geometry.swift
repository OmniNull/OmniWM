// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

extension DwindleLayoutHandler {
    func geometryContext(
        monitor: LayoutMonitorSnapshot,
        settings: ResolvedDwindleSettings
    ) -> DwindleAnimationGeometryContext {
        let reservation = tabRailReservation
        return DwindleAnimationGeometryContext(
            monitorId: monitor.monitorId,
            displayId: monitor.displayId,
            workingFrame: monitor.workingFrame,
            borderSafeFillFrame: monitor.borderSafeFillFrame,
            fullscreenLayoutFrame: monitor.fullscreenLayoutFrame,
            scale: monitor.scale,
            settings: settings,
            tabRailWidth: reservation.width,
            tabRailEdge: reservation.edge
        )
    }

    var tabRailReservation: (width: CGFloat, edge: TabRailPosition) {
        guard let controller else { return (TabRailStyle.compact.reservedWidth, TabRailStyle.compact.edge) }
        let style = controller.tabRailStyle
        return (controller.tabRailReservedWidth(for: style), style.edge)
    }

    func geometryContext(
        monitor: Monitor,
        settings: ResolvedDwindleSettings
    ) -> DwindleAnimationGeometryContext? {
        guard let controller else { return nil }
        return geometryContext(
            monitor: controller.layoutRefreshController.buildMonitorSnapshot(for: monitor),
            settings: settings
        )
    }

    func applyResolvedSettings(
        _ settings: ResolvedDwindleSettings,
        to engine: DwindleLayoutEngine
    ) {
        engine.settings.smartSplit = settings.smartSplit
        engine.settings.defaultSplitRatio = settings.defaultSplitRatio
        engine.settings.splitWidthMultiplier = settings.splitWidthMultiplier
        engine.settings.singleWindowFit = settings.singleWindowFit
        engine.settings.innerGap = settings.innerGap
        let reservation = tabRailReservation
        engine.tabRailWidth = reservation.width
        engine.tabRailEdge = reservation.edge
    }

    func calculationSettings(
        _ resolved: ResolvedDwindleSettings,
        from engine: DwindleLayoutEngine
    ) -> DwindleSettings {
        var settings = engine.settings
        settings.smartSplit = resolved.smartSplit
        settings.defaultSplitRatio = resolved.defaultSplitRatio
        settings.splitWidthMultiplier = resolved.splitWidthMultiplier
        settings.singleWindowFit = resolved.singleWindowFit
        settings.innerGap = resolved.innerGap
        return settings
    }
}
