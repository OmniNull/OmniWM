// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import Foundation
import OmniWMIPC

@MainActor @Observable
final class WorkspaceBarSettings {
    private nonisolated static let defaults = SettingsExport.WorkspaceBar.defaults()
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onNotificationBadgesChange: (() -> Void)?

    var enabled = WorkspaceBarSettings.defaults.enabled {
        didSet { onChange?() }
    }

    var hoverPreviewsEnabled = WorkspaceBarSettings.defaults.hoverPreviewsEnabled {
        didSet { onChange?() }
    }

    var notificationBadges = WorkspaceBarSettings.defaults.notificationBadges {
        didSet { onNotificationBadgesChange?() }
    }

    var notificationBadgeRefreshIntervalSeconds = WorkspaceBarSettings.defaults
        .notificationBadgeRefreshIntervalSeconds
    {
        didSet {
            let normalized = Self
                .normalizedNotificationBadgeRefreshIntervalSeconds(notificationBadgeRefreshIntervalSeconds)
            guard normalized == notificationBadgeRefreshIntervalSeconds else {
                notificationBadgeRefreshIntervalSeconds = normalized
                return
            }
            onNotificationBadgesChange?()
        }
    }

    var showLabels = WorkspaceBarSettings.defaults.showLabels {
        didSet { onChange?() }
    }

    var showFloatingWindows = WorkspaceBarSettings.defaults.showFloatingWindows {
        didSet { onChange?() }
    }

    var windowLevel = WorkspaceBarSettings.defaults.windowLevel {
        didSet { onChange?() }
    }

    var position = WorkspaceBarSettings.defaults.position {
        didSet { onChange?() }
    }

    var notchMode = WorkspaceBarSettings.defaults.notchMode {
        didSet { onChange?() }
    }

    var notchActiveZoneWidth = WorkspaceBarSettings.defaults.notchActiveZoneWidth {
        didSet { onChange?() }
    }

    var fillLeftOfNotchWidth = WorkspaceBarSettings.defaults.fillLeftOfNotchWidth {
        didSet { onChange?() }
    }

    var fullWidth = WorkspaceBarSettings.defaults.fullWidth {
        didSet { onChange?() }
    }

    var fullWidthNotchMode = WorkspaceBarSettings.defaults.fullWidthNotchMode {
        didSet { onChange?() }
    }

    var fullWidthIgnoresDock = WorkspaceBarSettings.defaults.fullWidthIgnoresDock {
        didSet { onChange?() }
    }

    var systemStatsButton = WorkspaceBarSettings.defaults.systemStatsButton {
        didSet { onChange?() }
    }

    var deduplicateAppIcons = WorkspaceBarSettings.defaults.deduplicateAppIcons {
        didSet { onChange?() }
    }

    var hideEmptyWorkspaces = WorkspaceBarSettings.defaults.hideEmptyWorkspaces {
        didSet { onChange?() }
    }

    private(set) var excludedBundleIDs = SettingsExport.WorkspaceBar.normalizedExcludedBundleIDs(
        WorkspaceBarSettings.defaults.excludedBundleIDs
    ) {
        didSet { onChange?() }
    }

    private(set) var iconOverrides = SettingsExport.WorkspaceBar.normalizedIconOverrides(
        WorkspaceBarSettings.defaults.iconOverrides
    ) {
        didSet { onChange?() }
    }

    var reserveLayoutSpace = WorkspaceBarSettings.defaults.reserveLayoutSpace {
        didSet { onChange?() }
    }

    var autoHide = WorkspaceBarSettings.defaults.autoHide {
        didSet { onChange?() }
    }

    var edgeReveal = WorkspaceBarSettings.defaults.edgeReveal {
        didSet { onChange?() }
    }

    var autoHideRevealDelayMilliseconds = WorkspaceBarSettings.defaults.autoHideRevealDelayMilliseconds {
        didSet { onChange?() }
    }

    var autoHideHideDelayMilliseconds = WorkspaceBarSettings.defaults.autoHideHideDelayMilliseconds {
        didSet { onChange?() }
    }

    var revealModifier = WorkspaceBarSettings.defaults.revealModifier {
        didSet { onChange?() }
    }

    var revealHoldMilliseconds = WorkspaceBarSettings.defaults.revealHoldMilliseconds {
        didSet { onChange?() }
    }

    var hideInNativeFullscreen = WorkspaceBarSettings.defaults.hideInNativeFullscreen {
        didSet { onChange?() }
    }

    var height = WorkspaceBarSettings.defaults.height {
        didSet { onChange?() }
    }

