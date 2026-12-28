// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation

@MainActor @Observable
final class QuakeTerminalSettings {
    private nonisolated static let defaults = SettingsExport.QuakeTerminal.defaults()
    @ObservationIgnored var onChange: (() -> Void)?

    var enabled = QuakeTerminalSettings.defaults.enabled {
        didSet { onChange?() }
    }

    var position = QuakeTerminalSettings.defaults.position {
        didSet { onChange?() }
    }

    var widthPercent = QuakeTerminalSettings.defaults.widthPercent {
        didSet {
            let normalized = QuakeTerminalGeometryPolicy.normalizedDimensionPercent(widthPercent)
            if normalized != widthPercent {
                widthPercent = normalized
                return
            }
            onChange?()
        }
    }

    var heightPercent = QuakeTerminalSettings.defaults.heightPercent {
        didSet {
            let normalized = QuakeTerminalGeometryPolicy.normalizedDimensionPercent(heightPercent)
            if normalized != heightPercent {
                heightPercent = normalized
                return
            }
            onChange?()
        }
    }

    var animationDuration = QuakeTerminalSettings.defaults.animationDuration {
        didSet { onChange?() }
    }

    var autoHide = QuakeTerminalSettings.defaults.autoHide {
        didSet { onChange?() }
    }

    var opacity = QuakeTerminalSettings.defaults.opacity ?? 1.0 {
        didSet { onChange?() }
    }

    var backgroundEffect = QuakeTerminalSettings.defaults.backgroundEffect {
        didSet { onChange?() }
    }

    var backgroundBlurRadius = QuakeTerminalSettings.defaults.backgroundBlurRadius
        ?? QuakeTerminalAppearancePolicy.disabledBackgroundBlurRadius
    {
        didSet {
            let normalized = QuakeTerminalAppearancePolicy.normalizedBackgroundBlurRadius(backgroundBlurRadius)
            if normalized != backgroundBlurRadius {
                backgroundBlurRadius = normalized
                return
            }
            onChange?()
        }
    }

    var transparentPopOutTitleBar = QuakeTerminalSettings.defaults.transparentPopOutTitleBar ?? false {
        didSet { onChange?() }
    }

    var monitorMode = QuakeTerminalSettings.defaults.monitorMode ?? .focusedWindow {
        didSet { onChange?() }
    }

    var provider = QuakeTerminalSettings.defaults.provider ?? .ghostty {
        didSet { onChange?() }
    }

    var kitty = QuakeTerminalSettings.defaults.kitty ?? KittyQuakeSettings() {
        didSet {
            let normalized = kitty.normalized()
            if normalized != kitty {
                kitty = normalized
                return
            }
            onChange?()
        }
    }

    var foot = QuakeTerminalSettings.defaults.foot ?? FootQuakeSettings() {
        didSet {
            let normalized = foot.normalized()
            if normalized != foot {
                foot = normalized
                return
            }
            onChange?()
        }
    }

    func export() -> SettingsExport.QuakeTerminal {
        SettingsExport.QuakeTerminal(
            enabled: enabled,
            position: position,
            widthPercent: widthPercent,
            heightPercent: heightPercent,
            animationDuration: animationDuration,
            autoHide: autoHide,
            opacity: opacity,
            backgroundEffect: backgroundEffect,
            backgroundBlurRadius: backgroundBlurRadius,
            transparentPopOutTitleBar: transparentPopOutTitleBar,
            monitorMode: monitorMode,
            provider: provider,
            kitty: kitty.isNative ? nil : kitty,
            foot: foot.isDefault ? nil : foot
        )
    }

    func apply(_ values: SettingsExport.QuakeTerminal, baseline: SettingsExport.QuakeTerminal) {
        enabled = values.enabled
        position = values.position
        widthPercent = QuakeTerminalGeometryPolicy.normalizedDimensionPercent(values.widthPercent)
        heightPercent = QuakeTerminalGeometryPolicy.normalizedDimensionPercent(values.heightPercent)
        animationDuration = values.animationDuration
        autoHide = values.autoHide
        opacity = values.opacity ?? baseline.opacity ?? 1.0
        backgroundEffect = values.backgroundEffect
        backgroundBlurRadius = QuakeTerminalAppearancePolicy.normalizedBackgroundBlurRadius(
            values.backgroundBlurRadius
                ?? baseline.backgroundBlurRadius
                ?? QuakeTerminalAppearancePolicy.disabledBackgroundBlurRadius
        )
        transparentPopOutTitleBar = values.transparentPopOutTitleBar ?? baseline.transparentPopOutTitleBar ?? false
        monitorMode = values.monitorMode ?? baseline.monitorMode ?? .focusedWindow
        provider = values.provider ?? baseline.provider ?? .ghostty
        kitty = values.kitty ?? baseline.kitty ?? KittyQuakeSettings()
        foot = values.foot ?? baseline.foot ?? FootQuakeSettings()
    }
}
