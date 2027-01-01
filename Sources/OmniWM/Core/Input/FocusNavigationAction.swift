// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
import OmniWMIPC

enum FocusNavigationAction: Equatable, Hashable {
    case previous
    case downOrLeft
    case upOrRight
    case windowInColumn(Int)
    case windowTop
    case windowBottom
    case windowDownOrTop
    case windowUpOrBottom
    case windowOrWorkspaceDown
    case windowOrWorkspaceUp
    case columnFirst
    case columnLast
    case column(Int)
    case alignColumn(ColumnAlignment)
    case centerVisibleColumns
}

extension FocusNavigationAction {
    func actionDisplayName() -> String {
        switch self {
        case .previous: "Focus Previously Focused Window"
        case .downOrLeft: "Focus Down or Left"
        case .upOrRight: "Focus Up or Right"
        case .columnFirst: "Focus First Column or Row"
        case .columnLast: "Focus Last Column or Row"
        case let .column(idx): "Focus Column or Row \(idx + 1)"
        case .alignColumn(.left): "Align Left or Bottom"
        case .alignColumn(.center): "Center Column or Row"
        case .alignColumn(.right): "Align Right or Top"
        case .centerVisibleColumns: "Center Visible Columns or Rows"
        case .windowInColumn,
             .windowTop,
             .windowBottom,
             .windowDownOrTop,
             .windowUpOrBottom,
             .windowOrWorkspaceDown,
             .windowOrWorkspaceUp:
            windowTitle()
        }
    }

    private func windowTitle() -> String {
        switch self {
        case let .windowInColumn(idx): "Focus Window \(idx) in Stack"
        case .windowTop: "Focus First Window in Stack"
        case .windowBottom: "Focus Last Window in Stack"
        case .windowDownOrTop: "Focus Next Window (Wrap)"
        case .windowUpOrBottom: "Focus Previous Window (Wrap)"
        case .windowOrWorkspaceDown: "Focus Window or Workspace Down"
        case .windowOrWorkspaceUp: "Focus Window or Workspace Up"
        case .previous,
             .downOrLeft,
             .upOrRight,
             .columnFirst,
             .columnLast,
             .column,
             .alignColumn,
             .centerVisibleColumns:
            actionDisplayName()
        }
    }

    func ipcCommandName() -> IPCCommandName? {
        switch self {
        case .previous:
            .focus(.previous)
        case .downOrLeft:
            .focus(.downOrLeft)
        case .upOrRight:
            .focus(.upOrRight)
        case .windowInColumn:
            .focus(.windowInColumn)
        case .windowTop:
            .focus(.windowTop)
        case .windowBottom:
            .focus(.windowBottom)
        case .windowDownOrTop:
            .focus(.windowDownOrTop)
        case .windowUpOrBottom:
            .focus(.windowUpOrBottom)
        case .windowOrWorkspaceDown:
            .focus(.windowOrWorkspaceDown)
        case .windowOrWorkspaceUp:
            .focus(.windowOrWorkspaceUp)
        case .column:
            .focus(.column)
        case .columnFirst:
            .focus(.columnFirst)
        case .columnLast:
            .focus(.columnLast)
        case .alignColumn(.left):
            .focus(.alignColumnLeft)
        case .alignColumn(.center):
            .focus(.alignColumnCenter)
        case .alignColumn(.right):
            .focus(.alignColumnRight)
        case .centerVisibleColumns:
            .focus(.centerVisibleColumns)
        }
    }

    var compatibility: LayoutCompatibility {
        switch self {
        case .previous,
             .windowDownOrTop,
             .windowUpOrBottom:
            .shared
        case .downOrLeft,
             .upOrRight,
             .windowInColumn,
             .windowTop,
             .windowBottom,
             .windowOrWorkspaceDown,
             .windowOrWorkspaceUp,
             .columnFirst,
             .columnLast,
             .column,
             .alignColumn,
             .centerVisibleColumns:
            .niri
        }
    }
}