    var backgroundOpacity = WorkspaceBarSettings.defaults.backgroundOpacity {
        didSet { onChange?() }
    }

    var inactiveIconOpacity = WorkspaceBarSettings.defaults.inactiveIconOpacity {
        didSet {
            let normalized = Self.normalizedInactiveIconOpacity(inactiveIconOpacity)
            guard normalized == inactiveIconOpacity else {
                inactiveIconOpacity = normalized
                return
            }
            onChange?()
        }
    }

    var transparentBackground = WorkspaceBarSettings.defaults.transparentBackground {
        didSet { onChange?() }
    }

    var solidBlackBackground = WorkspaceBarSettings.defaults.solidBlackBackground {
        didSet { onChange?() }
    }

    var showItemBackgrounds = WorkspaceBarSettings.defaults.showItemBackgrounds {
        didSet { onChange?() }
    }

    var showAccentHighlights = WorkspaceBarSettings.defaults.showAccentHighlights {
        didSet { onChange?() }
    }

    var xOffset = WorkspaceBarSettings.defaults.xOffset {
        didSet { onChange?() }
    }

    var yOffset = WorkspaceBarSettings.defaults.yOffset {
        didSet { onChange?() }
    }

    var accentColor = WorkspaceBarSettings.defaults.accentColor {
        didSet { onChange?() }
    }

    var textColor = WorkspaceBarSettings.defaults.textColor {
        didSet { onChange?() }
    }

    var monitorOverrides: [MonitorBarSettings] = [] {
        didSet {
            var normalized = monitorOverrides
            var changed = false
            for index in normalized.indices {
                let opacity = Self.normalizedInactiveIconOpacity(normalized[index].inactiveIconOpacity)
                if normalized[index].inactiveIconOpacity != opacity {
                    normalized[index].inactiveIconOpacity = opacity
                    changed = true
                }
            }
            if changed {
                monitorOverrides = normalized
                return
            }
            onChange?()
        }
    }

    var profileOverride: WorkspaceBarProfileOverride? {
        didSet {
            guard profileOverride != oldValue else { return }
            onChange?()
        }
    }
}

extension WorkspaceBarSettings {
    func applyIdentity(_ bar: SettingsExport.WorkspaceBar) {
        enabled = bar.enabled
        hoverPreviewsEnabled = bar.hoverPreviewsEnabled
        notificationBadges = bar.notificationBadges
        notificationBadgeRefreshIntervalSeconds = bar.notificationBadgeRefreshIntervalSeconds
        showLabels = bar.showLabels
        showFloatingWindows = bar.showFloatingWindows
        windowLevel = bar.windowLevel
        position = bar.position
        notchMode = bar.notchMode
        notchActiveZoneWidth = min(max(bar.notchActiveZoneWidth, 100), 400)
        fillLeftOfNotchWidth = bar.fillLeftOfNotchWidth
        fullWidth = bar.fullWidth
        fullWidthNotchMode = bar.fullWidthNotchMode
        fullWidthIgnoresDock = bar.fullWidthIgnoresDock
        systemStatsButton = bar.systemStatsButton
        deduplicateAppIcons = bar.deduplicateAppIcons
        hideEmptyWorkspaces = bar.hideEmptyWorkspaces
        excludedBundleIDs = SettingsExport.WorkspaceBar.normalizedExcludedBundleIDs(
            bar.excludedBundleIDs
        )
        iconOverrides = SettingsExport.WorkspaceBar.normalizedIconOverrides(
            bar.iconOverrides
        )
    }

    func applyAppearance(_ bar: SettingsExport.WorkspaceBar, monitorOverrides: [MonitorBarSettings]) {
        reserveLayoutSpace = bar.reserveLayoutSpace
        autoHide = bar.autoHide
        edgeReveal = bar.edgeReveal
        autoHideRevealDelayMilliseconds = WorkspaceBarSettings.validatedAutoHideDelayMilliseconds(
            bar.autoHideRevealDelayMilliseconds
        )
        autoHideHideDelayMilliseconds = WorkspaceBarSettings.validatedAutoHideDelayMilliseconds(
            bar.autoHideHideDelayMilliseconds
        )
        revealModifier = bar.revealModifier
        revealHoldMilliseconds = WorkspaceBarSettings.validatedRevealHoldMilliseconds(
            bar.revealHoldMilliseconds
        )
        hideInNativeFullscreen = bar.hideInNativeFullscreen
        height = bar.height
        backgroundOpacity = bar.backgroundOpacity
        inactiveIconOpacity = bar.inactiveIconOpacity
        transparentBackground = bar.transparentBackground
        solidBlackBackground = bar.solidBlackBackground
        showItemBackgrounds = bar.showItemBackgrounds
        showAccentHighlights = bar.showAccentHighlights
        xOffset = bar.xOffset
        yOffset = bar.yOffset
        accentColor = bar.accentColor
        textColor = bar.textColor
        self.monitorOverrides = monitorOverrides
    }

