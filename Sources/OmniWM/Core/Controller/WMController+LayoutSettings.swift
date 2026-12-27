// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMIPC

extension WMController {
    func updateMonitorOrientations() {
        var orientations: [Monitor.ID: Monitor.Orientation] = [:]
        for monitor in workspaceManager.monitors {
            orientations[monitor.id] = settings.monitors.effectiveOrientation(for: monitor)
        }
        workspaceManager.withEngineMutationScope {
            niriEngine?.updateMonitorOrientations(orientations)
        }
        layoutRefreshController.requestRelayout(reason: .monitorSettingsChanged)
    }

    func isNiriStrip(_ workspaceId: WorkspaceDescriptor.ID) -> Bool {
        workspaceManager.activeLayoutKind(for: workspaceId) == .niri
    }

    func isLandscapeNiriStrip(_ workspaceId: WorkspaceDescriptor.ID) -> Bool {
        isNiriStrip(workspaceId) && isOnLandscapeDisplay(workspaceId)
    }

    func isOnLandscapeDisplay(_ workspaceId: WorkspaceDescriptor.ID) -> Bool {
        guard let monitor = workspaceManager.monitor(for: workspaceId) else { return false }
        return settings.monitors.effectiveOrientation(for: monitor) == .horizontal
    }

    func updateMonitorNiriSettings() {
        guard niriEngine != nil else { return }
        niriLayoutHandler.refreshResolvedMonitorSettings(rebalanceChangedSpans: true)
        layoutRefreshController.requestRelayout(reason: .monitorSettingsChanged)
        noteVisibleContainersChanged()
    }

    func updateMonitorDwindleSettings() {
        guard dwindleEngine != nil else { return }
        workspaceManager.invalidateAllLayouts()
        layoutRefreshController.requestRelayout(reason: .monitorSettingsChanged)
    }

    func updateMonitorGapSettings() {
        workspaceManager.invalidateNiriCachedPrimarySpans()
        workspaceManager.invalidateAllLayouts()
        layoutRefreshController.requestRelayout(reason: .monitorSettingsChanged)
        publishDisplayChanged()
    }

    func publishDisplayChanged() {
        guard let ipcApplicationBridge else { return }
        Task {
            await ipcApplicationBridge.publishEvent(.displayChanged)
        }
    }

    func updateWorkspaceConfig() {
        serviceLifecycleManager.monitorConfiguration.reconsiderIgnoredDisplays()
        workspaceManager.applySettings()
        refreshStatusBar()
        syncMonitorsToNiriEngine()
        layoutRefreshController.requestRelayout(reason: .workspaceConfigChanged)
    }

    func updateAppRules() {
        configScript?.refreshRuleConflicts()
        windowRuleEngine.rebuild(rules: settings.effectiveAppRules)
        reloadRuleShortcutYields()
        layoutRefreshController.requestFullRescan(reason: .appRulesChanged)
    }

    func enableNiriLayout(
        centerFocusedColumn: CenterFocusedColumn = .never,
        alwaysCenterSingleColumn: Bool = false
    ) {
        niriLayoutHandler.enableNiriLayout(
            centerFocusedColumn: centerFocusedColumn,
            alwaysCenterSingleColumn: alwaysCenterSingleColumn
        )
    }

    func syncMonitorsToNiriEngine() {
        niriLayoutHandler.syncMonitorsToNiriEngine()
    }

    func updateNiriConfig(
        visibleContainerCount: Int? = nil,
        infiniteLoop: Bool? = nil,
        centerFocusedColumn: CenterFocusedColumn? = nil,
        alwaysCenterSingleColumn: Bool? = nil,
        singleWindowFit: SingleWindowFit? = nil,
        edgeOverscroll: NiriEdgeOverscroll? = nil,
        containerPrimarySpanPresets: [Double]? = nil,
        defaultContainerPrimarySpan: Double?? = nil,
        shrinkToFit: Bool? = nil,
        edgePeekShare: CGFloat?? = nil
    ) {
        niriLayoutHandler.updateNiriConfig(
            visibleContainerCount: visibleContainerCount,
            infiniteLoop: infiniteLoop,
            centerFocusedColumn: centerFocusedColumn,
            alwaysCenterSingleColumn: alwaysCenterSingleColumn,
            singleWindowFit: singleWindowFit,
            edgeOverscroll: edgeOverscroll,
            containerPrimarySpanPresets: containerPrimarySpanPresets,
            defaultContainerPrimarySpan: defaultContainerPrimarySpan,
            shrinkToFit: shrinkToFit,
            edgePeekShare: edgePeekShare
        )
    }

    func setVisibleContainerCount(_ count: Int) -> Bool {
        let niri = settings.niri
        if count == 0 {
            guard niri.fitToVisibleContainerCount else { return false }
            niri.fitToVisibleContainerCount = false
        } else {
            guard !niri.fitToVisibleContainerCount || niri.visibleContainerCount != count else { return false }
            niri.visibleContainerCount = count
            niri.fitToVisibleContainerCount = true
        }
        applyNiriVisibleContainerSettings()
        return true
    }

    func setCenterFocusedColumn(_ mode: CenterFocusedColumn) -> ExternalCommandResult {
        guard settings.niri.centerFocusedColumnUntracked != mode else { return .noChange }
        guard settings.permitsCenterFocusedColumnEdit() else { return .workspaceStateConflict }
        let niri = settings.niri
        niri.centerFocusedColumn = mode
        guard niri.centerFocusedColumnUntracked == mode else { return .noChange }
        guard let engine = niriEngine else { return .executed }
        workspaceManager.withEngineMutationScope {
            engine.updateConfiguration(centerFocusedColumn: mode)
            for monitor in workspaceManager.monitors {
                engine.updateMonitorCentering(niri.centerFocusedColumnUntracked(for: monitor), for: monitor.id)
            }
        }
        layoutRefreshController.requestRelayout(reason: .layoutConfigChanged)
        return .executed
    }

    func rebalanceNiriSizesForVisibleContainerCountChange(on monitorId: Monitor.ID? = nil) {
        niriLayoutHandler.balanceSizesAllWorkspaces(on: monitorId, onlyAutomaticSpans: true)
    }

    func enableDwindleLayout() {
        dwindleLayoutHandler.enableDwindleLayout()
    }

    func updateDwindleConfig(
        smartSplit: Bool? = nil,
        defaultSplitRatio: CGFloat? = nil,
        splitWidthMultiplier: CGFloat? = nil,
        singleWindowFit: SingleWindowFit? = nil,
        innerGap: CGFloat? = nil
    ) {
        dwindleLayoutHandler.updateDwindleConfig(
            smartSplit: smartSplit,
            defaultSplitRatio: defaultSplitRatio,
            splitWidthMultiplier: splitWidthMultiplier,
            singleWindowFit: singleWindowFit,
            innerGap: innerGap
        )
    }

    var niriEngine: NiriLayoutEngine? {
        get { workspaceManager.niriEngine }
        set { workspaceManager.niriEngine = newValue }
    }

    var dwindleEngine: DwindleLayoutEngine? {
        get { workspaceManager.dwindleEngine }
        set {
            if let current = workspaceManager.dwindleEngine, current !== newValue {
                layoutRefreshController.stopAllDwindleAnimations()
            }
            workspaceManager.dwindleEngine = newValue
        }
    }
}
