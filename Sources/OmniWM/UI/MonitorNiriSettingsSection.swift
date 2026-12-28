// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct MonitorNiriSettingsSection: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController
    let monitor: MonitorOverrideTarget

    private func updateSetting(_ update: (inout MonitorNiriSettings) -> Void) {
        var ms = monitor.settings(in: settings.niri.monitorOverrides) ?? MonitorNiriSettings(monitorName: monitor.name)
        update(&ms)
        monitor.store(ms.hasOverrides ? ms : nil, in: &settings.niri.monitorOverrides)
        controller.updateMonitorNiriSettings()
    }

    var body: some View {
        let ms = monitor.settings(in: settings.niri.monitorOverrides)
        let row = ms?.id.uuidString
        let resolved = settings.niri.resolved(override: ms)
        let effectiveSpan = resolved.defaultContainerPrimarySpan ?? 1.0 / Double(resolved.visibleContainerCount)
        let spanMode = Binding<NiriDefaultSpanSettingsSection.Mode>(
            get: {
                switch monitor.settings(in: settings.niri.monitorOverrides)?.defaultContainerPrimarySpan {
                case nil: .useGlobal
                case .auto: .auto
                case .app: .app
                case .custom: .custom
                }
            },
            set: { mode in
                let span: NiriContainerPrimarySpanOverride? = switch mode {
                case .useGlobal: nil
                case .auto: .auto
                case .app: .app
                case .custom: .custom(effectiveSpan)
                }
                updateSetting { $0.defaultContainerPrimarySpan = span }
            }
        )
        let spanPercent = Binding(
            get: { Int((effectiveSpan * 100).rounded()) },
            set: { percent in
                updateSetting {
                    $0.defaultContainerPrimarySpan = .custom(Double(min(100, max(5, percent))) / 100.0)
                }
            }
        )

        Section("Niri Layout") {
            OverridableSlider(
                field: .init(
                    .monitorNiriOverrides,
                    row: row,
                    leaf: "visibleContainerCount",
                    "fitToVisibleContainerCount"
                ),
                label: "Visible Containers",
                value: ms?.visibleContainerCount == nil && ms?.fitToVisibleContainerCount == nil
                    ? nil
                    : resolved.fitsVisibleContainerCount ? Double(resolved.visibleContainerCount) : 0,
                globalValue: settings.niri.fitToVisibleContainerCount ? Double(settings.niri.visibleContainerCount) : 0,
                range: 0 ... 5,
                step: 1,
                formatter: { $0 > 0 ? "\(Int($0))" : "Off" },
                onChange: { newValue in
                    updateSetting {
                        $0.fitToVisibleContainerCount = newValue > 0
                        if newValue > 0 {
                            $0.visibleContainerCount = Int(newValue)
                        }
                    }
                    if newValue > 0, let display = monitor.monitor {
                        controller.rebalanceNiriSizesForVisibleContainerCountChange(on: display.id)
                    }
                },
                onReset: {
                    updateSetting {
                        $0.visibleContainerCount = nil
                        $0.fitToVisibleContainerCount = nil
                    }
                }
            )

            if monitor.monitor == nil, !resolved.fitsVisibleContainerCount, let count = ms?.visibleContainerCount {
                LabeledContent("Saved Visible Container Count", value: count.formatted())
            }

            OverridableToggle(
                field: .init(.monitorNiriOverrides, row: row, leaf: "infiniteLoop"),
                label: "Infinite Loop Navigation",
                value: ms?.infiniteLoop,
                globalValue: settings.niri.infiniteLoop,
                onChange: { newValue in updateSetting { $0.infiniteLoop = newValue } },
                onReset: { updateSetting { $0.infiniteLoop = nil } }
            )

            OverridablePicker(
                field: .init(.monitorNiriOverrides, row: row, leaf: "centerFocusedColumn"),
                label: "Center Focused Column",
                value: ms?.centerFocusedColumn,
                globalValue: settings.niri.centerFocusedColumn,
                options: CenterFocusedColumn.allCases,
                displayName: { $0.localizedDisplayName },
                onChange: { newValue in updateSetting { $0.centerFocusedColumn = newValue } },
                onReset: { updateSetting { $0.centerFocusedColumn = nil } }
            )

            OverridableToggle(
                field: .init(.monitorNiriOverrides, row: row, leaf: "alwaysCenterSingleColumn"),
                label: "Always Center Single Column",
                value: ms?.alwaysCenterSingleColumn,
                globalValue: settings.niri.alwaysCenterSingleColumn,
                onChange: { newValue in updateSetting { $0.alwaysCenterSingleColumn = newValue } },
                onReset: { updateSetting { $0.alwaysCenterSingleColumn = nil } }
            )

            OverridableToggle(
                field: .init(.monitorNiriOverrides, row: row, leaf: "allowOverscroll"),
                label: "Allow Overscroll",
                value: ms?.allowOverscroll,
                globalValue: settings.niri.allowOverscroll,
                onChange: { newValue in updateSetting { $0.allowOverscroll = newValue } },
                onReset: { updateSetting { $0.allowOverscroll = nil } }
            )

            OverridableSlider(
                field: .init(.monitorNiriOverrides, row: row, leaf: "overscrollVisibleStripPercent"),
                label: "Overscroll Visible Strip",
                value: ms?.overscrollVisibleStripPercent.map(Double.init),
                globalValue: Double(settings.niri.overscrollVisibleStripPercent),
                range: 1 ... 100,
                step: 1,
                formatter: { "\(Int($0))%" },
                onChange: { newValue in updateSetting { $0.overscrollVisibleStripPercent = Int(newValue) } },
                onReset: { updateSetting { $0.overscrollVisibleStripPercent = nil } }
            )
            .disabled(
                !(ms?.allowOverscroll ?? settings.niri.allowOverscroll) &&
                    (monitor.monitor != nil || ms?.overscrollVisibleStripPercent == nil)
            )

            SingleWindowFitControls(
                label: "Single Window",
                field: .monitorNiriOverrides,
                row: row,
                fit: Binding(
                    get: {
                        monitor.settings(in: settings.niri.monitorOverrides)?.singleWindowFit
                            ?? settings.niri.singleWindowFit
                    },
                    set: { newValue in updateSetting { $0.singleWindowFit = newValue } }
                ),
                modes: SingleWindowFit.niriModes,
                isOverridden: ms?.singleWindowFit != nil,
                onReset: { updateSetting { $0.singleWindowFit = nil } }
            )

            OverridableSlider(
                field: .init(.monitorNiriOverrides, row: row, leaf: "edgePeekPercent"),
                label: "Peripheral Vision",
                value: ms?.edgePeekPercent,
                globalValue: settings.niri.edgePeekPercent,
                range: 0 ... 10,
                step: 0.5,
                formatter: { $0.formatted(.number.precision(.fractionLength(0 ... 1))) + "%" },
                onChange: { newValue in updateSetting { $0.edgePeekPercent = newValue } },
                onReset: { updateSetting { $0.edgePeekPercent = nil } }
            )

            SettingsCaption(
                "Keeps part of the next window in view at each strip edge that has more windows. Columns and resizes leave room for it unless a window needs more space. A share of the display’s width for horizontal strips or height for vertical strips; at 0%, peeking is off."
            )
        }
        .id("Niri Layout")

        NiriDefaultSpanSettingsSection(allowsGlobal: true, row: row, mode: spanMode, percent: spanPercent)
    }
}
