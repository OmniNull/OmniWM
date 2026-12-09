// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct NiriSettingsTab: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController

    @State private var selectedMonitor: MonitorOverrideTarget.ID?
    @State private var connectedMonitors: [Monitor] = Monitor.current()

    var body: some View {
        let choices = MonitorOverrideTarget.choices(
            monitors: connectedMonitors,
            layers: [settings.niri.monitorOverrides]
        )
        let selected = choices.first { $0.id == selectedMonitor }
        Form {
            MonitorScopeSection(
                selection: $selectedMonitor,
                choices: choices,
                rows: settings.niri.monitorOverrides,
                field: .monitorNiriOverrides,
                reset: { monitor in
                    monitor.store(nil, in: &settings.niri.monitorOverrides)
                    controller.updateMonitorNiriSettings()
                }
            )

            if let monitor = selected {
                MonitorNiriSettingsSection(
                    settings: settings,
                    controller: controller,
                    monitor: monitor
                )
            } else {
                GlobalNiriSettingsSection(
                    settings: settings,
                    controller: controller
                )
            }
        }
        .formStyle(.grouped)
        .onAppear { connectedMonitors = Monitor.current() }
        .onReceive(NotificationCenter.default
            .publisher(for: NSApplication.didChangeScreenParametersNotification))
        { _ in
            connectedMonitors = Monitor.current()
        }
    }
}

