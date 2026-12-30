// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum WorkspaceBarMenuAction: Equatable {
    case focusWorkspace(WorkspaceDescriptor.ID)
    case moveFocusedWindow(toWorkspace: WorkspaceDescriptor.ID)
    case moveAllWindows(from: WorkspaceDescriptor.ID, to: WorkspaceDescriptor.ID)
    case renameWorkspace(WorkspaceDescriptor.ID)
    case setLayout(WorkspaceDescriptor.ID, LayoutType)
    case moveWorkspaceToMonitor(WorkspaceDescriptor.ID, Monitor.ID)
    case moveWindowsToWorkspace([WindowToken], WorkspaceDescriptor.ID)
    case moveWindowsToMonitor([WindowToken], Monitor.ID)
    case toggleFloating(WindowToken)
    case summonRight(WindowToken)
    case windowMark(WindowToken, WindowMarkHotkeyAction)
    case assignToScratchpad(WindowToken, ScratchpadIndex)
    case createAppRule(WindowToken)
    case closeWindow(WindowToken)
    case toggleScratchpad(ScratchpadIndex)
    case focusScratchpadWindow(WindowToken, ScratchpadIndex)
    case unassignScratchpadWindows([WindowToken])
    case editShellWidget(String, ShellWidgetEdit)
    case editBar(BarEditor.Page, BarPlace?)
    case openBarWidgetSettings
    case openNetworkPermissions(String)
}

enum ShellWidgetEdit: Equatable {
    case earlier
    case later
    case lane(ShellLane)
    case remove
    case source(URL)
}

indirect enum WorkspaceBarMenuItem: Equatable {
    case action(String, WorkspaceBarMenuAction, isEnabled: Bool = true, isChecked: Bool = false, icon: String? = nil)
    case submenu(String, [WorkspaceBarMenuItem], isEnabled: Bool = true, icon: String? = nil)
    case header(String)
    case separator
}

struct WorkspaceBarMenuFacts: Equatable {
    struct Workspace: Equatable {
        let id: WorkspaceDescriptor.ID
        let name: String
    }

    struct Display: Equatable {
        let id: Monitor.ID
        let name: String
        let workspaces: [Workspace]
    }

    struct ScratchpadSlot: Equatable {
        let index: ScratchpadIndex
        let name: String
    }

    let displays: [Display]
    let focusedWindowWorkspaceId: WorkspaceDescriptor.ID?
    let scratchpadSlots: [ScratchpadSlot]
}

struct WorkspaceBarWorkspaceMenuTarget: Equatable {
    let id: WorkspaceDescriptor.ID
    let monitorId: Monitor.ID
    let isConfigured: Bool
    let hasWindows: Bool
    let layout: ActiveLayoutKind
}

struct WorkspaceBarWindowMenuTarget: Equatable {
    let token: WindowToken
    let title: String
    let workspaceId: WorkspaceDescriptor.ID
    let monitorId: Monitor.ID
    let isFloating: Bool
    let canMove: Bool
    let canSummon: Bool
    let canMark: Bool
    let hasMarks: Bool
}

struct WorkspaceBarScratchpadMenuTarget: Equatable {
    struct Member: Equatable {
        let token: WindowToken
        let title: String
        let canUnassign: Bool
    }

    let index: ScratchpadIndex
    let isVisible: Bool
    let members: [Member]
}

enum WorkspaceBarMenuBuilder {
    static func scratchpadMenu(for target: WorkspaceBarScratchpadMenuTarget) -> [WorkspaceBarMenuItem] {
        let toggle = WorkspaceBarMenuItem.action(
            target.isVisible ? "Hide Scratchpad" : "Show Scratchpad",
            .toggleScratchpad(target.index)
        )
        guard target.members.count > 1 else {
            return [toggle] + (target.members.first.map { memberItems(for: $0, index: target.index) } ?? [])
        }
        let unassignable = target.members.filter(\.canUnassign).map(\.token)
        return [toggle, .separator]
            + target.members.map { .submenu($0.title, memberItems(for: $0, index: target.index)) }
            + [
                .separator,
                .action(
                    "Unassign All",
                    .unassignScratchpadWindows(unassignable),
                    isEnabled: !unassignable.isEmpty
                )
            ]
    }

    private static func memberItems(
        for member: WorkspaceBarScratchpadMenuTarget.Member,
        index: ScratchpadIndex
    ) -> [WorkspaceBarMenuItem] {
        [
            .action("Focus Window", .focusScratchpadWindow(member.token, index)),
            .separator,
            .action(
                "Unassign from Scratchpad",
                .unassignScratchpadWindows([member.token]),
                isEnabled: member.canUnassign
            )
        ]
    }

