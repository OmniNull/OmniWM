// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsNumberRange: Equatable {
    let range: ClosedRange<Double>
    var step = 1.0
    let unit: String
    var isTyped = false
}

struct SettingsEdge: Identifiable {
    let name: String
    let field: SettingsField<Double>

    var id: String {
        name
    }
}

@MainActor
enum SettingsControlValue {
    case toggle(SettingsField<Bool>)
    case number(SettingsField<Double>, SettingsNumberRange, isActive: Bool)
    case oneWindow(SettingsField<SingleWindowFit>, [SingleWindowFit.Mode])
    case columns(SettingsField<Int>)
    case newColumn(SettingsField<NiriContainerPrimarySpanOverride>, SettingsNewColumn)
    case centering(SettingsField<CenterFocusedColumn>)
    case margins(SettingsField<SettingsMargins>, [SettingsEdge])
    case overscroll(SettingsField<Bool>, strip: SettingsField<Double>)
    case widths(SettingsWidths)
    case choice(SettingsField<Int>, [String])
    case color(SettingsColorValue)
    case gradient(start: SettingsColorValue, end: SettingsColorValue)
    case hint(String)
    case nothing
}

extension SettingsControlContext {
    func control(_ key: SettingsControlKey) -> Self {
        var context = self
        context.undoName = key.info.undo
        context.isShared = key.isShared
        return context
    }

    func value(of key: SettingsControlKey) -> SettingsControlValue {
        let info = key.info
        return switch info.section {
        case .appearance: if info.tab == "borders" { border(key) } else { movement(key) }
        case .mouseTrackpad: if info.tab == "trackpad" { trackpad(key) } else { mouse(key) }
        case .overview: overview(key)
        case .windowSwitcher: switcher(key)
        case .commandPalette: palette(key)
        case .quakeTerminal: quake(key)
        case .general,
             .network: general(key)
        case .launcher,
             .appTheming: programs(key)
        case .workspaces,
             .monitors: places(key)
        case .hotkeys: keyboard(key)
        case .menuBar: menuBar(key)
        case .styles: bar(key)
        default: windows(key)
        }
    }

    private func windows(_ key: SettingsControlKey) -> SettingsControlValue {
        switch key {
        case .space,
             .margins,
             .fullScreenMargins: spacing(key)
        case .visibleColumns,
             .newColumn,
             .shrinkToFit,
             .stackMoved,
             .oneWindow,
             .centerSingle,
             .centering,
             .clickWithoutScrolling: columns(key)
        case .loop,
             .keepEnds,
             .peek,
             .edgePreviews,
             .overscroll,
             .edgeSpace: moving(key)
        case .keepOpenSizes,
             .keepPulledSizes,
             .keepMovedSizes,
             .keepChangedSizes,
             .resizeStep,
             .widthPresets: sizes(key)
        case .smartSplit,
             .stableRoot,
             .splitRatio,
             .splitWidth,
             .splitOneWindow,
             .splitSharedSpace,
             .splitSpace,
             .splitResizeStep: splits(key)
        default: .nothing
        }
    }

    private func spacing(_ key: SettingsControlKey) -> SettingsControlValue {
        let row = row(settings.gaps.monitorOverrides)
        let update = { controller.updateMonitorGapSettings() }
        switch key {
        case .space:
            return .number(gaps(
                \.size, \.innerGap, field: .init(.gapsSize),
                field: .init(.monitorGapOverrides, row: row, leaf: "innerGap")
            ) { controller.setGapSize(settings.gaps.size) }, Self.gapRange, isActive: true)
        case .margins:
            return .margins(margins(row: row), edges(row: row))
        default:
            return .toggle(gaps(
                \.fullscreenUsesOuterGaps, \.fullscreenUsesOuterGaps, field: .init(.gapsFullscreenUsesOuterGaps),
                field: .init(.monitorGapOverrides, row: row, leaf: "fullscreenUsesOuterGaps"), apply: update
            ))
        }
    }

    private static let gapRange = SettingsNumberRange(range: 0 ... 32, unit: "px")