private struct GlobalNiriSettingsSection: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController
    @State private var windowTilingSettingsProbe = WindowTilingSettingsProbe()

    var body: some View {
        let spanMode = Binding<NiriDefaultSpanSettingsSection.Mode>(
            get: {
                if settings.niri.defaultContainerPrimarySpan != nil { return .custom }
                return settings.niri.opensNewWindowsAtAppWidth ? .app : .auto
            },
            set: { mode in
                settings.niri.opensNewWindowsAtAppWidth = mode == .app
                settings.niri.defaultContainerPrimarySpan = mode == .custom
                    ? (settings.niri.defaultContainerPrimarySpan ?? 0.5)
                    : nil
                controller.applyNiriDefaultSpanSettings()
            }
        )
        let defaultContainerPrimarySpanPercent = Binding(
            get: { Int(((settings.niri.defaultContainerPrimarySpan ?? 0.5) * 100).rounded()) },
            set: { newPercent in
                settings.niri.defaultContainerPrimarySpan = Double(min(100, max(5, newPercent))) / 100.0
                controller.updateNiriConfig(defaultContainerPrimarySpan: settings.niri.defaultContainerPrimarySpan)
            }
        )
        let presets = settings.niri.containerPrimarySpanPresets

        Section("Niri Layout") {
            SettingsSliderRow(
                field: .init(.niriVisibleContainerCount, .niriFitToVisibleContainerCount),
                label: String(localized: "Visible Containers"),
                value: Binding(
                    get: { settings.niri.fitToVisibleContainerCount ? Double(settings.niri.visibleContainerCount) : 0 },
                    set: { newValue in
                        settings.niri.fitToVisibleContainerCount = newValue > 0
                        if newValue > 0 {
                            settings.niri.visibleContainerCount = Int(newValue)
                        }
                    }
                ),
                range: 0 ... 5,
                step: 1,
                valueText: settings.niri.fitToVisibleContainerCount
                    ? "\(settings.niri.visibleContainerCount)"
                    : String(localized: "Off"),
                valueWidth: 32
            )
            .id("Visible Containers")
            .onChange(of: settings.niri.fitToVisibleContainerCount ? settings.niri.visibleContainerCount : 0) {
                controller.applyNiriVisibleContainerSettings()
            }

            SettingsCaption(
                localized: "With fewer columns than this number, columns grow to fill the display. Off keeps their own widths in horizontal strips and heights in vertical strips."
            )

            Toggle("Infinite Loop Navigation", isOn: Bindable(settings.niri).infiniteLoop)
                .id("Infinite Loop Navigation")
                .settingsField(.niriInfiniteLoop)
                .onChange(of: settings.niri.infiniteLoop) { _, newValue in
                    controller.updateNiriConfig(infiniteLoop: newValue)
                }

            Picker("Center Focused Column", selection: Bindable(settings.niri).centerFocusedColumn) {
                ForEach(CenterFocusedColumn.allCases, id: \.self) { mode in
                    Text(mode.localizedDisplayName).tag(mode)
                }
            }
            .id("Center Focused Column")
            .settingsField(.niriCenterFocusedColumn)
            .onChange(of: settings.niri.centerFocusedColumn) { _, newValue in
                controller.updateNiriConfig(centerFocusedColumn: newValue)
            }

            Toggle("Always Center Single Column", isOn: Bindable(settings.niri).alwaysCenterSingleColumn)
                .id("Always Center Single Column")
                .settingsField(.niriAlwaysCenterSingleColumn)
                .onChange(of: settings.niri.alwaysCenterSingleColumn) { _, newValue in
                    controller.updateNiriConfig(alwaysCenterSingleColumn: newValue)
                }

            SettingsCaption(localized: "Also centers a strip whose columns all fit on the display.")

            Toggle("Keep Strip Ends on Screen", isOn: Bindable(settings.niri).keepStripEndsOnScreen)
                .id("Keep Strip Ends on Screen")
                .settingsField(.niriKeepStripEndsOnScreen)
                .onChange(of: settings.niri.keepStripEndsOnScreen) {
                    controller.applyNiriStripPolicies()
                }

            SettingsCaption(
                localized: "Focusing or closing the first or last column leaves no empty space past the end of the strip."
            )

            SettingsSliderRow(
                field: .init(.niriEdgePeekPercent),
                label: String(localized: "Peripheral Vision"),
                value: Bindable(settings.niri).edgePeekPercent,
                range: 0 ... 10,
                step: 0.5,
                valueText: settings.niri.edgePeekPercent.formatted(.number.precision(.fractionLength(0 ... 1))) + "%",
                valueWidth: 56
            )
            .id("Peripheral Vision")
            .onChange(of: settings.niri.edgePeekPercent) {
                controller.updateNiriConfig(edgePeekShare: controller.edgePeekShare)
            }

            SettingsCaption(
                localized: "Keeps part of the next window in view at each strip edge that has more windows. Columns and resizes leave room for it unless a window needs more space. A share of the display’s width for horizontal strips or height for vertical strips; at 0%, peeking is off."
            )

            Toggle("Show Previews at Shared Display Edges", isOn: Bindable(settings.niri).showSharedEdgePreviews)
                .id("Show Previews at Shared Display Edges")
                .settingsField(.niriShowSharedEdgePreviews)
                .onChange(of: settings.niri.showSharedEdgePreviews) {
                    controller.pruneEdgePictures()
                    controller.layoutRefreshController.requestRelayout(reason: .layoutConfigChanged)
                }

            Toggle("Focus Clicked Windows Without Scrolling", isOn: Bindable(settings.focus).clickFocusWithoutScrolling)
                .id("Focus Clicked Windows Without Scrolling")
                .settingsField(.focusClickFocusWithoutScrolling)

            SettingsCaption(
                localized: "A left click on a partially visible window focuses it without moving the viewport. Keyboard navigation, gestures, Cmd-Tab, and the Dock still scroll windows into view. Has no effect when Center Focused Column is Always."
            )

            Toggle("Allow Overscroll", isOn: Bindable(settings.niri).allowOverscroll)
                .id("Allow Overscroll")
                .settingsField(.niriAllowOverscroll)
                .onChange(of: settings.niri.allowOverscroll) { _, _ in
                    controller.updateNiriConfig(edgeOverscroll: settings.niri.edgeOverscroll)
                }

            SettingsSliderRow(
                field: .init(.niriOverscrollVisibleStripPercent),
                label: String(localized: "Overscroll Visible Strip"),
                value: Binding(
                    get: { Double(settings.niri.overscrollVisibleStripPercent) },
                    set: { settings.niri.overscrollVisibleStripPercent = Int($0) }
                ),
                range: 1 ... 100,
                step: 1,
                valueText: "\(settings.niri.overscrollVisibleStripPercent)%",
                valueWidth: 48
            )
            .id("Overscroll Visible Strip")
            .disabled(!settings.niri.allowOverscroll)
            .onChange(of: settings.niri.overscrollVisibleStripPercent) { _, _ in
                controller.updateNiriConfig(edgeOverscroll: settings.niri.edgeOverscroll)
            }
            SettingsCaption(
                localized: "Scroll past the first or last container to expose the desktop. The visible strip is a percentage of the edge container's primary span, capped at the viewport span."
            )

            Toggle("Gaps at Screen Edges", isOn: Bindable(settings.niri).edgeGaps)
                .id("Gaps at Screen Edges")
                .settingsField(.niriEdgeGaps)
                .onChange(of: settings.niri.edgeGaps) { _, _ in
                    controller.updateMonitorGapSettings()
                }

            Toggle(
                "Stack Moved Window Into Adjacent Column",
                isOn: Bindable(settings.niri).moveWindowStacksIntoColumn
            )
            .id("Stack Moved Window Into Adjacent Column")
            .settingsField(.niriMoveWindowStacksIntoColumn)

            Toggle("Shrink Columns to Fit", isOn: Bindable(settings.niri).shrinkToFit)
                .id("Shrink Columns to Fit")
                .settingsField(.niriShrinkToFit)
                .onChange(of: settings.niri.shrinkToFit) { _, newValue in
                    controller.updateNiriConfig(shrinkToFit: newValue)
                }
            SettingsCaption(
                localized: "Keyboard resizing also resizes the other visible columns to fill the view, and visible columns that would extend past it are fitted on their own."
            )

            SingleWindowFitControls(
                label: String(localized: "Single Window"),
                field: .niriSingleWindowFit,
                fit: settings.niri.singleWindowFit,
                modes: SingleWindowFit.niriModes,
                onChange: { newValue in
                    settings.niri.singleWindowFit = newValue
                    controller.updateNiriConfig(singleWindowFit: newValue)
                }
            )
            SettingsCaption(
                localized: "How a lone window is sized: Full Screen fills the work area; Custom uses a fixed width × height; Container Primary Span keeps the configured primary span."
            )

            LabeledContent("Resize Increment") {
                HStack {
                    TextField("Resize Increment", value: Bindable(settings.niri).resizeStepPercent, format: .number)
                        .id("Resize Increment")
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 48)
                        .multilineTextAlignment(.trailing)
                    Text("%")
                        .foregroundStyle(.secondary)
                }
            }
            .settingsField(.niriResizeStepPercent)
        }
        .id("Niri Layout")

        Section("Undo and Redo") {
            if !windowTilingSettingsProbe.enabledSettings.isEmpty {
                windowTilingNote
            }

            LayoutHistoryHotkeyRow(actionId: "undo", anchor: "Undo", settings: settings, controller: controller)
                .onAppear { windowTilingSettingsProbe.refresh() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    windowTilingSettingsProbe.refresh()
                }

            LayoutHistoryHotkeyRow(actionId: "redo", anchor: "Redo", settings: settings, controller: controller)

            SettingsCaption(
                localized: "Undo takes back the last change to the windows in this workspace, such as a move, a stack, a resize or tabs, up to 20 changes. Redo puts it back."
            )
        }

        NiriDefaultSpanSettingsSection(
            allowsGlobal: false,
            mode: spanMode,
            percent: defaultContainerPrimarySpanPercent
        )

        NiriKeptSizesSettingsSection(settings: settings, controller: controller)

        Section("Container Primary Span Presets") {
            ForEach(presets.indices, id: \.self) { index in
                LabeledContent("Preset \(index + 1)") {
                    HStack {
                        TextField("Preset \(index + 1)", value: Binding(
                            get: { Int(presets[index] * 100) },
                            set: { newPercent in
                                editPresets(keeping: presets.indices.map(Optional.some)) {
                                    $0[index] = Double(min(100, max(5, newPercent))) / 100.0
                                }
                            }
                        ), format: .number)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 48)
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel("Preset \(index + 1) primary span")
                        Text("%")
                            .foregroundStyle(.secondary)
                        Button(role: .destructive) {
                            editPresets(keeping: presets.indices.filter { $0 != index }.map(Optional.some)) {
                                $0.remove(at: index)
                            }
                        } label: {
                            Label("Remove preset \(index + 1)", systemImage: "minus.circle")
                                .labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                        .help("Remove preset \(index + 1)")
                        .disabled(settings.niri.containerPrimarySpanPresets.count <= 2)
                    }
                }
                .settingsField(.niriContainerPrimarySpanPresets, index: index)
            }

            HStack {
                Button("Add Preset") {
                    editPresets(keeping: presets.indices.map(Optional.some) + [nil]) { $0.append(0.5) }
                }
                .id("Add Preset")
                Button("Reset Cycle Presets") {
                    settings.niri.containerPrimarySpanPresets = NiriSettings.defaultContainerPrimarySpanPresets
                    controller.updateNiriConfig(containerPrimarySpanPresets: settings.niri.containerPrimarySpanPresets)
                }
                .id("Reset Cycle Presets")
            }
            .settingsField(.niriContainerPrimarySpanPresets)
            SettingsCaption(localized: "Span-cycling commands use these presets in order. Duplicates are allowed.")
        }
        .id(settings.niri.containerPrimarySpanPresets.count)
    }
}

