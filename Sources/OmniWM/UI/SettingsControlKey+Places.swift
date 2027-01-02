// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension SettingsControlKey {
    static let places: [Self: Info] = [
        .workspaceLayout: Info(
            title: "Usual layout", short: "Usual workspace layout", icon: "rectangle.split.2x1", undo: "Usual Layout",
            anchors: ["Layout Algorithm", "Default Layout"], words: ["niri", "dwindle", "columns", "splits"],
            section: .workspaces, tint: .mint
        ),
        .workspaceWrap: Info(
            title: "After the last one comes the first", short: "Workspaces go around",
            icon: "arrow.triangle.2.circlepath",
            undo: "Switching", anchors: ["Wrap Around"], section: .workspaces, tint: .mint
        ),
        .workspaceBack: Info(
            title: "The same shortcut again goes back", short: "Same shortcut goes back", icon: "arrow.uturn.backward",
            undo: "Switching", anchors: ["Go Back When Switching to the Current Workspace"],
            caption: "To the workspace you were on before.", section: .workspaces, tint: .mint
        ),
        .restoreWindows: Info(
            title: "Reopened apps get their place back", short: "Reopened apps return",
            icon: "clock.arrow.circlepath", undo: "Reopened Apps", anchors: ["Restore Windows of Reopened Apps"],
            words: ["restore"],
            caption: "Within two minutes, windows return to their workspace and width, even if a rule says otherwise.",
            section: .workspaces, tint: .blue
        ),
        .scratchpadHide: Info(
            title: "Put scratchpads away when you go elsewhere", short: "Scratchpads hide", icon: "tray",
            undo: "Scratchpads", anchors: ["Hide Scratchpad When I Focus Another Window"],
            caption: "Hovering, scrolling and switching workspaces leave them open.", section: .workspaces,
            tint: .orange
        ),
        .scratchpadBlur: Info(
            title: "Blur what’s behind an open scratchpad", short: "Scratchpad blur", icon: "drop.halffull",
            undo: "Scratchpads", anchors: ["Scratchpad Backdrop"], words: ["backdrop", "dim", "special workspace"],
            caption: "Click the blurred area to put the scratchpad away.", section: .workspaces, tint: .orange
        ),
        .arrangeDisplays: Info(
            title: "Keep hidden windows out of sight", short: "Arrange displays", icon: "display.2",
            undo: "Arrangement", anchors: ["Arrange Displays Automatically"], words: ["corner", "park"],
            caption: "macOS shows a strip of a hidden window on the display next to it. While OmniWM runs, your displays touch only at a corner. Everything still follows your desk, and macOS puts them back when OmniWM quits.",
            section: .monitors, tint: .blue
        ),
        .focusAcross: Info(
            title: "At the edge, focus moves to the next display", short: "Focus crosses displays",
            icon: "arrow.right.square",
            undo: "Displays", anchors: ["Focus Across Monitor at Edge", "Cross-Monitor Behavior"],
            section: .monitors, tint: .purple
        ),
        .moveAcross: Info(
            title: "At the edge, windows move to the next display", short: "Windows cross displays",
            icon: "macwindow.and.cursorarrow", undo: "Displays", anchors: ["Move Window Across Monitor at Edge"],
            section: .monitors, tint: .purple
        ),
        .followWindow: Info(
            title: "Follow a window you send to another workspace", short: "Follow sent windows", icon: "figure.walk",
            undo: "Displays", anchors: ["Follow Window to Monitor"],
            caption: "On any display. You always follow a window that moves at the edge.", section: .monitors,
            tint: .purple
        ),
        .mouseWarp: Info(
            title: "The pointer crosses like on your desk", short: "Mouse Warp",
            icon: "cursorarrow.and.square.on.square.dashed",
            undo: "Mouse Warp", anchors: ["Mouse Warp"], caption: "Always on while OmniWM arranges your displays.",
            section: .monitors, tint: .orange
        ),
        .lineUp: Info(
            title: "Displays line up", short: "Line up displays", icon: "align.vertical.center", undo: "Mouse Warp",
            anchors: ["Line Up Displays"], section: .monitors, tint: .orange
        ),
        .warpMargin: Info(
            title: "Crosses this close to the edge", short: "Mouse Warp margin", icon: "arrow.right.to.line",
            undo: "Mouse Warp",
            anchors: ["Mouse Warp Margin"], section: .monitors, tint: .orange
        ),
        .constrainPointer: Info(
            title: "Only along your own map", short: "Keep pointer on the map", icon: "square.dashed",
            undo: "Mouse Warp",
            anchors: ["Constrain Cursor to Arrangement"], section: .monitors, tint: .orange
        ),
        .customMap: Info(
            title: "Use your own map", short: "Your own display map", icon: "map", undo: "Map",
            anchors: ["Custom Map", "Use a Custom Map"],
            caption: "For directions that differ from your desk. OmniWM keeps one map for each set of connected displays.",
            section: .monitors, tint: .pink
        )
    ]
}

