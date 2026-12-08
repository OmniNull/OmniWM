// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
import OmniWMIPC

struct PhysicalHotkeyTrigger: Equatable, Hashable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32
    let isRepeat: Bool
}

struct HotkeyInvocation: Equatable, Sendable {
    let command: HotkeyCommand
    let trigger: PhysicalHotkeyTrigger?

    init(command: HotkeyCommand, trigger: PhysicalHotkeyTrigger? = nil) {
        self.command = command
        self.trigger = trigger
    }
}

enum LayoutCompatibility: String {
    case shared = "Shared"
    case niri = "Niri"
    case dwindle = "Dwindle"

    var localizedDisplayName: String {
        Self.localizedNames[self] ?? rawValue
    }

    private static let localizedNames: [LayoutCompatibility: String] = [
        .shared: String(localized: LocalizedStringResource(
            "command.scope.shared", defaultValue: "Shared", table: "Commands", bundle: .omniWM
        )),
        .niri: String(localized: LocalizedStringResource(
            "command.scope.niri", defaultValue: "Niri", table: "Commands", bundle: .omniWM
        )),
        .dwindle: String(localized: LocalizedStringResource(
            "command.scope.dwindle", defaultValue: "Dwindle", table: "Commands", bundle: .omniWM
        ))
    ]
}

enum WindowMarkHotkeyAction: Equatable, Hashable {
    case set
    case remove
}

enum HotkeyCommand: Equatable, Hashable {
    case focus(Direction)
    case move(Direction)
    case monitorFocus(IPCMonitorFocusCommand)
    case fullscreen(IPCFullscreenCommand)
    case moveColumn(Direction)

    case openCommandPalette
    case openCommandPaletteMode(IPCCommandPaletteMode)
    case paletteShortcut(PaletteShortcut)
    case overviewShortcut(OverviewShortcut)
    case windowSwitcher(direction: IPCWindowSwitcherDirection, scope: WindowSwitcherScope?)

    case raiseAllFloatingWindows
    case toggleFloatingFocus
    case rescueOffscreenWindows
    case windowState(IPCWindowStateCommand)

    case openMenuAnywhere
    case openSettings
    case openCommunity
    case openWelcome
    case windowMark(WindowMarkHotkeyAction)
    case renameWorkspace

    case presentation(IPCPresentationCommand)
    case media(IPCMediaCommand)
    case keyboardMode(IPCKeyboardModeCommand)
    case shellToggle(String)
    case shellAppOpen(String)
    case shellAppNewWindow(String)
    case openApp(String)
    case focusNavigation(FocusNavigationAction)
    case windowMovement(WindowMovementAction)
    case column(ColumnAction)
    case workspace(WorkspaceAction)
    case sizing(SizingAction)
    case dwindle(DwindleAction)
    case scratchpad(ScratchpadAction)
    case configFunction(Int)
    case namedKeyMode(Int)
    case runProgram([String])
    case showNotice(String)

    var isPresentationLocal: Bool {
        switch self {
        case .paletteShortcut,
             .overviewShortcut: true
        default: false
        }
    }

    var displayName: String {
        ActionCatalog.title(for: self) ?? String(describing: self)
    }

    var localizedDisplayName: String {
        ActionCatalog.localizedTitle(for: self) ?? displayName
    }

    var layoutCompatibility: LayoutCompatibility {
        switch self {
        case .configFunction,
             .namedKeyMode,
             .runProgram,
             .showNotice: .shared
        case let .sizing(action): action.compatibility
        case let .workspace(action): action.compatibility
        default: ActionCatalog.layoutCompatibility(for: self) ?? .shared
        }
    }

    var repeatsInPrefix: Bool {
        switch self {
        case .move,
             .moveColumn,
             .windowMovement(.down),
             .windowMovement(.up),
             .windowMovement(.downOrToWorkspaceDown),
             .windowMovement(.upOrToWorkspaceUp),
             .sizing(.resizeContainerPrimarySpan),
             .sizing(.resizeWindowPrimarySpan),
             .sizing(.resizeWindowSecondarySpan),
             .dwindle(.resizeAlongAxis),
             .dwindle(.resizeFocusedWindow),
             .dwindle(.resizeInDirection):
            true
        default:
            false
        }
    }
}