    func isolated(profileOverride: WorkspaceBarProfileOverride?) -> WorkspaceBarSettings {
        let isolated = WorkspaceBarSettings()
        let values = export()
        isolated.applyIdentity(values)
        isolated.applyAppearance(values, monitorOverrides: monitorOverrides)
        isolated.profileOverride = profileOverride
        return isolated
    }

    func settings(for monitor: Monitor) -> MonitorBarSettings? {
        MonitorSettingsStore.get(for: monitor, in: monitorOverrides)
    }

    func update(_ settings: MonitorBarSettings, for monitor: Monitor) {
        MonitorSettingsStore.update(settings, for: monitor, in: &monitorOverrides)
    }

    func remove(for monitor: Monitor) {
        MonitorSettingsStore.remove(for: monitor, from: &monitorOverrides)
    }

    var resolvedHoverPreviewsEnabled: Bool {
        access(keyPath: \.profileOverride)
        return _profileOverride?.hoverPreviewsEnabled ?? hoverPreviewsEnabled
    }

    var resolvedHideInNativeFullscreen: Bool {
        access(keyPath: \.profileOverride)
        return _profileOverride?.hideInNativeFullscreen ?? hideInNativeFullscreen
    }

    var resolvedNotificationBadges: WorkspaceBarNotificationBadgeMode {
        access(keyPath: \.profileOverride)
        return _profileOverride?.notificationBadges ?? notificationBadges
    }

    var resolvedNotificationBadgeRefreshIntervalSeconds: Double {
        access(keyPath: \.profileOverride)
        return _profileOverride?.notificationBadgeRefreshIntervalSeconds ?? notificationBadgeRefreshIntervalSeconds
    }

    var resolvedAutoHideRevealDelayMilliseconds: Double {
        access(keyPath: \.profileOverride)
        return _profileOverride?.autoHideRevealDelayMilliseconds ?? autoHideRevealDelayMilliseconds
    }

    var resolvedAutoHideHideDelayMilliseconds: Double {
        access(keyPath: \.profileOverride)
        return _profileOverride?.autoHideHideDelayMilliseconds ?? autoHideHideDelayMilliseconds
    }

    var resolvedRevealModifier: WorkspaceBarRevealModifier {
        access(keyPath: \.profileOverride)
        return _profileOverride?.revealModifier ?? revealModifier
    }

    var resolvedRevealHoldMilliseconds: Double {
        access(keyPath: \.profileOverride)
        return _profileOverride?.revealHoldMilliseconds ?? revealHoldMilliseconds
    }

    func resolved(for monitor: Monitor, includingProfileMonitor: Bool = true) -> ResolvedBarSettings {
        let monitorOverride = settings(for: monitor)
        access(keyPath: \.profileOverride)
        guard let profileSettings = _profileOverride?.settings else { return resolved(override: monitorOverride) }
        var combined = monitorOverride?.overlaid(by: profileSettings) ?? profileSettings
        if includingProfileMonitor,
           let monitorOverrides = _profileOverride?.monitorOverrides,
           let override = MonitorSettingsStore.get(for: monitor, in: monitorOverrides)
        {
            combined = combined.overlaid(by: override)
        }
        return resolved(override: combined)
    }