    private func margins(row: String?) -> SettingsField<SettingsMargins> {
        let gaps = settings.gaps
        guard target != nil else {
            return everywhere(
                gaps, \.outerMargins, field: .init(.gapsOuterLeft, .gapsOuterRight, .gapsOuterTop, .gapsOuterBottom)
            ) { controller.updateMonitorGapSettings() }
        }
        let shared = gaps.outerMargins
        return gapRow(
            SettingsOwnValue(
                inherited: shared, get: { $0.outerMargins(or: shared) }, set: { $0.setOuterMargins($1, shared: shared) }
            ),
            field: .init(
                .monitorGapOverrides, row: row, leaf: "outerGapLeft", "outerGapRight", "outerGapTop", "outerGapBottom"
            )
        )
    }

    private func edges(row: String?) -> [SettingsEdge] {
        let update = { controller.updateMonitorGapSettings() }
        return [
            SettingsEdge(name: "Top", field: gaps(
                \.outerGapTop, \.outerGapTop, field: .init(.gapsOuterTop),
                field: .init(.monitorGapOverrides, row: row, leaf: "outerGapTop"), apply: update
            )),
            SettingsEdge(name: "Left", field: gaps(
                \.outerGapLeft, \.outerGapLeft, field: .init(.gapsOuterLeft),
                field: .init(.monitorGapOverrides, row: row, leaf: "outerGapLeft"), apply: update
            )),
            SettingsEdge(name: "Right", field: gaps(
                \.outerGapRight, \.outerGapRight, field: .init(.gapsOuterRight),
                field: .init(.monitorGapOverrides, row: row, leaf: "outerGapRight"), apply: update
            )),
            SettingsEdge(name: "Bottom", field: gaps(
                \.outerGapBottom, \.outerGapBottom, field: .init(.gapsOuterBottom),
                field: .init(.monitorGapOverrides, row: row, leaf: "outerGapBottom"), apply: update
            ))
        ]
    }

    private func columns(_ key: SettingsControlKey) -> SettingsControlValue {
        let niri = settings.niri
        let row = row(niri.monitorOverrides)
        switch key {
        case .visibleColumns: return .columns(visibleColumns(row: row).map(\.shown))
        case .newColumn: return .newColumn(newColumn(row: row), SettingsNewColumn(context: self))
        case .shrinkToFit:
            return .toggle(everywhere(niri, \.shrinkToFit, field: .init(.niriShrinkToFit)) {
                controller.updateNiriConfig(shrinkToFit: niri.shrinkToFit)
            })
        case .stackMoved:
            return .toggle(everywhere(
                niri, \.moveWindowStacksIntoColumn, field: .init(.niriMoveWindowStacksIntoColumn)
            ))
        case .oneWindow:
            return .oneWindow(self.niri(
                \.singleWindowFit, \.singleWindowFit, field: .init(.niriSingleWindowFit),
                field: .init(.monitorNiriOverrides, row: row, leaf: "singleWindowFit")
            ) { controller.updateNiriConfig(singleWindowFit: niri.singleWindowFit) }, SingleWindowFit.niriModes)
        case .centerSingle:
            return .toggle(self.niri(
                \.alwaysCenterSingleColumn, \.alwaysCenterSingleColumn, field: .init(.niriAlwaysCenterSingleColumn),
                field: .init(.monitorNiriOverrides, row: row, leaf: "alwaysCenterSingleColumn")
            ) { controller.updateNiriConfig(alwaysCenterSingleColumn: niri.alwaysCenterSingleColumn) })
        case .centering: return .centering(centering(row: row))
        default:
            return .toggle(everywhere(
                settings.focus, \.clickFocusWithoutScrolling, field: .init(.focusClickFocusWithoutScrolling)
            ))
        }
    }

    private func visibleColumns(row: String?) -> SettingsField<SettingsVisibleColumns> {
        let niri = settings.niri
        guard target != nil else {
            return everywhere(
                niri, \.visibleColumns, field: .init(.niriVisibleContainerCount, .niriFitToVisibleContainerCount)
            ) { controller.applyNiriVisibleContainerSettings() }
        }
        return niriRow(
            SettingsOwnValue(
                inherited: niri.visibleColumns,
                get: { row in
                    guard row.visibleContainerCount != nil || row.fitToVisibleContainerCount != nil else { return nil }
                    return SettingsVisibleColumns(niri.resolved(override: row))
                },
                set: { row, columns in
                    row.fitToVisibleContainerCount = columns?.fits
                    if columns?.fits != false { row.visibleContainerCount = columns?.count }
                }
            ),
            field: .init(.monitorNiriOverrides, row: row, leaf: "visibleContainerCount", "fitToVisibleContainerCount")
        )
    }

