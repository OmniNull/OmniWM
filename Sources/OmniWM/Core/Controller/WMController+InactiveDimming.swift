// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMAutomation

extension WMController {
    var dimsInactiveWindows: Bool {
        surfaceReconciler.inactiveDimmer.wantsDimming
    }

    func applySurfaceBorderSettings(bordersEnabled: Bool) {
        let dimmed = dimsInactiveWindows
        surfaceReconciler.applyBorderSettings(settings.borders, bordersEnabled: bordersEnabled)
        if !dimmed, dimsInactiveWindows { axEventHandler.resolveFocusedModalParent() }
    }

    func performInactiveDimming(_ command: IPCInactiveDimmingCommand) -> ExternalCommandResult {
        var dimming = settings.borders.inactiveWindowDimming
        switch command {
        case .toggle: dimming.enabled.toggle()
        case let .set(enabled): dimming.enabled = enabled
        case let .setDirection(direction): dimming.direction = direction
        case let .setStrength(strength): dimming.strength = strength
        }
        guard dimming != settings.borders.inactiveWindowDimming else { return .noChange }
        settings.borders.inactiveWindowDimming = dimming
        borderSettingsChanged()
        return .executed
    }
}