    private func resolved(override: MonitorBarSettings?) -> ResolvedBarSettings {
        let position = override?.position ?? self.position
        let fullWidth = override?.fullWidth ?? self.fullWidth
        let fullWidthNotchMode = override?.fullWidthNotchMode ?? self.fullWidthNotchMode
        let notchMode = WorkspaceBarNotchMode.effective(
            override?.notchMode ?? self.notchMode,
            position: position,
            fullWidth: fullWidth,
            fullWidthNotchMode: fullWidthNotchMode
        )
        let usesThemeColors = _profileOverride?.usesThemeColors == true
        return ResolvedBarSettings(
            enabled: enabled && (override?.enabled ?? true),
            showLabels: override?.showLabels ?? showLabels,
            showFloatingWindows: override?.showFloatingWindows ?? showFloatingWindows,
            deduplicateAppIcons: override?.deduplicateAppIcons ?? deduplicateAppIcons,
            hideEmptyWorkspaces: override?.hideEmptyWorkspaces ?? hideEmptyWorkspaces,
            excludedBundleIDs: excludedBundleIDs,
            reserveLayoutSpace: override?.reserveLayoutSpace ?? reserveLayoutSpace,
            autoHide: override?.autoHide ?? autoHide,
            edgeReveal: _profileOverride?.edgeReveal ?? edgeReveal,
            notchMode: notchMode,
            notchActiveZoneWidth: override?.notchActiveZoneWidth ?? notchActiveZoneWidth,
            fillLeftOfNotchWidth: override?.fillLeftOfNotchWidth ?? _fillLeftOfNotchWidth,
            fullWidth: fullWidth,
            fullWidthNotchMode: fullWidthNotchMode,
            fullWidthIgnoresDock: override?.fullWidthIgnoresDock ?? fullWidthIgnoresDock,
            systemStatsButton: _profileOverride?.systemStatsButton ?? systemStatsButton,
            position: position,
            windowLevel: override?.windowLevel ?? windowLevel,
            height: override?.height ?? height,
            backgroundOpacity: override?.backgroundOpacity ?? backgroundOpacity,
            inactiveIconOpacity: override?.inactiveIconOpacity ?? inactiveIconOpacity,
            transparentBackground: override?.transparentBackground ?? transparentBackground,
            solidBlackBackground: override?.solidBlackBackground ?? solidBlackBackground,
            showItemBackgrounds: override?.showItemBackgrounds ?? showItemBackgrounds,
            showAccentHighlights: override?.showAccentHighlights ?? showAccentHighlights,
            xOffset: override?.xOffset ?? xOffset,
            yOffset: override?.yOffset ?? yOffset,
            accentColor: _profileOverride?.accentColor ?? (usesThemeColors ? nil : accentColor),
            textColor: _profileOverride?.textColor ?? (usesThemeColors ? nil : textColor),
            barFill: _profileOverride?.barFill,
            barBorder: _profileOverride?.barBorder
        )
    }

    @discardableResult
    func addExcludedBundleID(_ rawBundleID: String) -> Bool {
        let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty,
              !excludedBundleIDs.contains(where: {
                  $0.caseInsensitiveCompare(bundleID) == .orderedSame
              })
        else {
            return false
        }
        excludedBundleIDs.insert(bundleID)
        return true
    }

    @discardableResult
    func removeExcludedBundleID(_ rawBundleID: String) -> Bool {
        let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty else { return false }
        guard let storedBundleID = excludedBundleIDs.first(where: {
            $0.caseInsensitiveCompare(bundleID) == .orderedSame
        }) else {
            return false
        }
        excludedBundleIDs.remove(storedBundleID)
        return true
    }

    func iconOverrideValue(for rawBundleID: String) -> String? {
        let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty else { return nil }
        return iconOverrides.first { storedBundleID, _ in
            storedBundleID.caseInsensitiveCompare(bundleID) == .orderedSame
        }?.value
    }

    @discardableResult
    func setIconOverride(_ rawValue: String, for rawBundleID: String) -> Bool {
        let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty, !value.isEmpty else { return false }

        if let storedBundleID = iconOverrides.keys.first(where: {
            $0.caseInsensitiveCompare(bundleID) == .orderedSame
        }) {
            guard iconOverrides[storedBundleID] != value else { return false }
            iconOverrides[storedBundleID] = value
            return true
        }

        iconOverrides[bundleID] = value
        return true
    }

    @discardableResult
    func removeIconOverride(for rawBundleID: String) -> Bool {
        let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty else { return false }
        guard let storedBundleID = iconOverrides.keys.first(where: {
            $0.caseInsensitiveCompare(bundleID) == .orderedSame
        }) else {
            return false
        }
        iconOverrides.removeValue(forKey: storedBundleID)
        return true
    }

    static func validatedAutoHideDelayMilliseconds(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1000)
    }

    static func validatedRevealHoldMilliseconds(_ value: Double) -> Double {
        guard value.isFinite else { return defaults.revealHoldMilliseconds }
        return min(max(value, 0), 1000)
    }

    static func normalizedNotificationBadgeRefreshIntervalSeconds(_ value: Double) -> Double {
        guard value.isFinite else { return defaults.notificationBadgeRefreshIntervalSeconds }
        return min(max(value.rounded(), 1), 60)
    }

    private static func normalizedInactiveIconOpacity(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return min(max(value, 0), 1)
    }
}
