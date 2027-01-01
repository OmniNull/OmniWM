// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourControls: View {
    let control: TourLesson.Control
    let tour: TourModel
    let open: (TourTarget) -> Void

    private var context: SettingsControlContext {
        SettingsControlContext(settings: tour.controller.settings, controller: tour.controller, undo: tour.undo)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            switch control {
            case let .open(title, target):
                Button(title) { open(target) }.buttonBorderShape(.capsule).controlSize(.large)
            case let .settings(key):
                SettingsControlView(key: key, context: context)
                changes
            case .switcher:
                SettingsControlView(key: .switcherOn, context: context)
                let switcher = tour.controller.settings.windowSwitcher
                if !switcher.enabled, switcher.commandTab != .disabled {
                    Text("Turned on, it also takes over Command+Tab.").font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                looks
                changes
            case .tiles:
                TourTiles(context: context)
                changes
            case .workspace:
                TourWorkspace(editor: SettingsWorkspaceEditor(context: context))
                changes
            }
        }
        .environment(\.settingsIsBrief, true)
    }

    @ViewBuilder private var looks: some View {
        if case let .choice(field, _) = context.value(of: .switcherLook) {
            HStack {
                Text("Look")
                Spacer(minLength: 12)
                SettingsChipsControl(
                    field: field, context: context.control(.switcherLook),
                    choices: WindowSwitcherLook.allCases.enumerated().map {
                        SettingsChoice(value: $0.offset, label: $0.element.label)
                    }
                )
            }
        }
    }

    private var changes: some View {
        HStack(spacing: 10) {
            Text("Changes here apply to your Mac.").foregroundStyle(.secondary)
            if tour.undo.name != nil { Button("Undo", action: tour.undo.undo).buttonStyle(.link) }
        }
        .font(.system(size: 11.5))
    }
}

private struct TourWorkspace: View {
    let editor: SettingsWorkspaceEditor

    private var controller: WMController {
        editor.context.controller
    }

    private var workspace: WorkspaceConfiguration? {
        let current = controller.activeWorkspace()?.name
        return editor.workspaces.first { $0.name == current } ?? editor.workspaces.first
    }

    var body: some View {
        if let workspace {
            let displays = SettingsDisplays(
                monitors: controller.workspaceManager.monitors, settings: editor.context.settings
            )
            HStack {
                Text("Name of workspace \(workspace.name)")
                Spacer(minLength: 12)
                SettingsWorkspaceNameField(workspace: workspace, editor: editor, width: 160)
            }
            .id(workspace.id)
            HStack {
                Text("Layout")
                Spacer(minLength: 12)
                SettingsChipsControl(
                    field: editor.layout(of: workspace), context: editor.context.withUndoName("Layout"),
                    choices: [
                        SettingsChoice(value: .defaultLayout, label: "As usual"),
                        SettingsChoice(value: .niri, label: "Columns"), SettingsChoice(value: .dwindle, label: "Splits")
                    ]
                )
            }
            if displays.managed.count > 1 {
                HStack {
                    Text("Home display")
                    Spacer(minLength: 12)
                    SettingsWorkspaceHomeMenu(workspace: workspace, editor: editor, displays: displays)
                }
            }
        }
    }
}

private struct TourTiles: View {
    let context: SettingsControlContext

    var body: some View {
        let menu = context.settings.statusMenu
        let field = context.everywhere(menu, \.tiles, field: .init(.statusMenuTiles))
        let available = StatusMenuTile.all.filter {
            menu.isControlVisible($0.rawValue)
                && ($0 != .control(.hiddenBarEnabled) || context.controller.isHiddenBarHidingAvailable)
        }
        SettingsFlow(spacing: 5, alignment: .leading) {
            ForEach(available, id: \.self) { tile in
                let isShown = field.value.contains(tile.rawValue)
                Button {
                    context.withUndoName("Tiles").commit(
                        isShown ? field.value.filter { $0 != tile.rawValue } : field.value + [tile.rawValue], to: field
                    )
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isShown ? "checkmark" : "plus").font(.system(size: 8.5, weight: .bold))
                        Text(tile.label).font(.system(size: 11, weight: .medium)).fixedSize()
                    }
                    .padding(.horizontal, 8).frame(height: 23)
                    .foregroundStyle(isShown ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .background(isShown ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.08)), in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