extension GlobalNiriSettingsSection {
    private func editPresets(keeping rows: [Int?], _ edit: (inout [Double]) -> Void) {
        var presets = settings.niri.containerPrimarySpanPresets
        edit(&presets)
        settings.editList(at: ["niri", "containerPrimarySpanPresets"], keeping: rows) {
            settings.niri.containerPrimarySpanPresets = presets
        }
        controller.updateNiriConfig(containerPrimarySpanPresets: settings.niri.containerPrimarySpanPresets)
    }

    private var windowTilingNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                "macOS window tiling interferes with dragging. Turn off these settings in Desktop & Dock:",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            ForEach(windowTilingSettingsProbe.enabledSettings, id: \.preferenceKey) { setting in
                Text(verbatim: "• \(setting.localizedName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("Open Desktop & Dock Settings", action: windowTilingSettingsProbe.openDesktopAndDockSettings)
                .accessibilityHint("Opens macOS Desktop & Dock settings, where window tiling can be turned off.")
        }
    }
}

struct NiriDefaultSpanSettingsSection: View {
    enum Mode {
        case useGlobal
        case auto
        case app
        case custom
    }

    let allowsGlobal: Bool
    var row: String?
    @Binding var mode: Mode
    @Binding var percent: Int

    var body: some View {
        Section("Default New Container Primary Span") {
            Picker("Span Mode", selection: $mode) {
                if allowsGlobal {
                    Text("Use Global").tag(Mode.useGlobal)
                }
                Text("Auto").tag(Mode.auto)
                Text("App’s Own Size").tag(Mode.app)
                Text("Custom").tag(Mode.custom)
            }
            .id("Span Mode")
            .pickerStyle(.segmented)
            .frame(maxWidth: allowsGlobal ? 460 : 360)
            .settingsField(
                allowsGlobal ? .monitorNiriOverrides : .niriDefaultContainerPrimarySpan,
                row: row,
                leaf: "defaultContainerPrimarySpan"
            )

            if mode == .custom {
                LabeledContent("Custom Span") {
                    HStack {
                        TextField("Custom Span", value: $percent, format: .number)
                            .id("Custom Span")
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 48)
                            .multilineTextAlignment(.trailing)
                        Text("%")
                            .foregroundStyle(.secondary)
                    }
                }
                .settingsField(
                    allowsGlobal ? .monitorNiriOverrides : .niriDefaultContainerPrimarySpan,
                    row: row,
                    leaf: "defaultContainerPrimarySpan"
                )
            }

            switch mode {
            case .useGlobal:
                SettingsCaption(localized: "Follows the span setting for All Displays.")
            case .auto:
                SettingsCaption(
                    localized: "Auto divides the primary axis by the Visible Containers setting, or uses Preset 1 when that is Off."
                )
            case .app:
                SettingsCaption(
                    localized: "A new window keeps its app’s width in a horizontal strip or height in a vertical strip. A window with an opening-size rule keeps its rule."
                )
            case .custom:
                SettingsCaption(
                    localized: "New or claimed containers start at this primary span until you resize them."
                )
            }
        }
        .id("Default New Container Primary Span")
    }
}

