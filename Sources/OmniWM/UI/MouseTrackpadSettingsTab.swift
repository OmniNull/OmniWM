// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct MouseTrackpadSettingsTab: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController
    @State private var missionControlGestureProbe: MissionControlGestureProbe
    @State private var gestureEditor: GestureAssignmentEditor
    @Environment(SettingsNavigationModel.self) private var navigation
    @State private var connectedMonitors: [Monitor] = Monitor.current()

    init(
        settings: SettingsStore,
        controller: WMController,
        missionControlGestureProbe: MissionControlGestureProbe = MissionControlGestureProbe(),
        gestureEditor: GestureAssignmentEditor = GestureAssignmentEditor()
    ) {
        self.settings = settings
        self.controller = controller
        _missionControlGestureProbe = State(initialValue: missionControlGestureProbe)
        _gestureEditor = State(initialValue: gestureEditor)
    }

    var body: some View {
        SettingsTabs(
            selection: Binding(get: { navigation.route.tab ?? "trackpad" }, set: { navigation.selectTab($0) }),
            tabs: [("Trackpad", "trackpad"), ("Mouse & Focus", "mouse")]
        ) { tab in
            if tab == "mouse" {
                Form {
                    mouseMoveAndResizeSection
                    focusFollowsMouseSection
                    niriEdgeNavigationSection
                }
                .formStyle(.grouped)
            } else {
                Form {
                    TrackpadGesturesSettingsPanel(
                        settings: settings,
                        monitors: connectedMonitors,
                        editor: gestureEditor
                    )
                    macOSGestureSection
                }
                .formStyle(.grouped)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .onAppear(perform: missionControlGestureProbe.refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            missionControlGestureProbe.refresh()
        }
        .onReceive(
            NotificationCenter.default
                .publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in
            connectedMonitors = Monitor.current()
        }
    }

    private var macOSGestureSection: some View {
        Section("macOS Gestures") {
            SettingsCaption(
                "macOS can also respond to the same fingers. Turn off matching gestures in System Settings → Trackpad → More Gestures if both actions fire."
            )
            if missionControlGestureProbe.status == .enabled {
                Label(
                    "Mission Control is enabled and may intercept matching upward swipes.",
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Button("Open Trackpad Settings", action: missionControlGestureProbe.openTrackpadSettings)
                .id("Open Trackpad Settings")
                .accessibilityHint("Opens macOS Trackpad settings. Select More Gestures to review system gestures.")
        }
        .id("macOS Gestures")
    }

    private var mouseMoveAndResizeSection: some View {
        Section("Mouse Move & Resize") {
            Picker("Left-Drag Move Modifier", selection: Bindable(settings.gestures).mouseMoveModifier) {
                ForEach(ModifierChord.allCases, id: \.self) { Text($0.localizedDisplayName).tag($0) }
            }
            .id("Left-Drag Move Modifier")
            .settingsField(.gesturesMouseMoveModifier)

            SettingsCaption("Hold this modifier and left-drag inside a tiled window to move it.")

            Picker("Right-Drag Resize Modifier", selection: Bindable(settings.gestures).mouseResizeModifier) {
                ForEach(ModifierChord.allCases, id: \.self) { Text($0.localizedDisplayName).tag($0) }
            }
            .id("Right-Drag Resize Modifier")
            .settingsField(.gesturesMouseResizeModifier)

            SettingsCaption("Hold this modifier and right-drag inside a tiled window to resize it.")

            Picker(
                "Dwindle Group Across Displays",
                selection: Bindable(settings.gestures).dwindleGroupDragAcrossDisplays
            ) {
                ForEach(DwindleGroupDrag.allCases) { mode in
                    Text(mode.localizedDisplayName).tag(mode)
                }
            }
            .id("Dwindle Group Across Displays")
            .settingsField(.gesturesDwindleGroupDragAcrossDisplays)

            SettingsCaption(
                "Choose what dragging a Dwindle group by its title bar moves onto another display. A whole group moved into Niri becomes one tabbed column. Dragging an individual group tab moves only that tab."
            )
        }
        .id("Mouse Move & Resize")
    }

    private var focusFollowsMouseSection: some View {
        Section("Focus Follows Mouse") {
            Toggle("Enable Focus Follows Mouse", isOn: Bindable(settings.focus).followsMouse)
                .id("Enable Focus Follows Mouse")
                .settingsField(.focusFollowsMouse)
                .onChange(of: settings.focus.followsMouse) { _, newValue in
                    controller.setFocusFollowsMouse(newValue)
                }

            Toggle("Raise Window When Focus Follows Mouse", isOn: Bindable(settings.focus).raiseOnMouseFocus)
                .id("Raise Window When Focus Follows Mouse")
                .settingsField(.focusRaiseOnMouseFocus)
                .disabled(!settings.focus.followsMouse)

            Toggle("Only Focus Fully Visible Niri Windows", isOn: Bindable(settings.focus).followsMouseOnlyFullyVisible)
                .id("Only Focus Fully Visible Niri Windows")
                .settingsField(.focusFollowsMouseOnlyFullyVisible)
                .disabled(!settings.focus.followsMouse)

            SettingsCaption(
                "Ignore partially offscreen Niri windows and disable hover navigation at screen edges. Click or use the keyboard to reveal them."
            )

            Picker("Focus Lock Modifier", selection: Bindable(settings.focus).lockModifier) {
                ForEach(FocusLockModifier.allCases, id: \.self) { key in
                    Text(key.localizedDisplayName).tag(key)
                }
            }
            .id("Focus Lock Modifier")
            .settingsField(.focusLockModifier)
            .disabled(!settings.focus.followsMouse)

            SettingsCaption(
                "Hold this modifier to move the cursor over other windows without changing focus."
            )
        }
        .id("Focus Follows Mouse")
    }

    private var niriEdgeNavigationSection: some View {
        let focus = settings.focus
        return Section {
            Toggle("Show Parking Edge Masks", isOn: Bindable(focus).parkingEdgeMasksEnabled)
                .settingsField(.focusParkingEdgeMasksEnabled)

            Toggle("Niri Edge Navigation", isOn: Bindable(focus).edgeNavigationEnabled)
                .id("Niri Edge Navigation")
                .settingsField(.focusEdgeNavigationEnabled)

            SettingsSliderRow(
                field: .init(.focusEdgeNavigationInterval),
                label: "Edge navigation interval",
                value: Bindable(settings.focus).edgeNavigationInterval,
                range: FocusSettings.edgeNavigationIntervalRange,
                step: FocusSettings.edgeNavigationIntervalStep,
                valueText: "\(settings.focus.edgeNavigationInterval.formatted(.number.precision(.fractionLength(0 ... 2))))s"
            )
            .id("Edge navigation interval")
            .disabled(!focus.edgeNavigationEnabled || !focus.followsMouse || focus.followsMouseOnlyFullyVisible)

            SettingsCaption(
                "Hover at a Niri screen edge to move one column after this interval, then repeat while the pointer stays on the edge or preview. Move away to stop."
            )
        }
    }
}
