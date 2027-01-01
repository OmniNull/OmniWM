// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import Foundation
import OmniWMIPC

@MainActor @Observable
final class NiriSettings {
    private nonisolated static let defaults = SettingsExport.Niri.defaults()
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onPicturesWhileSlidingEdit: ((Bool) -> Void)?

    var resizeStepPercent = NiriSettings.defaults.resizeStepPercent ?? BuiltInSettingsDefaults.niriResizeStepPercent {
        didSet {
            let validated = min(100, max(1, resizeStepPercent))
            if validated != resizeStepPercent {
                resizeStepPercent = validated
                return
            }
            onChange?()
        }
    }

    var containerPrimarySpanPresets = NiriSettings.validatedContainerPrimarySpanPresets(
        NiriSettings.defaults.containerPrimarySpanPresets ?? BuiltInSettingsDefaults
            .niriContainerPrimarySpanPresets
    ) {
        didSet { onChange?() }
    }

    var defaultContainerPrimarySpan = NiriSettings.validatedDefaultContainerPrimarySpan(
        NiriSettings.defaults.defaultContainerPrimarySpan?.customSpan
    ) {
        didSet {
            let validated = NiriSettings.validatedDefaultContainerPrimarySpan(defaultContainerPrimarySpan)
            if validated != defaultContainerPrimarySpan {
                defaultContainerPrimarySpan = validated
                return
            }
            onChange?()
        }
    }

    var opensNewWindowsAtAppWidth = NiriSettings.defaults.defaultContainerPrimarySpan == .app {
        didSet { onChange?() }
    }

    var visibleContainerCount = NiriSettings.defaults.visibleContainerCount {
        didSet { onChange?() }
    }

    var fitToVisibleContainerCount = NiriSettings.defaults.fitToVisibleContainerCount ?? false {
        didSet { onChange?() }
    }

    var keepExistingWindowWidth = NiriSettings.defaults.keepExistingWindowWidth ?? false {
        didSet { onChange?() }
    }

    var readsObservedWindowWidths: Bool {
        keepExistingWindowWidth || opensNewWindowsAtAppWidth
            || monitorOverrides.contains { $0.defaultContainerPrimarySpan == .app }
    }

    var keepSizeOnUnstack = NiriSettings.defaults.keepSizeOnUnstack ?? false {
        didSet { onChange?() }
    }

    var keepSizesOnDisplayMove = NiriSettings.defaults.keepSizesOnDisplayMove ?? false {
        didSet { onChange?() }
    }

    var keepSizesOnSettingsChange = NiriSettings.defaults.keepSizesOnSettingsChange ?? false {
        didSet { onChange?() }
    }

    var keepStripEndsOnScreen = NiriSettings.defaults.keepStripEndsOnScreen ?? false {
        didSet { onChange?() }
    }

    var showSharedEdgePreviews = NiriSettings.defaults.showSharedEdgePreviews ?? false {
        didSet { onChange?() }
    }

    var showSharedEdgePreviewsUntracked: Bool {
        _showSharedEdgePreviews
    }

    var picturesWhileSliding = NiriSettings.defaults.picturesWhileSliding ?? false {
        didSet { onPicturesWhileSlidingEdit?(oldValue) }
    }

    var infiniteLoop = NiriSettings.defaults.infiniteLoop {
        didSet { onChange?() }
    }

    var centerFocusedColumn = NiriSettings.defaults.centerFocusedColumn {
        didSet { onChange?() }
    }

    var centerFocusedColumnUntracked: CenterFocusedColumn {
        _centerFocusedColumn
    }

    var alwaysCenterSingleColumn = NiriSettings.defaults.alwaysCenterSingleColumn {
        didSet { onChange?() }
    }

    var singleWindowFit = NiriSettings.defaults.singleWindowFit {
        didSet { onChange?() }
    }

    var edgeGaps = NiriSettings.defaults.edgeGaps ?? true {
        didSet { onChange?() }
    }

    @inline(__always)
    var layoutUsesEdgeGaps: Bool {
        _edgeGaps
    }

    var moveWindowStacksIntoColumn = NiriSettings.defaults.moveWindowStacksIntoColumn ?? true {
        didSet { onChange?() }
    }

    var allowOverscroll = NiriSettings.defaults.allowOverscroll ?? false {
        didSet { onChange?() }
    }

    var shrinkToFit = NiriSettings.defaults.shrinkToFit ?? false {
        didSet { onChange?() }
    }

