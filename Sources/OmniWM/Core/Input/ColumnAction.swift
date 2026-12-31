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
        case let .moveToWorkspace(idx): "Move Column or Row to Workspace \(idx + 1)"
        case .moveToWorkspaceUp: "Move Column or Row to Workspace Up"
        case .moveToWorkspaceDown: "Move Column or Row to Workspace Down"
        case .moveToFirst: "Move Column or Row to First Position"
        case .moveToLast: "Move Column or Row to Last Position"
        case let .moveToIndex(idx): "Move Column or Row to Position \(idx)"
        case .toggleTabbed: "Switch Between Stack and Tabs"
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
