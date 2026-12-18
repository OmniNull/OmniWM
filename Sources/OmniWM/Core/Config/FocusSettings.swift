// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import Foundation
import OmniWMIPC

@MainActor @Observable
final class FocusSettings {
    private nonisolated static let defaults = SettingsExport.Focus.defaults()
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onParkingEdgeSettingsChange: (() -> Void)?

    nonisolated static let edgeNavigationIntervalRange = 0.25 ... 2.0
    nonisolated static let edgeNavigationIntervalStep = 0.25

    nonisolated static func normalizedEdgeNavigationInterval(_ value: Double) -> Double {
        guard value.isFinite else { return defaults.edgeNavigationInterval }
        let clamped = min(max(value, edgeNavigationIntervalRange.lowerBound), edgeNavigationIntervalRange.upperBound)
        return (clamped / edgeNavigationIntervalStep).rounded() * edgeNavigationIntervalStep
    }

    var topmostFocusAfterClose = FocusSettings.defaults.topmostFocusAfterClose {
        didSet { onChange?() }
    }

    var followsMouse = FocusSettings.defaults.followsMouse {
        didSet { onChange?() }
    }

    var followsMouseOnlyFullyVisible = FocusSettings.defaults.followsMouseOnlyFullyVisible {
        didSet { onChange?() }
    }

    var clickFocusWithoutScrolling = FocusSettings.defaults.clickFocusWithoutScrolling {
        didSet { onChange?() }
    }

    var parkingEdgeMasksEnabled = FocusSettings.defaults.parkingEdgeMasksEnabled {
        didSet {
            guard oldValue != parkingEdgeMasksEnabled else { return }
            onParkingEdgeSettingsChange?()
            onChange?()
        }
    }

    var parkingEdgeMasksEnabledUntracked: Bool {
        _parkingEdgeMasksEnabled
    }

    var edgeNavigationEnabled = FocusSettings.defaults.edgeNavigationEnabled {
        didSet {
            guard oldValue != edgeNavigationEnabled else { return }
            onParkingEdgeSettingsChange?()
            onChange?()
        }
    }

    var edgeNavigationEnabledUntracked: Bool {
        _edgeNavigationEnabled
    }

    var edgeNavigationInterval = FocusSettings.defaults.edgeNavigationInterval {
        didSet {
            let normalized = FocusSettings.normalizedEdgeNavigationInterval(edgeNavigationInterval)
            guard normalized == edgeNavigationInterval else {
                edgeNavigationInterval = normalized
                return
            }
            onChange?()
        }
    }

    var raiseOnMouseFocus = FocusSettings.defaults.raiseOnMouseFocus {
        didSet { onChange?() }
    }

    var raiseOnMouseFocusUntracked: Bool {
        _raiseOnMouseFocus
    }

    var lockModifier = FocusSettings.defaults.lockModifier {
        didSet { onChange?() }
    }

    var moveMouseToFocusedWindow = FocusSettings.defaults.moveMouseToFocusedWindow {
        didSet { onChange?() }
    }

    var followsWindowToMonitor = FocusSettings.defaults.followsWindowToMonitor {
        didSet { onChange?() }
    }

    var crossesMonitorAtEdge = FocusSettings.defaults.crossesMonitorAtEdge {
        didSet { onChange?() }
    }

    var moveCrossesMonitorAtEdge = FocusSettings.defaults.moveCrossesMonitorAtEdge {
        didSet { onChange?() }
    }

    func export() -> SettingsExport.Focus {
        SettingsExport.Focus(
            followsMouse: followsMouse,
            topmostFocusAfterClose: topmostFocusAfterClose,
            followsMouseOnlyFullyVisible: followsMouseOnlyFullyVisible,
            clickFocusWithoutScrolling: clickFocusWithoutScrolling,
            parkingEdgeMasksEnabled: parkingEdgeMasksEnabled,
            edgeNavigationEnabled: edgeNavigationEnabled,
            edgeNavigationInterval: edgeNavigationInterval,
            raiseOnMouseFocus: raiseOnMouseFocus,
            lockModifier: lockModifier,
            moveMouseToFocusedWindow: moveMouseToFocusedWindow,
            followsWindowToMonitor: followsWindowToMonitor,
            crossesMonitorAtEdge: crossesMonitorAtEdge,
            moveCrossesMonitorAtEdge: moveCrossesMonitorAtEdge
        )
    }

    func apply(_ focus: SettingsExport.Focus) {
        topmostFocusAfterClose = focus.topmostFocusAfterClose
        followsMouse = focus.followsMouse
        followsMouseOnlyFullyVisible = focus.followsMouseOnlyFullyVisible
        clickFocusWithoutScrolling = focus.clickFocusWithoutScrolling
        parkingEdgeMasksEnabled = focus.parkingEdgeMasksEnabled
        edgeNavigationEnabled = focus.edgeNavigationEnabled
        edgeNavigationInterval = focus.edgeNavigationInterval
        raiseOnMouseFocus = focus.raiseOnMouseFocus
        lockModifier = focus.lockModifier
        moveMouseToFocusedWindow = focus.moveMouseToFocusedWindow
        followsWindowToMonitor = focus.followsWindowToMonitor
        crossesMonitorAtEdge = focus.crossesMonitorAtEdge
        moveCrossesMonitorAtEdge = focus.moveCrossesMonitorAtEdge
    }
}
