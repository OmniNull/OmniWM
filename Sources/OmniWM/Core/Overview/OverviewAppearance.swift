// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import Foundation
import QuartzCore

struct OverviewAppearance: Equatable {
    let backdrop: SettingsColor
    let normalBorder: SettingsColor
    let hoveredBorder: SettingsColor
    let selectedBorder: SettingsColor
    let focusBorder: BorderConfig?

    @MainActor
    init(settings: SettingsStore, isDark: Bool, desktopGradient: BorderGradient? = nil) {
        backdrop = settings.overview.backdropColor
        normalBorder = settings.overview.normalBorderColor
        hoveredBorder = settings.overview.hoveredBorderColor
        if settings.overview.matchFocusBorder {
            let config = BorderConfig.from(settings: settings, isDark: isDark, desktopGradient: desktopGradient)
            selectedBorder = config.color
            focusBorder = config
        } else {
            selectedBorder = settings.overview.selectedBorderColor
            focusBorder = nil
        }
    }

    var renderPalette: OverviewRenderPalette {
        OverviewRenderPalette(
            backdropColor: backdrop,
            normalBorderColor: normalBorder,
            hoveredBorderColor: hoveredBorder,
            selectedBorderColor: selectedBorder,
            focusBorder: focusBorder
        )
    }
}

@MainActor
struct OverviewPresentation {
    private(set) var configuredScale: CGFloat
    private var appearance: OverviewAppearance
    private(set) var renderPalette: OverviewRenderPalette

    init(controller: WMController) {
        appearance = OverviewAppearance(
            settings: controller.settings, isDark: controller.borderUsesDarkAppearance,
            desktopGradient: controller.desktopBorderGradient
        )
        configuredScale = OverviewLayoutCalculator.clampedScale(CGFloat(controller.settings.overview.zoom))
        renderPalette = appearance.renderPalette
    }

    mutating func update(controller: WMController) -> (scaleChanged: Bool, appearanceChanged: Bool) {
        let nextConfiguredScale = OverviewLayoutCalculator.clampedScale(CGFloat(controller.settings.overview.zoom))
        let nextAppearance = OverviewAppearance(
            settings: controller.settings, isDark: controller.borderUsesDarkAppearance,
            desktopGradient: controller.desktopBorderGradient
        )
        let scaleChanged = abs(nextConfiguredScale - configuredScale) > OverviewViewportProjection.zoomEpsilon
        let appearanceChanged = nextAppearance != appearance
        configuredScale = nextConfiguredScale
        if appearanceChanged {
            appearance = nextAppearance
            renderPalette = nextAppearance.renderPalette
        }
        return (scaleChanged, appearanceChanged)
    }
}