    var overscrollVisibleStripPercent = NiriSettings.defaults.overscrollVisibleStripPercent ?? 5 {
        didSet {
            let validated = Self.validatedOverscrollVisibleStripPercent(overscrollVisibleStripPercent)
            if validated != overscrollVisibleStripPercent {
                overscrollVisibleStripPercent = validated
                return
            }
            onChange?()
        }
    }

    var edgeOverscroll: NiriEdgeOverscroll {
        NiriEdgeOverscroll(allowed: allowOverscroll, visibleStripPercent: overscrollVisibleStripPercent)
    }

    nonisolated static func validatedOverscrollVisibleStripPercent(_ percent: Int) -> Int {
        min(100, max(1, percent))
    }

    var edgePeekPercent = NiriSettings.defaults.edgePeekPercent ?? BuiltInSettingsDefaults.niriEdgePeekPercent {
        didSet {
            let validated = NiriSettings.validatedEdgePeekPercent(edgePeekPercent)
            if validated != edgePeekPercent {
                edgePeekPercent = validated
                return
            }
            onChange?()
        }
    }

    nonisolated static func validatedEdgePeekPercent(_ percent: Double) -> Double {
        min(10, max(0, percent))
    }

    var monitorOverrides: [MonitorNiriSettings] = [] {
        didSet { onChange?() }
    }

    func export() -> SettingsExport.Niri {
        SettingsExport.Niri(
            visibleContainerCount: visibleContainerCount,
            infiniteLoop: infiniteLoop,
            centerFocusedColumn: centerFocusedColumn,
            alwaysCenterSingleColumn: alwaysCenterSingleColumn,
            singleWindowFit: singleWindowFit,
            containerPrimarySpanPresets: containerPrimarySpanPresets,
            defaultContainerPrimarySpan: defaultContainerPrimarySpan.map { .custom($0) }
                ?? (opensNewWindowsAtAppWidth ? .app : .auto),
            edgeGaps: edgeGaps,
            resizeStepPercent: resizeStepPercent,
            moveWindowStacksIntoColumn: moveWindowStacksIntoColumn,
            allowOverscroll: allowOverscroll,
            overscrollVisibleStripPercent: overscrollVisibleStripPercent,
            shrinkToFit: shrinkToFit,
            edgePeekPercent: edgePeekPercent,
            fitToVisibleContainerCount: fitToVisibleContainerCount,
            keepExistingWindowWidth: keepExistingWindowWidth,
            keepSizeOnUnstack: keepSizeOnUnstack,
            keepSizesOnDisplayMove: keepSizesOnDisplayMove,
            keepSizesOnSettingsChange: keepSizesOnSettingsChange,
            keepStripEndsOnScreen: keepStripEndsOnScreen,
            showSharedEdgePreviews: showSharedEdgePreviews,
            picturesWhileSliding: picturesWhileSliding
        )
    }

    func apply(_ niri: SettingsExport.Niri, baseline: SettingsExport.Niri) {
        visibleContainerCount = niri.visibleContainerCount
        infiniteLoop = niri.infiniteLoop
        centerFocusedColumn = niri.centerFocusedColumn
        alwaysCenterSingleColumn = niri.alwaysCenterSingleColumn
        singleWindowFit = niri.singleWindowFit
        allowOverscroll = niri.allowOverscroll ?? baseline.allowOverscroll ?? false
        overscrollVisibleStripPercent = niri.overscrollVisibleStripPercent
            ?? baseline.overscrollVisibleStripPercent ?? 5
        edgeGaps = niri.edgeGaps ?? baseline.edgeGaps ?? true
        moveWindowStacksIntoColumn = niri.moveWindowStacksIntoColumn ?? baseline.moveWindowStacksIntoColumn ?? true
        shrinkToFit = niri.shrinkToFit ?? baseline.shrinkToFit ?? false
        edgePeekPercent = NiriSettings.validatedEdgePeekPercent(
            niri.edgePeekPercent ?? baseline.edgePeekPercent ?? BuiltInSettingsDefaults.niriEdgePeekPercent
        )
        resizeStepPercent = niri.resizeStepPercent ?? baseline.resizeStepPercent ?? BuiltInSettingsDefaults
            .niriResizeStepPercent
        containerPrimarySpanPresets = NiriSettings.validatedContainerPrimarySpanPresets(
            niri.containerPrimarySpanPresets ?? baseline.containerPrimarySpanPresets ?? NiriSettings
                .defaultContainerPrimarySpanPresets
        )
        defaultContainerPrimarySpan = NiriSettings
            .validatedDefaultContainerPrimarySpan(niri.defaultContainerPrimarySpan?.customSpan)
        opensNewWindowsAtAppWidth = niri.defaultContainerPrimarySpan == .app
        fitToVisibleContainerCount = niri.fitToVisibleContainerCount ?? baseline.fitToVisibleContainerCount ?? false
        keepExistingWindowWidth = niri.keepExistingWindowWidth ?? baseline.keepExistingWindowWidth ?? false
        keepSizeOnUnstack = niri.keepSizeOnUnstack ?? baseline.keepSizeOnUnstack ?? false
        keepSizesOnDisplayMove = niri.keepSizesOnDisplayMove ?? baseline.keepSizesOnDisplayMove ?? false
        keepSizesOnSettingsChange = niri.keepSizesOnSettingsChange ?? baseline.keepSizesOnSettingsChange ?? false
        showSharedEdgePreviews = niri.showSharedEdgePreviews ?? baseline.showSharedEdgePreviews ?? false
        picturesWhileSliding = niri.picturesWhileSliding ?? baseline.picturesWhileSliding ?? false
        keepStripEndsOnScreen = niri.keepStripEndsOnScreen ?? baseline.keepStripEndsOnScreen ?? false
    }