    static func workspaceMenu(
        for target: WorkspaceBarWorkspaceMenuTarget,
        facts: WorkspaceBarMenuFacts
    ) -> [WorkspaceBarMenuItem] {
        let canMoveFocusedWindow = facts.focusedWindowWorkspaceId.map { $0 != target.id } ?? false
        let otherDisplays = facts.displays.filter { $0.id != target.monitorId }
        let destinations = target.hasWindows ? workspaceTargetItems(excluding: target.id, facts: facts) {
            .moveAllWindows(from: target.id, to: $0)
        } : []
        return [
            .action("Focus Workspace", .focusWorkspace(target.id)),
            .action(
                "Move Focused Window Here",
                .moveFocusedWindow(toWorkspace: target.id),
                isEnabled: canMoveFocusedWindow
            ),
            .submenu(
                "Move All Windows to Workspace", destinations,
                isEnabled: !destinations.isEmpty
            ),
            .separator,
            .action(
                target.isConfigured
                    ? "Rename…"
                    : "Rename… (configured workspaces only)",
                .renameWorkspace(target.id),
                isEnabled: target.isConfigured
            ),
            .submenu(
                target.isConfigured
                    ? "Layout"
                    : "Layout (configured workspaces only)",
                layoutItems(for: target),
                isEnabled: target.isConfigured
            ),
            .submenu(
                "Move Workspace to Monitor",
                otherDisplays.map { .action($0.name, .moveWorkspaceToMonitor(target.id, $0.id)) },
                isEnabled: !otherDisplays.isEmpty
            )
        ]
    }

    static func windowMenu(
        for windows: [WorkspaceBarWindowMenuTarget],
        facts: WorkspaceBarMenuFacts
    ) -> [WorkspaceBarMenuItem] {
        guard let first = windows.first else { return [] }
        guard windows.count > 1 else { return singleWindowItems(for: first, facts: facts) }
        let movable = windows.filter(\.canMove).map(\.token)
        var items = moveItems(
            tokens: movable,
            sourceWorkspaceId: first.workspaceId,
            facts: facts,
            workspaceTitle: "Move All to Workspace",
            monitorTitle: "Move All to Monitor"
        )
        items.append(.separator)
        items += windows.map { window in
            .submenu(window.title, singleWindowItems(for: window, facts: facts))
        }
        return items
    }

    private static func singleWindowItems(
        for window: WorkspaceBarWindowMenuTarget,
        facts: WorkspaceBarMenuFacts
    ) -> [WorkspaceBarMenuItem] {
        var items = moveItems(
            tokens: window.canMove ? [window.token] : [],
            sourceWorkspaceId: window.workspaceId,
            facts: facts,
            workspaceTitle: "Move to Workspace",
            monitorTitle: "Move to Monitor"
        )
        items += [
            .separator,
            .action(
                window.isFloating ? "Tile Window" : "Float Window",
                .toggleFloating(window.token),
                isEnabled: window.canMove
            ),
            .action(
                "Summon to the Right",
                .summonRight(window.token),
                isEnabled: window.canSummon
            ),
            .submenu(
                "Assign to Scratchpad",
                facts.scratchpadSlots.map { .action($0.name, .assignToScratchpad(window.token, $0.index)) },
                isEnabled: window.canMove
            ),
            .action("Create App Rule…", .createAppRule(window.token)),
            .separator,
            .action(
                "Mark Window…",
                .windowMark(window.token, .set),
                isEnabled: window.canMark
            ),
            .action(
                "Remove Mark…",
                .windowMark(window.token, .remove),
                isEnabled: window.canMark && window.hasMarks
            ),
            .separator,
            .action("Close Window", .closeWindow(window.token))
        ]
        return items
    }

    private static func moveItems(
        tokens: [WindowToken],
        sourceWorkspaceId: WorkspaceDescriptor.ID,
        facts: WorkspaceBarMenuFacts,
        workspaceTitle: String,
        monitorTitle: String
    ) -> [WorkspaceBarMenuItem] {
        let workspaceTargets = workspaceTargetItems(excluding: sourceWorkspaceId, facts: facts) {
            .moveWindowsToWorkspace(tokens, $0)
        }
        let monitorTargets = facts.displays.filter { display in
            !display.workspaces.contains { $0.id == sourceWorkspaceId }
        }
        return [
            .submenu(
                workspaceTitle,
                workspaceTargets,
                isEnabled: !tokens.isEmpty && !workspaceTargets.isEmpty
            ),
            .submenu(
                monitorTitle,
                monitorTargets.map { .action($0.name, .moveWindowsToMonitor(tokens, $0.id)) },
                isEnabled: !tokens.isEmpty && !monitorTargets.isEmpty
            )
        ]
    }

    private static func workspaceTargetItems(
        excluding sourceWorkspaceId: WorkspaceDescriptor.ID,
        facts: WorkspaceBarMenuFacts,
        action: (WorkspaceDescriptor.ID) -> WorkspaceBarMenuAction
    ) -> [WorkspaceBarMenuItem] {
        let sections = facts.displays.compactMap { display -> (String, [WorkspaceBarMenuItem])? in
            let items = display.workspaces
                .filter { $0.id != sourceWorkspaceId }
                .map { WorkspaceBarMenuItem.action($0.name, action($0.id)) }
            return items.isEmpty ? nil : (display.name, items)
        }
        guard facts.displays.count > 1 else { return sections.flatMap(\.1) }
        return sections.flatMap { [.header($0.0)] + $0.1 }
    }

    private static func layoutItems(for target: WorkspaceBarWorkspaceMenuTarget) -> [WorkspaceBarMenuItem] {
        [(LayoutType.niri, ActiveLayoutKind.niri), (.dwindle, .dwindle)].map { layout, kind in
            .action(
                layout.localizedDisplayName,
                .setLayout(target.id, layout),
                isChecked: target.layout == kind
            )
        }
    }
}
