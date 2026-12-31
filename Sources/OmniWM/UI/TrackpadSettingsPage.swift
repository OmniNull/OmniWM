// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TrackpadSettingsPage: View {
    let settings: SettingsStore
    let controller: WMController
    @Bindable var navigation: SettingsNavigationModel
    @State private var probe: MissionControlGestureProbe
    @State private var editor: GestureAssignmentEditor
    @State private var monitors = Monitor.current()
    @State private var shown = GestureAssignmentAction.columns

    init(
        settings: SettingsStore,
        controller: WMController,
        navigation: SettingsNavigationModel,
        probe: MissionControlGestureProbe = MissionControlGestureProbe(),
        editor: GestureAssignmentEditor = GestureAssignmentEditor()
    ) {
        self.settings = settings
        self.controller = controller
        self.navigation = navigation
        _probe = State(initialValue: probe)
        _editor = State(initialValue: editor)
    }

    private static let macOS = SettingsGroup(
        title: "macOS uses gestures too", icon: "hand.raised", tint: .yellow,
        otherAnchors: ["macOS Gestures", "Open Trackpad Settings"]
    )

    static let groups = GestureAssignmentAction.allCases.map(\.group) + [
        SettingsGroup(title: "Direction", icon: "hand.draw", tint: .coral, keys: [.naturalDirection]), macOS
    ]

    var body: some View {
        let context = SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo)
        SettingsPageFrame { _ in
            VStack(spacing: 16) {
                SettingsTrackpadPicture(
                    action: shown, fingers: shown.fingerCount(in: settings.gestures.export()),
                    isUpright: shown == .workspaces && settings.gestures.effectiveWorkspaceSwipeAxis == .vertical
                )
                .aspectRatio(1.4, contentMode: .fit)
                Text(shown.title).font(.headline)
                Text(shown.purpose).multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
        } list: {
            SettingsGroupList(
                groups: Self.groups, context: context, navigation: navigation,
                onShow: { group in
                    if let action = GestureAssignmentAction.allCases
                        .first(where: { $0.group == group }) { shown = action }
                },
                lead: { group in
                    if let action = GestureAssignmentAction.allCases.first(where: { $0.group == group }) {
                        SettingsGestureRows(action: action, context: context, editor: editor, monitors: monitors)
                    }
                },
                extra: { group in if group == Self.macOS { macOSRows } },
                after: { group in
                    if group == Self.groups.first { SettingsCodeCount(settings: settings, paths: [["gestures"]]) }
                }
            )
        }
        .onChange(of: settings.gestures.export()) { refresh() }
        .onChange(of: settings.monitors.orientationOverrides) { refresh() }
        .onChange(of: monitors) { refresh() }
        .onAppear(perform: probe.refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            probe.refresh()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in
            monitors = Monitor.current()
        }
    }

    private func refresh() {
        editor.refresh(settings: settings, monitors: monitors)
    }

    @ViewBuilder private var macOSRows: some View {
        Text(
            probe.status == .enabled
                ? "Mission Control is on and may catch the same upward swipes. If both react, turn one of them off."
                : "If both react to the same fingers, turn one of them off."
        )
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        Button("Open Trackpad Settings…", action: probe.openTrackpadSettings)
    }
}

extension GestureAssignmentAction {
    var group: SettingsGroup {
        switch self {
        case .columns:
            SettingsGroup(
                title: title, icon: "rectangle.split.3x1", tint: .blue,
                keys: [.scrollStyle, .scrollSpeed, .wheelModifier, .wheelSpeed], otherAnchors: ["Scroll columns"]
            )
        case .workspaces:
            SettingsGroup(title: title, icon: "square.on.square", tint: .mint, keys: [.swipeSpeed, .swipeEnds])
        case .overview: SettingsGroup(title: title, icon: "square.grid.2x2", tint: .pink)
        case .move:
            SettingsGroup(
                title: title, icon: "arrow.up.and.down.and.arrow.left.and.right", tint: .purple, keys: [.moveSpeed]
            )
        case .resize:
            SettingsGroup(
                title: title, icon: "arrow.up.left.and.arrow.down.right", tint: .orange, keys: [.resizeSpeed]
            )
        }
    }

    var purpose: String {
        switch self {
        case .columns: "Swipe along your columns. This also enables scrolling them with a mouse wheel."
        case .workspaces: "Swipe to go to the next workspace on the display under the pointer."
        case .overview: "Swipe up to open Overview and down to close it. Past halfway is enough."
        case .move: "Point at a window and drag without clicking. The others make room."
        case .resize: "Point at a window and drag without clicking. The nearest edges follow."
        }
    }
}

private struct SettingsGestureRows: View {
    let action: GestureAssignmentAction
    let context: SettingsControlContext
    let editor: GestureAssignmentEditor
    let monitors: [Monitor]

    private var settings: SettingsStore {
        context.settings
    }