    private func newColumn(row: String?) -> SettingsField<NiriContainerPrimarySpanOverride> {
        let niri = settings.niri
        guard target != nil else {
            return everywhere(niri, \.newColumnSpan, field: .init(.niriDefaultContainerPrimarySpan)) {
                controller.applyNiriDefaultSpanSettings()
            }
        }
        return niriRow(
            SettingsOwnValue(\.defaultContainerPrimarySpan, inherited: niri.newColumnSpan),
            field: .init(.monitorNiriOverrides, row: row, leaf: "defaultContainerPrimarySpan")
        )
    }

    private func centering(row: String?) -> SettingsField<CenterFocusedColumn> {
        let niri = settings.niri
        guard target != nil else {
            return everywhere(
                read: { niri.centerFocusedColumn }, write: { _ = controller.setCenterFocusedColumn($0) },
                field: .init(.niriCenterFocusedColumn)
            )
        }
        return niriRow(
            SettingsOwnValue(\.centerFocusedColumn, inherited: niri.centerFocusedColumn),
            field: .init(.monitorNiriOverrides, row: row, leaf: "centerFocusedColumn")
        )
    }
}

extension SettingsControlContext {
    private func moving(_ key: SettingsControlKey) -> SettingsControlValue {
        let niri = settings.niri
        let row = row(niri.monitorOverrides)
        switch key {
        case .loop:
            return .toggle(self.niri(
                \.infiniteLoop, \.infiniteLoop, field: .init(.niriInfiniteLoop),
                field: .init(.monitorNiriOverrides, row: row, leaf: "infiniteLoop")
            ) { controller.updateNiriConfig(infiniteLoop: niri.infiniteLoop) })
        case .keepEnds:
            return .toggle(everywhere(niri, \.keepStripEndsOnScreen, field: .init(.niriKeepStripEndsOnScreen)) {
                controller.applyNiriStripPolicies()
            })
        case .peek:
            return .number(self.niri(
                \.edgePeekPercent, \.edgePeekPercent, field: .init(.niriEdgePeekPercent),
                field: .init(.monitorNiriOverrides, row: row, leaf: "edgePeekPercent")
            ) {
                controller.updateNiriConfig(edgePeekShare: controller.edgePeekShare)
            }, SettingsNumberRange(range: 0 ... 10, step: 0.5, unit: "%"), isActive: true)
        case .edgePreviews:
            return .toggle(everywhere(niri, \.showSharedEdgePreviews, field: .init(.niriShowSharedEdgePreviews)) {
                controller.pruneEdgePictures()
                controller.layoutRefreshController.requestRelayout(reason: .layoutConfigChanged)
            })
        case .overscroll:
            let apply = { controller.updateNiriConfig(edgeOverscroll: niri.edgeOverscroll) }
            return .overscroll(self.niri(
                \.allowOverscroll, \.allowOverscroll, field: .init(.niriAllowOverscroll),
                field: .init(.monitorNiriOverrides, row: row, leaf: "allowOverscroll"), apply: apply
            ), strip: self.niri(
                \.overscrollVisibleStripPercent, \.overscrollVisibleStripPercent,
                field: .init(.niriOverscrollVisibleStripPercent),
                field: .init(.monitorNiriOverrides, row: row, leaf: "overscrollVisibleStripPercent"), apply: apply
            ).number())
        default:
            return .toggle(everywhere(niri, \.edgeGaps, field: .init(.niriEdgeGaps)) {
                controller.updateMonitorGapSettings()
            })
        }
    }

    private func sizes(_ key: SettingsControlKey) -> SettingsControlValue {
        let niri = settings.niri
        switch key {
        case .keepOpenSizes:
            return .toggle(everywhere(niri, \.keepExistingWindowWidth, field: .init(.niriKeepExistingWindowWidth)))
        case .keepPulledSizes:
            return .toggle(everywhere(niri, \.keepSizeOnUnstack, field: .init(.niriKeepSizeOnUnstack)) {
                controller.applyNiriStripPolicies()
            })
        case .keepMovedSizes:
            return .toggle(everywhere(niri, \.keepSizesOnDisplayMove, field: .init(.niriKeepSizesOnDisplayMove)) {
                controller.applyNiriStripPolicies()
            })
        case .keepChangedSizes:
            return .toggle(everywhere(
                niri, \.keepSizesOnSettingsChange, field: .init(.niriKeepSizesOnSettingsChange)
            ))
        case .resizeStep:
            return .number(
                everywhere(niri, \.resizeStepPercent, field: .init(.niriResizeStepPercent)).number(), Self.stepRange,
                isActive: true
            )
        default:
            return .widths(SettingsWidths(context: self))
        }
    }

