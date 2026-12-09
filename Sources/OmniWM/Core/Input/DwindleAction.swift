// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
import OmniWMIPC

enum DwindleAction: Equatable, Hashable {
    case moveToRoot
    case toggleSplit
    case swapSplit
    case resizeAlongAxis(DwindleOrientation, Bool)
    case resizeFocusedWindow(Bool)
    case resizeInDirection(Direction)
    case preselect(Direction)
    case preselectClear
}

extension DwindleAction {
    func actionDisplayName() -> String {
        switch self {
        case .moveToRoot: "Move to Root"
        case .toggleSplit: "Toggle Split"
        case .swapSplit: "Swap Split"
        case .resizeAlongAxis(.horizontal, true): "Grow Horizontally"
        case .resizeAlongAxis(.horizontal, false): "Shrink Horizontally"
        case .resizeAlongAxis(.vertical, true): "Grow Vertically"
        case .resizeAlongAxis(.vertical, false): "Shrink Vertically"
        case .resizeFocusedWindow(true): "Grow Focused Window"
        case .resizeFocusedWindow(false): "Shrink Focused Window"
        case let .resizeInDirection(direction): Self.resizeDisplayName(toward: direction)
        case let .preselect(direction): Self.preselectDisplayName(toward: direction)
        case .preselectClear: "Clear Preselection"
        }
    }

    private static func resizeDisplayName(toward direction: Direction) -> String {
        switch direction {
        case .left: "Resize Left"
        case .right: "Resize Right"
        case .up: "Resize Up"
        case .down: "Resize Down"
        }
    }

    private static func preselectDisplayName(toward direction: Direction) -> String {
        switch direction {
        case .left: "Preselect Left"
        case .right: "Preselect Right"
        case .up: "Preselect Up"
        case .down: "Preselect Down"
        }
    }

    func ipcCommandName() -> IPCCommandName? {
        switch self {
        case .moveToRoot:
            .dwindle(.moveToRoot)
        case .toggleSplit:
            .dwindle(.toggleSplit)
        case .swapSplit:
            .dwindle(.swapSplit)
        case .resizeAlongAxis:
            .dwindle(.resize)
        case .resizeFocusedWindow:
            .dwindle(.resizeFocused)
        case .resizeInDirection:
            .dwindle(.resizeDirection)
        case .preselect:
            .dwindle(.preselect)
        case .preselectClear:
            .dwindle(.preselectClear)
        }
    }

    var compatibility: LayoutCompatibility {
        switch self {
        case .moveToRoot,
             .toggleSplit,
             .swapSplit,
             .resizeAlongAxis,
             .resizeFocusedWindow,
             .resizeInDirection,
             .preselect,
             .preselectClear:
            .dwindle
        }
    }
}
