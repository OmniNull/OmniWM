// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
import OmniWMIPC

enum WorkspaceAction: Equatable, Hashable {
    case moveTo(Int)
    case moveToOnMonitor(Int, Direction)
    case moveUp
    case moveDown
    case moveToMonitor(Direction)
    case switchTo(Int)
    case switchAnywhere(Int)
    case switchSlot(Int)
    case moveToSlot(Int)
    case next
    case previous
    case moveWorkspaceToMonitor(Direction)
    case swapWithMonitor(Direction)
    case backAndForth
    case toggleLayout
    case setLayout(LayoutType)
}

extension WorkspaceAction {
    func actionDisplayName() -> String {
        switch self {
        case let .moveTo(idx): "Move Focused Window to Workspace \(idx + 1)"
        case let .moveToOnMonitor(index, direction): Self.moveToMonitorTitle(direction, workspaceIndex: index)
        case .moveUp: "Move Focused Window to Workspace Up"
        case .moveDown: "Move Focused Window to Workspace Down"
        case let .switchTo(idx): "Switch to Workspace \(idx + 1)"
        case let .switchAnywhere(index): "Focus Workspace \(index + 1) Across Monitors"
        case let .switchSlot(slot): "Switch to Workspace Slot \(slot)"
        case let .moveToSlot(slot): "Move Focused Window to Workspace Slot \(slot)"
        case .next: "Switch to Next Workspace"
        case .previous: "Switch to Previous Workspace"
        case let .moveToMonitor(direction): Self.moveToMonitorTitle(direction)
        case let .moveWorkspaceToMonitor(direction): Self.moveWorkspaceToMonitorTitle(direction)
        case let .swapWithMonitor(direction): Self.swapWithMonitorTitle(direction)
        case .backAndForth: "Switch to Last Active Workspace"
        case let .setLayout(layout): Self.layoutTitle(layout)
        case .toggleLayout: Self.layoutTitle(nil)
        }
    }

    private static func layoutTitle(_ layout: LayoutType?) -> String {
        if let layout {
            return "Set Workspace Layout to \(layout.displayName)"
        }
        return "Toggle Workspace Layout"
    }

    private static func moveToMonitorTitle(
        _ direction: Direction,
        workspaceIndex: Int? = nil
    ) -> String {
        if let workspaceIndex {
            return switch direction {
            case .left: "Move Focused Window to Workspace \(workspaceIndex + 1) on the Monitor to the Left"
            case .right: "Move Focused Window to Workspace \(workspaceIndex + 1) on the Monitor to the Right"
            case .up: "Move Focused Window to Workspace \(workspaceIndex + 1) on the Monitor Above"
            case .down: "Move Focused Window to Workspace \(workspaceIndex + 1) on the Monitor Below"
            }
        }
        return switch direction {
        case .left: "Move Focused Window to Monitor on Left"
        case .right: "Move Focused Window to Monitor on Right"
        case .up: "Move Focused Window to Monitor Above"
        case .down: "Move Focused Window to Monitor Below"
        }
    }

    private static func moveWorkspaceToMonitorTitle(_ direction: Direction) -> String {
        switch direction {
        case .left: "Move Workspace to Monitor on Left"
        case .right: "Move Workspace to Monitor on Right"
        case .up: "Move Workspace to Monitor Above"
        case .down: "Move Workspace to Monitor Below"
        }
    }

    private static func swapWithMonitorTitle(_ direction: Direction) -> String {
        switch direction {
        case .left: "Swap Workspace with Monitor on Left"
        case .right: "Swap Workspace with Monitor on Right"
        case .up: "Swap Workspace with Monitor Above"
        case .down: "Swap Workspace with Monitor Below"
        }
    }

    func ipcCommandName() -> IPCCommandName? {
        switch self {
        case .switchTo:
            .workspace(.switchTo)
        case .switchAnywhere:
            .workspace(.switchAnywhere)
        case .switchSlot:
            .workspace(.switchSlot)
        case .moveToSlot:
            .workspace(.moveToSlot)
        case .next:
            .workspace(.next)
        case .previous:
            .workspace(.previous)
        case .backAndForth:
            .workspace(.backAndForth)
        case .moveTo:
            .workspace(.moveTo)
        case .moveToOnMonitor:
            .workspace(.moveToOnMonitor)
        case .moveUp:
            .workspace(.moveUp)
        case .moveDown:
            .workspace(.moveDown)
        case .moveToMonitor:
            .workspace(.moveToMonitor)
        case .moveWorkspaceToMonitor:
            nil
        case .swapWithMonitor:
            .swapWorkspaceWithMonitor
        case .setLayout:
            .workspaceLayout(.set)
        case .toggleLayout:
            .workspaceLayout(.toggle)
        }
    }

    var compatibility: LayoutCompatibility {
        .shared
    }
}
