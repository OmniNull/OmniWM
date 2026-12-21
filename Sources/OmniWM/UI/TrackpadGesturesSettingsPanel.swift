// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TrackpadGesturesSettingsPanel: View {
    private enum FocusedControl: Hashable {
        case action(GestureAssignmentAction)
        case resolution(String)
    }

    @Bindable var settings: SettingsStore
    let monitors: [Monitor]
    @State private var editor = GestureAssignmentEditor()
    @AccessibilityFocusState private var focusedProposal: GestureAssignmentAction?
    @FocusState private var focusedControl: FocusedControl?

    init(
        settings: SettingsStore,
        monitors: [Monitor],
        editor: GestureAssignmentEditor = GestureAssignmentEditor()
    ) {
        self.settings = settings
        self.monitors = monitors
        _editor = State(initialValue: editor)
    }

    var body: some View {
        Section("Trackpad Gestures") {
            SettingsCaption(
                "Choose fingers for each action. You can configure a gesture before turning it on."
            )
            ForEach(GestureAssignmentAction.allCases) { action in
                gestureRow(action)
            }
        }
        .onChange(of: settings.gestures.export()) { _, _ in refreshProposal() }
        .onChange(of: settings.monitors.orientationOverrides) { _, _ in refreshProposal() }
        .onChange(of: monitors) { _, _ in refreshProposal() }
        .onChange(of: editor.proposal?.edit) { previous, edit in
            focusedProposal = edit?.action
            if let resolution = editor.proposal?.resolutions.first {
                focusedControl = .resolution(resolution.id)
            } else if let previous {
                focusedControl = .action(previous.action)
            }
        }
        sharedControls
    }

    private func gestureRow(_ action: GestureAssignmentAction) -> some View {
        let gestures = settings.gestures.export()
        let enabled = action.isEnabled(in: gestures)
        let conflict = enabled ? nil : GestureAssignmentEditor.conflict(
            enabling: action, settings: settings, monitors: monitors
        )
        return VStack(alignment: .leading, spacing: 8) {
            SettingsDisclosure(
                title: Text(action.title).fontWeight(.medium),
                accessibilityLabel: Text("\(action.title) details")
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    gestureDetails(action)
                }
            } accessory: {
                gestureControls(action, needsSetup: conflict != nil)
            }
            SettingsCaption(description(for: action))
            if let proposal = editor.proposal, proposal.edit.action == action {
                proposalView(proposal)
            } else if let conflict {
                Label("Off · \(conflict.localizedDescription)", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if action.fingerCount(in: gestures) == 2 {
                Label("Two-finger gestures can intercept normal scrolling in apps.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func gestureControls(_ action: GestureAssignmentAction, needsSetup: Bool) -> some View {
        HStack(spacing: 12) {
            Picker("\(action.title) fingers", selection: Binding(
                get: { action.fingerCount(in: settings.gestures.export()) },
                set: { submit(action, .fingers($0)) }
            )) {
                ForEach(action.supportedFingerCounts, id: \.self) { fingers in
                    Text("\(fingers) fingers").tag(fingers)
                }
            }
            .labelsHidden()
            .frame(width: 112)
            .accessibilityIdentifier("gesture-\(action.rawValue)-fingers")
            .settingsField(action.settingsFields.fingers)
            if needsSetup {
                Button("Set Up…") { submit(action, .enabled(true)) }
                    .focused($focusedControl, equals: .action(action))
                    .frame(width: 80, alignment: .trailing)
                    .accessibilityLabel("Set up \(action.title)")
                    .accessibilityHint("Review conflicting assignments and choose which gestures to turn off.")
                    .settingsField(action.settingsFields.enabled)
            } else {
                Toggle("\(action.title)", isOn: Binding(
                    get: { action.isEnabled(in: settings.gestures.export()) },
                    set: { submit(action, .enabled($0)) }
                ))
                .toggleStyle(.switch)
                .focused($focusedControl, equals: .action(action))
                .labelsHidden()
                .frame(width: 80, alignment: .trailing)
                .accessibilityIdentifier("gesture-\(action.rawValue)-enabled")
                .settingsField(action.settingsFields.enabled)
            }
        }
    }

    private func proposalView(_ proposal: GestureAssignmentProposal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Not applied · \(proposal.edit.summary)", systemImage: "exclamationmark.triangle")
                .fontWeight(.medium)
                .accessibilityFocused($focusedProposal, equals: proposal.edit.action)
            if proposal.refreshed {
                Text("Your settings or displays changed. Review the updated choices before applying.")
            }
            if let conflict = proposal.conflict {
                Text(conflict.localizedDescription)
            }
            ForEach(proposal.resolutions) { resolution in
                VStack(alignment: .leading, spacing: 4) {
                    if !resolution.disabledActions.isEmpty {
                        Text(resolution.title(for: proposal.edit))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button {
                        editor.confirm(resolution, settings: settings, monitors: monitors)
                    } label: {
                        Text(proposal.edit.summary)
                    }
                    .accessibilityLabel(resolution.title(for: proposal.edit))
                    .focused($focusedControl, equals: .resolution(resolution.id))
                    if resolution.disablesMouseWheelScrolling {
                        Text("Also turns off modifier + mouse-wheel column scrolling.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Button("Cancel", action: editor.cancel)
        }
        .font(.caption)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func gestureDetails(_ action: GestureAssignmentAction) -> some View {
        switch action {
        case .columns:
            columnDetails
        case .workspaces:
            Picker("Swipe axis", selection: Binding(
                get: { settings.gestures.workspaceSwipeAxis },
                set: { submit(.workspaces, .workspaceAxis($0)) }
            )) {
                ForEach(WorkspaceSwipeAxis.allCases) { axis in
                    Text(axis.localizedDisplayName).tag(axis)
                }
            }
            .settingsField(.gesturesWorkspaceSwipeAxis)
            SettingsCaption(
                "When sharing fingers with column scrolling in Niri, workspace swipes use the perpendicular direction on each display. The selected axis applies without column scrolling."
            )
            SettingsSliderRow(
                field: .init(.gesturesWorkspaceSwipeSensitivity),
                label: "Swipe sensitivity",
                value: Bindable(settings.gestures).workspaceSwipeSensitivity,
                range: GestureSettings.workspaceSwipeSensitivityRange,
                step: 0.1,
                valueText: "\(settings.gestures.workspaceSwipeSensitivity.formatted(.number.precision(.fractionLength(1))))x"
            )
            SettingsCaption("Increase to switch workspaces with less finger travel.")
            Picker("At the ends", selection: Bindable(settings.gestures).workspaceSwipeEdgeBehavior) {
                ForEach(WorkspaceSwipeEdgeBehavior.allCases) { behavior in
                    Text(behavior.localizedDisplayName).tag(behavior)
                }
            }
            .settingsField(.gesturesWorkspaceSwipeEdgeBehavior)
            SettingsCaption(
                "Wrap Around moves between the last and first workspace. Stop ignores swipes past either end. Open One Empty Workspace moves from the last occupied workspace to an empty one, creating it if needed, and ignores swipes past an empty last workspace or before the first."
            )
        case .overview:
            SettingsCaption(
                "Swipe up to open and down to close. Thumbnails follow your fingers; move past halfway or flick to commit. Lift all fingers between gestures."
            )
        case .move:
            SettingsCaption(
                "Point at a tiled window and drag without clicking. Other windows make room as you move. Lift to settle."
            )
        case .resize:
            SettingsCaption(
                "Point at a tiled window and drag without clicking. Resize pulls the nearest movable edges. Lift your fingers to finish."
            )
        }
    }

    private var columnDetails: some View {
        Group {
            SettingsSliderRow(
                field: .init(.gesturesScrollSensitivity),
                label: "Scroll sensitivity",
                value: Bindable(settings.gestures).scrollSensitivity,
                range: 0.1 ... 100.0,
                step: 0.1,
                valueText: "\(settings.gestures.scrollSensitivity.formatted(.number.precision(.fractionLength(1))))x"
            )
            Picker("Trackpad scroll style", selection: Bindable(settings.gestures).trackpadScrollStyle) {
                ForEach(TrackpadScrollStyle.allCases) { style in
                    Text(style.localizedDisplayName).tag(style)
                }
            }
            .settingsField(.gesturesTrackpadScrollStyle)
            SettingsCaption(
                settings.gestures.trackpadScrollStyle == .momentum
                    ? "Free inertial scrolling with rubber-band edges."
                    : "Scroll snaps to the nearest column."
            )
            Picker("Mouse scroll modifier", selection: Bindable(settings.gestures).scrollModifierKey) {
                ForEach(ScrollModifierKey.allCases, id: \.self) { key in
                    Text(key.localizedDisplayName).tag(key)
                }
            }
            .settingsField(.gesturesScrollModifierKey)
            SettingsCaption(
                "Hold this modifier and scroll the mouse wheel to scroll columns. Turning off Scroll columns disables both trackpad and modified mouse-wheel column scrolling."
            )
            SettingsSliderRow(
                field: .init(.gesturesMouseWheelSensitivity),
                label: "Mouse wheel sensitivity",
                value: Bindable(settings.gestures).mouseWheelSensitivity,
                range: GestureSettings.mouseWheelSensitivityRange,
                step: 0.1,
                valueText: "\(settings.gestures.mouseWheelSensitivity.formatted(.number.precision(.fractionLength(1))))x"
            )
            .id("Mouse wheel sensitivity")
            SettingsCaption(
                "Increase to switch columns with less wheel movement. Affects smooth mouse-wheel navigation only. Trackpad gestures and normal app scrolling are unchanged."
            )
        }
    }

    private var sharedControls: some View {
        Section("Shared Gesture Controls") {
            windowSpeedRow(
                "Move speed", field: .gesturesWindowMoveSensitivity,
                value: Bindable(settings.gestures).windowMoveSensitivity
            )
            windowSpeedRow(
                "Resize speed",
                field: .gesturesWindowGestureSensitivity,
                value: Bindable(settings.gestures).windowResizeSensitivity
            )
            SettingsCaption("Increase either speed to cover the same distance with less finger travel.")
            Toggle("Invert Direction (Natural)", isOn: Bindable(settings.gestures).invertDirection)
                .settingsField(.gesturesInvertDirection)
            SettingsCaption(
                settings.gestures.invertDirection
                    ? "Affects column scrolling and workspace swipes. Swipe right = scroll right."
                    : "Affects column scrolling and workspace swipes. Swipe right = scroll left."
            )
        }
    }

    private func windowSpeedRow(_ label: String, field: SettingsFieldID, value: Binding<Double>) -> some View {
        SettingsSliderRow(
            field: .init(field),
            label: label, value: value, range: GestureSettings.windowGestureSensitivityRange, step: 0.1,
            valueText: "\(value.wrappedValue.formatted(.number.precision(.fractionLength(1))))x"
        )
    }

    private func description(for action: GestureAssignmentAction) -> String {
        switch action {
        case .columns:
            "Scroll along the Niri layout direction. Also enables modified mouse-wheel scrolling."
        case .workspaces:
            if settings.gestures.workspaceSwipeAxisLockedToVertical {
                "Switch workspaces under the pointer; perpendicular to column scrolling in Niri."
            } else {
                "Switch workspaces under the pointer with \(settings.gestures.workspaceSwipeAxis.localizedSwipePhrase)."
            }
        case .overview:
            "Swipe up to open Overview and down to close it."
        case .move:
            "Drag without clicking to rearrange tiled windows on the same display."
        case .resize:
            "Drag without clicking to resize the nearest movable window edges."
        }
    }

    private func submit(_ action: GestureAssignmentAction, _ change: GestureAssignmentEdit.Change) {
        editor.submit(.init(action: action, change: change), settings: settings, monitors: monitors)
    }

    private func refreshProposal() {
        editor.refresh(settings: settings, monitors: monitors)
    }
}

extension GestureAssignmentAction {
    fileprivate var settingsFields: (enabled: SettingsFieldID, fingers: SettingsFieldID) {
        switch self {
        case .columns: (SettingsFieldID.gesturesScrollEnabled, SettingsFieldID.gesturesFingerCount)
        case .workspaces: (
                SettingsFieldID.gesturesWorkspaceSwipeEnabled,
                SettingsFieldID.gesturesWorkspaceSwipeFingerCount
            )
        case .overview: (
                SettingsFieldID.gesturesOverviewGestureEnabled,
                SettingsFieldID.gesturesOverviewGestureFingerCount
            )
        case .move: (SettingsFieldID.gesturesWindowMoveEnabled, SettingsFieldID.gesturesWindowMoveFingerCount)
        case .resize: (SettingsFieldID.gesturesWindowResizeEnabled, SettingsFieldID.gesturesWindowResizeFingerCount)
        }
    }
}