extension SettingsControlContext {
    private func crossing(_ key: SettingsControlKey) -> SettingsControlValue {
        let pointer = settings.pointer
        return switch key {
        case .mouseWarp:
            .toggle(everywhere(
                read: { settings.warpsPointer }, write: { pointer.enabled = $0 }, field: .init(.mouseWarpEnabled)
            ))
        case .lineUp:
            .choices(
                everywhere(pointer, \.crossingAlignment, field: .init(.mouseWarpCrossingAlignment)),
                MouseWarpAlignment.allCases
            ) { $0.label }
        case .warpMargin:
            .number(
                everywhere(pointer, \.margin, field: .init(.mouseWarpMargin)).number(),
                SettingsNumberRange(range: 1 ... 10, unit: "px"), isActive: true
            )
        case .constrainPointer:
            .toggle(everywhere(
                pointer, \.constrainToArrangement, field: .init(.mouseWarpConstrainToArrangement)
            ))
        default: .nothing
        }
    }

    func places(_ key: SettingsControlKey) -> SettingsControlValue {
        let workspaces = settings.workspaces
        let focus = settings.focus
        return switch key {
        case .workspaceLayout:
            .choices(everywhere(workspaces, \.defaultLayoutType, field: .init(.generalDefaultLayoutType)) {
                controller.updateWorkspaceConfig()
            }, [LayoutType.niri, .dwindle]) { $0 == .dwindle ? "Splits" : "Scrolling columns" }
        case .workspaceWrap:
            .toggle(everywhere(workspaces, \.switchWrapAround, field: .init(.generalWorkspaceSwitchWrapAround)))
        case .workspaceBack:
            .toggle(everywhere(workspaces, \.autoBackAndForth, field: .init(.generalWorkspaceAutoBackAndForth)))
        case .restoreWindows:
            .toggle(everywhere(
                workspaces, \.restoreReopenedAppWindows, field: .init(.generalRestoreReopenedAppWindows)
            ))
        case .scratchpadHide:
            .toggle(everywhere(settings, \.scratchpadAutoHide, field: .init(.scratchpadsAutoHide)))
        case .scratchpadBlur:
            .toggle(everywhere(
                settings, \.scratchpadBackdrop.enabled, field: .init(.scratchpadsBackdropEnabled)
            ) { controller.surfaceReconciler.noteWorldChanged() })
        case .arrangeDisplays:
            .toggle(everywhere(
                settings.monitors, \.arrangesAutomatically, field: .init(.monitorsArrangeAutomatically)
            ))
        case .focusAcross:
            .toggle(everywhere(focus, \.crossesMonitorAtEdge, field: .init(.focusCrossesMonitorAtEdge)))
        case .moveAcross:
            .toggle(everywhere(focus, \.moveCrossesMonitorAtEdge, field: .init(.focusMoveCrossesMonitorAtEdge)))
        case .followWindow:
            .toggle(everywhere(focus, \.followsWindowToMonitor, field: .init(.focusFollowsWindowToMonitor)))
        case .mouseWarp,
             .lineUp,
             .warpMargin,
             .constrainPointer: crossing(key)
        case .customMap:
            .toggle(customMap { Monitor.sortedByPosition(Monitor.current()) })
        default: .nothing
        }
    }

    func customMap(connected: @escaping () -> [Monitor]) -> SettingsField<Bool> {
        let displays = settings.monitors
        let routing = everywhere(
            read: { displays.export() },
            write: { value in
                settings.edit {
                    displays.routingMode = value.mode
                    if displays.arrangements != value.arrangements { displays.arrangements = value.arrangements }
                }
            },
            field: .init(.routingMode)
        )
        return routing.map(get: { $0.mode == .custom }, set: { value, enabled in
            value.mode = enabled ? .custom : .macOS
            guard enabled else { return }
            let managed = displays.managedDisplays(in: connected())
            guard MonitorSettingsTabModel.shouldSeedRouting(arrangements: value.arrangements, monitors: managed)
            else { return }
            MonitorRouting.store(MonitorRouting.seedLayout(from: managed), for: managed, in: &value.arrangements)
        })
    }
}

extension MouseWarpAlignment {
    var label: String {
        switch self {
        case .proportional: "proportionally"
        case .start: "at the top or left"
        case .center: "in the middle"
        case .end: "at the bottom or right"
        }
    }
}