    var body: some View {
        let context = context.withUndoName(action.title)
        let gestures = settings.gestures.export()
        let field = context.everywhere(
            read: { settings.gestures.export() }, write: { _ = settings.updateGestureSettings($0, monitors: monitors) },
            field: .init(fields: [action.settingsFields.enabled, action.settingsFields.fingers])
        )
        SettingsControlRow(title: "Fingers", field: field, context: context) {
            HStack(spacing: 5) {
                ForEach(action.supportedFingerCounts, id: \.self) { fingers in
                    chip("\(fingers)", isSelected: action.fingerCount(in: gestures) == fingers) {
                        context.change(field) { submit(.fingers(fingers)) }
                    }
                }
                Toggle(action.title, isOn: Binding(
                    get: { action.isEnabled(in: gestures) },
                    set: { enabled in context.change(field) { submit(.enabled(enabled)) } }
                ))
                .settingsSwitch()
                .padding(.leading, 10)
            }
        }
        if let proposal = editor.proposal, proposal.edit.action == action { question(proposal, field, context) }
        if action.isEnabled(in: gestures), action.fingerCount(in: gestures) == 2 {
            SettingsCaption("Two fingers also scroll inside apps, so both may react.")
        }
        if action == .workspaces {
            let axisField = field.marked(field: .init(.gesturesWorkspaceSwipeAxis))
            SettingsControlRow(title: "Swipe", field: axisField, context: context) {
                HStack(spacing: 5) {
                    ForEach(WorkspaceSwipeAxis.allCases) { axis in
                        chip(
                            axis == .horizontal ? "Sideways" : "Up and down",
                            isSelected: settings.gestures.workspaceSwipeAxis == axis
                        ) { context.change(axisField) { submit(.workspaceAxis(axis)) } }
                    }
                }
            }
            if settings.gestures.workspaceSwipeAxisLockedToVertical {
                SettingsCaption(
                    "Columns use the same fingers, so this swipe goes the other way. Your choice counts once the fingers differ."
                )
            }
        }
    }

    private func chip(_ title: String, isSelected: Bool, choose: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy, choose) } label: { SettingsChip(title: title, isSelected: isSelected) }
            .buttonStyle(.plain)
    }

    private func submit(_ change: GestureAssignmentEdit.Change) {
        editor.submit(.init(action: action, change: change), settings: settings, monitors: monitors)
    }

    private func question(
        _ proposal: GestureAssignmentProposal, _ field: SettingsField<SettingsExport.Gestures>,
        _ context: SettingsControlContext
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(proposal.refreshed ? "Something changed meanwhile. Choose again." : "These fingers are taken.")
                .fontWeight(.semibold)
            if let conflict = proposal.conflict {
                Text(conflict.localizedDescription).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(proposal.resolutions) { resolution in
                VStack(alignment: .leading, spacing: 3) {
                    Button(resolution.title(for: proposal.edit)) {
                        withAnimation(.snappy) {
                            context.change(field) { editor.confirm(resolution, settings: settings, monitors: monitors) }
                        }
                    }
                    if resolution.disablesMouseWheelScrolling {
                        SettingsCaption("Also turns off scrolling columns with a mouse wheel.")
                    }
                }
            }
            Button("Leave it as it was") { withAnimation(.snappy) { editor.cancel() } }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.13), in: .rect(cornerRadius: 12))
    }
}

struct SettingsTrackpadPicture: View {
    let action: GestureAssignmentAction
    let fingers: Int
    let isUpright: Bool

    var body: some View {
        Canvas { context, size in
            let pad = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
            context.fill(Path(roundedRect: pad, cornerRadius: 22), with: .linearGradient(
                Gradient(colors: [.primary.opacity(0.13), .primary.opacity(0.06)]), startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height)
            ))
            context.stroke(Path(roundedRect: pad, cornerRadius: 22), with: .color(.primary.opacity(0.18)))
            let radius = size.width * 0.05
            let step = radius * 2.7
            let travel = action == .overview || isUpright
                ? CGSize(width: 0, height: -size.height * 0.24) : action == .move || action == .resize
                ? CGSize(width: size.width * 0.17, height: -size.height * 0.17) : CGSize(
                    width: size.width * 0.24,
                    height: 0
                )
            for index in 0 ..< fingers {
                let offset = CGFloat(index) - CGFloat(fingers - 1) / 2
                let start = CGPoint(
                    x: size.width / 2 + offset * step - travel.width / 2,
                    y: size.height / 2 + abs(offset) * radius * 0.7 - travel.height / 2
                )
                for trail in 0 ... 5 {
                    let share = CGFloat(trail) / 5
                    let center = CGPoint(x: start.x + travel.width * share, y: start.y + travel.height * share)
                    let circle = CGRect(
                        x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius
                    )
                    context.fill(
                        Path(ellipseIn: circle),
                        with: .color(.accentColor.opacity(trail == 5 ? 1 : 0.05 + share * 0.12))
                    )
                }
            }
        }
        .accessibilityHidden(true)
    }
}

extension GestureAssignmentAction {
    fileprivate var settingsFields: (enabled: SettingsFieldID, fingers: SettingsFieldID) {
        switch self {
        case .columns: (SettingsFieldID.gesturesScrollEnabled, SettingsFieldID.gesturesFingerCount)
        case .workspaces:
            (SettingsFieldID.gesturesWorkspaceSwipeEnabled, SettingsFieldID.gesturesWorkspaceSwipeFingerCount)
        case .overview:
            (SettingsFieldID.gesturesOverviewGestureEnabled, SettingsFieldID.gesturesOverviewGestureFingerCount)
        case .move: (SettingsFieldID.gesturesWindowMoveEnabled, SettingsFieldID.gesturesWindowMoveFingerCount)
        case .resize: (SettingsFieldID.gesturesWindowResizeEnabled, SettingsFieldID.gesturesWindowResizeFingerCount)
        }
    }
}
