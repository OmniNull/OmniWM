// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import OmniWMAutomation
import OmniWMIPC

extension ActionCatalog {
    static func appendPresentationBindings(_ specs: inout [ActionSpec]) {
        specs.append(contentsOf: [
            action(
                id: "openCommandPalette",
                command: .openCommandPalette,
                category: .focus,
                binding: KeyBinding(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)),
                keywords: ["palette", "search", "commands", "menu"]
            )
        ])
        specs.append(contentsOf: IPCCommandPaletteMode.allCases.map { $0.actionSpec() })
        specs.append(contentsOf: [
            action(
                id: "raiseAllFloatingWindows",
                command: .raiseAllFloatingWindows,
                category: .layout,
                binding: KeyBinding(keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(optionKey | shiftKey)),
                keywords: ["float", "floating", "raise"]
            ),
            toggleFloatingFocusActionSpec,
            action(
                id: "rescueOffscreenWindows",
                command: .rescueOffscreenWindows,
                category: .layout,
                binding: .unassigned,
                keywords: ["rescue", "offscreen", "off-screen"]
            ),
            IPCWindowStateCommand.toggleFloating.actionSpec(),
            IPCWindowStateCommand.close.actionSpec(),
            openMenuAnywhereActionSpec,
            openSettingsActionSpec,
            openCommunityActionSpec,
            openWelcomeActionSpec,
            setWindowMarkActionSpec,
            removeWindowMarkActionSpec,
            renameWorkspaceActionSpec,
            IPCPresentationCommand.workspaceBar.actionSpec(),
            IPCPresentationCommand.hiddenBar.actionSpec(),
            IPCPresentationCommand.quakeTerminal.actionSpec(),
            action(
                id: "toggleWorkspaceLayout",
                command: .workspace(.toggleLayout),
                category: .layout,
                binding: KeyBinding(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(optionKey | shiftKey)),
                keywords: ["layout", "niri", "dwindle"]
            ),
            IPCPresentationCommand.overview.actionSpec(),
            IPCPresentationCommand.systemStats.actionSpec()
        ])
    }

    private static var toggleFloatingFocusActionSpec: ActionSpec {
        action(
            id: "toggleFloatingFocus",
            command: .toggleFloatingFocus,
            category: .focus,
            binding: .unassigned,
            keywords: ["float", "floating", "tiled", "focus", "toggle"]
        )
    }

    private static var openMenuAnywhereActionSpec: ActionSpec {
        action(
            id: "openMenuAnywhere",
            command: .openMenuAnywhere,
            category: .focus,
            binding: KeyBinding(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(controlKey | optionKey)),
            keywords: ["menu", "anywhere"]
        )
    }

    static var openMenuAnywhereTitle: LocalizedStringResource {
        LocalizedStringResource(
            "command.menu.openAnywhere", defaultValue: "Open Menu Anywhere", table: "Commands", bundle: .omniWM
        )
    }

    static var renameWorkspaceTitle: LocalizedStringResource {
        LocalizedStringResource(
            "command.workspace.rename", defaultValue: "Rename Workspace", table: "Commands", bundle: .omniWM
        )
    }

    private static var renameWorkspaceActionSpec: ActionSpec {
        action(
            id: "renameWorkspace",
            command: .renameWorkspace,
            category: .workspace,
            binding: .unassigned,
            visibility: .unassignable,
            keywords: ["rename", "name", "label", "display name", "workspace"]
        )
    }

    static var openSettingsTitle: LocalizedStringResource {
        LocalizedStringResource(
            "command.settings.open", defaultValue: "Open Settings", table: "Commands", bundle: .omniWM
        )
    }

    static var openCommunityTitle: LocalizedStringResource {
        LocalizedStringResource(
            "command.community.open", defaultValue: "Open Community", table: "Commands", bundle: .omniWM
        )
    }

    static var openWelcomeTitle: LocalizedStringResource {
        LocalizedStringResource(
            "command.welcome.open", defaultValue: "Welcome to OmniWM", table: "Commands", bundle: .omniWM
        )
    }

    private static var openCommunityActionSpec: ActionSpec {
        action(
            id: "openCommunity", command: .openCommunity, category: .focus, binding: .unassigned,
            keywords: ["community", "store", "styles", "widgets", "packages"]
        )
    }

    private static var openWelcomeActionSpec: ActionSpec {
        action(
            id: "openWelcome", command: .openWelcome, category: .focus, binding: .unassigned,
            visibility: .unassignable, keywords: ["welcome", "setup", "preset", "guide", "tour"]
        )
    }

    private static var openSettingsActionSpec: ActionSpec {
        action(
            id: "openSettings",
            command: .openSettings,
            category: .focus,
            binding: .unassigned,
            keywords: ["settings", "preferences", "options"]
        )
    }

    private static var setWindowMarkActionSpec: ActionSpec {
        action(
            id: "setWindowMark",
            command: .windowMark(.set),
            category: .focus,
            binding: .unassigned,
            keywords: ["mark", "tag", "name", "focused window"]
        )
    }

    private static var removeWindowMarkActionSpec: ActionSpec {
        action(
            id: "removeWindowMark",
            command: .windowMark(.remove),
            category: .focus,
            binding: .unassigned,
            keywords: ["mark", "tag", "remove", "focused window"]
        )
    }
}
