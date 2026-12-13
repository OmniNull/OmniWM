// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
import OmniWMIPC

enum ColumnAction: Equatable, Hashable {
    case moveToFirst
    case moveToLast
    case moveToIndex(Int)
    case moveToWorkspace(Int)
    case moveToWorkspaceUp
    case moveToWorkspaceDown
    case toggleTabbed
}

extension ColumnAction {
    func actionDisplayName() -> String {
        switch self {
        case let .moveToWorkspace(idx): "Move Focused Column to Workspace \(idx + 1)"
        case .moveToWorkspaceUp: "Move Focused Column to Workspace Up"
        case .moveToWorkspaceDown: "Move Focused Column to Workspace Down"
        case .moveToFirst: "Move Focused Column to First Position"
        case .moveToLast: "Move Focused Column to Last Position"
        case let .moveToIndex(idx): "Move Focused Column to Position \(idx)"
        case .toggleTabbed: "Toggle Tabbed Mode for Focused Column"
        }
    }

    func ipcCommandName() -> IPCCommandName? {
        switch self {
        case .moveToFirst:
            .column(.moveToFirst)
        case .moveToLast:
            .column(.moveToLast)
        case .moveToIndex:
            .column(.moveToIndex)
        case .moveToWorkspace:
            .column(.moveToWorkspace)
        case .moveToWorkspaceUp:
            .column(.moveToWorkspaceUp)
        case .moveToWorkspaceDown:
            .column(.moveToWorkspaceDown)
        case .toggleTabbed:
            .column(.toggleTabbed)
        }
    }

    var compatibility: LayoutCompatibility {
        switch self {
        case .moveToFirst,
             .moveToLast,
             .moveToIndex,
             .moveToWorkspace,
             .moveToWorkspaceUp,
             .moveToWorkspaceDown,
             .toggleTabbed:
            .niri
        }
    }
}