private struct NiriKeptSizesSettingsSection: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController

    var body: some View {
        Section("Kept Sizes") {
            Toggle("Keep Existing Window Sizes", isOn: Bindable(settings.niri).keepExistingWindowWidth)
                .id("Keep Existing Window Sizes")
                .settingsField(.niriKeepExistingWindowWidth)

            SettingsCaption(
                localized: "A window already open when OmniWM first tiles it keeps its width in a horizontal strip or height in a vertical strip."
            )

            Toggle("Keep Size When Pulling Out or Gathering", isOn: Bindable(settings.niri).keepSizeOnUnstack)
                .id("Keep Size When Pulling Out or Gathering")
                .settingsField(.niriKeepSizeOnUnstack)
                .onChange(of: settings.niri.keepSizeOnUnstack) {
                    controller.applyNiriStripPolicies()
                }

            SettingsCaption(
                localized: "A window moved out of a stack, or gathered into a new column, takes the size of the column it came from."
            )

            Toggle(
                "Keep Sizes When Moving a Workspace to Another Display",
                isOn: Bindable(settings.niri).keepSizesOnDisplayMove
            )
            .id("Keep Sizes When Moving a Workspace to Another Display")
            .settingsField(.niriKeepSizesOnDisplayMove)
            .onChange(of: settings.niri.keepSizesOnDisplayMove) {
                controller.applyNiriStripPolicies()
            }

            Toggle("Keep Sizes When Layout Settings Change", isOn: Bindable(settings.niri).keepSizesOnSettingsChange)
                .id("Keep Sizes When Layout Settings Change")
                .settingsField(.niriKeepSizesOnSettingsChange)

            SettingsCaption(
                localized: "Changing Visible Containers or the default span leaves open columns as they are."
            )
        }
        .id("Kept Sizes")
    }
}
