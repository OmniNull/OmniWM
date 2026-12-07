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
    func actionDisplayName() -> LocalizedStringResource {
        switch self {
        case .previous: LocalizedStringResource(
                "command.focus.previous", defaultValue: "Focus Previously Focused Window", table: "Commands",
                bundle: .omniWM
            )
        case .downOrLeft: LocalizedStringResource(
                "command.focus.traverseBackward", defaultValue: "Traverse Backward", table: "Commands", bundle: .omniWM
            )
        case .upOrRight: LocalizedStringResource(
                "command.focus.traverseForward", defaultValue: "Traverse Forward", table: "Commands", bundle: .omniWM
            )
        case .columnFirst: LocalizedStringResource(
                "command.focus.columnFirst", defaultValue: "Focus First Column", table: "Commands", bundle: .omniWM
            )
        case .columnLast: LocalizedStringResource(
                "command.focus.columnLast", defaultValue: "Focus Last Column", table: "Commands", bundle: .omniWM
            )
        case let .column(idx): LocalizedStringResource(
                "command.focus.column", defaultValue: "Focus Column \(idx + 1)", table: "Commands", bundle: .omniWM
            )
        case .alignColumn(.left): LocalizedStringResource(
                "command.focus.alignColumnLeft", defaultValue: "Align Focused Column Left", table: "Commands",
                bundle: .omniWM
            )
        case .alignColumn(.center): LocalizedStringResource(
                "command.focus.centerColumn", defaultValue: "Center Focused Column", table: "Commands", bundle: .omniWM
            )
        case .alignColumn(.right): LocalizedStringResource(
                "command.focus.alignColumnRight", defaultValue: "Align Focused Column Right", table: "Commands",
                bundle: .omniWM
            )
        case .centerVisibleColumns: LocalizedStringResource(
                "command.focus.centerVisibleColumns", defaultValue: "Center Visible Columns", table: "Commands",
                bundle: .omniWM
            )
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

    private func windowTitle() -> LocalizedStringResource {
        switch self {
        case let .windowInColumn(idx): LocalizedStringResource(
                "command.focus.windowInColumn", defaultValue: "Focus Window \(idx) in Column", table: "Commands",
                bundle: .omniWM
            )
        case .windowTop: LocalizedStringResource(
                "command.focus.windowTop", defaultValue: "Focus First Window in Column", table: "Commands",
                bundle: .omniWM
            )
        case .windowBottom: LocalizedStringResource(
                "command.focus.windowBottom", defaultValue: "Focus Last Window in Column", table: "Commands",
                bundle: .omniWM
            )
        case .windowDownOrTop: LocalizedStringResource(
                "command.focus.windowDownOrTop", defaultValue: "Focus Next Window (Wrap)", table: "Commands",
                bundle: .omniWM
            )
        case .windowUpOrBottom: LocalizedStringResource(
                "command.focus.windowUpOrBottom", defaultValue: "Focus Previous Window (Wrap)", table: "Commands",
                bundle: .omniWM
            )
        case .windowOrWorkspaceDown: LocalizedStringResource(
                "command.focus.windowOrWorkspaceDown", defaultValue: "Focus Window or Workspace Down",
                table: "Commands", bundle: .omniWM
            )
        case .windowOrWorkspaceUp: LocalizedStringResource(
                "command.focus.windowOrWorkspaceUp", defaultValue: "Focus Window or Workspace Up", table: "Commands",
                bundle: .omniWM
            )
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