    private static let stepRange = SettingsNumberRange(range: 1 ... 100, unit: "%", isTyped: true)

    private func splits(_ key: SettingsControlKey) -> SettingsControlValue {
        let dwindle = settings.dwindle
        let row = row(dwindle.monitorOverrides)
        switch key {
        case .smartSplit:
            return .toggle(self.dwindle(
                \.smartSplit, \.smartSplit, field: .init(.dwindleSmartSplit),
                field: .init(.monitorDwindleOverrides, row: row, leaf: "smartSplit")
            ) { controller.updateDwindleConfig(smartSplit: dwindle.smartSplit) })
        case .stableRoot:
            return .toggle(everywhere(dwindle, \.moveToRootStable, field: .init(.dwindleMoveToRootStable)))
        case .splitRatio:
            return .number(self.dwindle(
                \.defaultSplitRatio, \.defaultSplitRatio, field: .init(.dwindleDefaultSplitRatio),
                field: .init(.monitorDwindleOverrides, row: row, leaf: "defaultSplitRatio")
            ) {
                controller.updateDwindleConfig(defaultSplitRatio: CGFloat(dwindle.defaultSplitRatio))
            }, SettingsNumberRange(range: 0.1 ... 1.9, step: 0.1, unit: "×"), isActive: true)
        case .splitWidth:
            return .number(self.dwindle(
                \.splitWidthMultiplier, \.splitWidthMultiplier, field: .init(.dwindleSplitWidthMultiplier),
                field: .init(.monitorDwindleOverrides, row: row, leaf: "splitWidthMultiplier")
            ) {
                controller.updateDwindleConfig(splitWidthMultiplier: CGFloat(dwindle.splitWidthMultiplier))
            }, SettingsNumberRange(range: 0.5 ... 2, step: 0.1, unit: "×"), isActive: true)
        case .splitOneWindow:
            return .oneWindow(
                self.dwindle(
                    \.singleWindowFit, \.singleWindowFit, field: .init(.dwindleSingleWindowFit),
                    field: .init(.monitorDwindleOverrides, row: row, leaf: "singleWindowFit")
                ) { controller.updateDwindleConfig(singleWindowFit: dwindle.singleWindowFit) },
                SingleWindowFit.dwindleModes
            )
        case .splitSharedSpace:
            return .toggle(self.dwindle(
                \.useGlobalGaps, \.useGlobalGaps, field: .init(.dwindleUseGlobalGaps),
                field: .init(.monitorDwindleOverrides, row: row, leaf: "useGlobalGaps")
            ) { controller.updateDwindleConfig() })
        case .splitSpace: return splitSpace
        default:
            return .number(
                everywhere(dwindle, \.resizeStepPercent, field: .init(.dwindleResizeStepPercent)).number(),
                Self.stepRange, isActive: true
            )
        }
    }

    private var splitSpace: SettingsControlValue {
        let dwindle = settings.dwindle
        guard target != nil else {
            let monitors = controller.workspaceManager.monitors
            if monitors.count == 1 { return targeting(.connected(monitors[0])).splitSpace }
            return dwindle.useGlobalGaps ? .nothing : .hint("Choose a display to set the gap there.")
        }
        let own = target?.settings(in: dwindle.monitorOverrides)
        let row = own?.id.uuidString
        let sharesSpace = own?.useGlobalGaps ?? dwindle.useGlobalGaps
        let field = dwindleRow(
            SettingsOwnValue(\.innerGap, inherited: settings.gaps.size),
            field: .init(.monitorDwindleOverrides, row: row, leaf: "innerGap")
        )
        return sharesSpace && !field.isOwn ? .nothing : .number(field, Self.gapRange, isActive: !sharesSpace)
    }
}