    func settings(for monitor: Monitor) -> MonitorNiriSettings? {
        MonitorSettingsStore.get(for: monitor, in: monitorOverrides)
    }

    func visibleContainerCountUntracked(for monitor: Monitor) -> Int {
        let override = MonitorSettingsStore.get(for: monitor, in: _monitorOverrides)
        guard override?.fitToVisibleContainerCount ?? _fitToVisibleContainerCount else { return 0 }
        return override?.visibleContainerCount ?? _visibleContainerCount
    }

    func centerFocusedColumnUntracked(for monitor: Monitor) -> CenterFocusedColumn {
        MonitorSettingsStore.get(for: monitor, in: _monitorOverrides)?.centerFocusedColumn ?? _centerFocusedColumn
    }

    func update(_ settings: MonitorNiriSettings, for monitor: Monitor) {
        MonitorSettingsStore.update(settings, for: monitor, in: &monitorOverrides)
    }

    func remove(for monitor: Monitor) {
        MonitorSettingsStore.remove(for: monitor, from: &monitorOverrides)
    }

    func resolved(for monitor: Monitor) -> ResolvedNiriSettings {
        resolved(override: settings(for: monitor))
    }

    func resolved(override: MonitorNiriSettings?) -> ResolvedNiriSettings {
        let defaultSpan: Double? = if let spanOverride = override?.defaultContainerPrimarySpan {
            spanOverride.customSpan
        } else {
            defaultContainerPrimarySpan
        }
        return ResolvedNiriSettings(
            visibleContainerCount: override?.visibleContainerCount ?? visibleContainerCount,
            defaultContainerPrimarySpan: defaultSpan,
            centerFocusedColumn: override?.centerFocusedColumn ?? centerFocusedColumn,
            alwaysCenterSingleColumn: override?.alwaysCenterSingleColumn ?? alwaysCenterSingleColumn,
            singleWindowFit: override?.singleWindowFit ?? singleWindowFit,
            infiniteLoop: override?.infiniteLoop ?? infiniteLoop,
            edgeOverscroll: NiriEdgeOverscroll(
                allowed: override?.allowOverscroll ?? allowOverscroll,
                visibleStripPercent: override?.overscrollVisibleStripPercent ?? overscrollVisibleStripPercent
            ),
            edgePeekShare: edgePeekShare(override: override),
            fitsVisibleContainerCount: override?.fitToVisibleContainerCount ?? fitToVisibleContainerCount,
            opensNewWindowsAtAppWidth: override?.defaultContainerPrimarySpan.map { $0 == .app }
                ?? opensNewWindowsAtAppWidth
        )
    }

    private func edgePeekShare(override: MonitorNiriSettings?) -> CGFloat? {
        let percent = override?.edgePeekPercent ?? edgePeekPercent
        guard percent > 0 else { return nil }
        return CGFloat(percent) / 100
    }

    nonisolated static let defaultContainerPrimarySpanPresets: [Double] = BuiltInSettingsDefaults
        .niriContainerPrimarySpanPresets

    static func validatedContainerPrimarySpanPresets(_ presets: [Double]) -> [Double] {
        let result = presets.map { min(1.0, max(0.05, $0)) }
        if result.count < 2 {
            return defaultContainerPrimarySpanPresets
        }
        return result
    }

    static func validatedDefaultContainerPrimarySpan(_ width: Double?) -> Double? {
        guard let width else { return nil }
        return min(1.0, max(0.05, width))
    }
}
