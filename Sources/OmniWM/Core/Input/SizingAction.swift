// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
import OmniWMIPC

enum SizingAction: Equatable, Hashable {
    case cycleSizeForward
    case cycleSizeBackward
    case cycleWindowPrimarySpanForward
    case cycleWindowPrimarySpanBackward
    case cycleWindowSecondarySpanForward
    case cycleWindowSecondarySpanBackward
    case toggleContainerFullPrimarySpan
    case expandContainerToAvailablePrimarySpan
    case resetWindowSecondarySpan
    case resizeContainerPrimarySpan(grow: Bool)
    case resizeWindowPrimarySpan(grow: Bool)
    case resizeWindowSecondarySpan(grow: Bool)
    case setContainerPrimarySpan(NiriSizeChange)
    case setWindowPrimarySpan(NiriSizeChange)
    case setWindowSecondarySpan(NiriSizeChange)
    case balanceSizes
    case setVisibleContainers(Int)
    case setCenterFocusedColumn(CenterFocusedColumn)
    case undo
    case redo
}

extension SizingAction {
    func actionDisplayName() -> String {
        switch self {
        case .cycleSizeForward: "Next Size"
        case .cycleSizeBackward: "Previous Size"
        case .cycleWindowPrimarySpanForward: "Next Column or Row Size"
        case .cycleWindowPrimarySpanBackward: "Previous Column or Row Size"
        case .cycleWindowSecondarySpanForward: "Next Size in Stack"
        case .cycleWindowSecondarySpanBackward: "Previous Size in Stack"
        case .toggleContainerFullPrimarySpan: "Toggle Full Width or Height"
        case .expandContainerToAvailablePrimarySpan: "Fill Free Space"
        case .resetWindowSecondarySpan: "Reset Size in Stack"
        case let .resizeContainerPrimarySpan(grow): grow ? "Make Window Larger" : "Make Window Smaller"
        case let .resizeWindowPrimarySpan(grow): grow ? "Grow Column or Row" : "Shrink Column or Row"
        case let .resizeWindowSecondarySpan(grow): grow ? "More Room in Stack" : "Less Room in Stack"
        case .setContainerPrimarySpan: "Set Column or Row Size"
        case .setWindowPrimarySpan: "Set Window’s Column or Row Size"
        case .setWindowSecondarySpan: "Set Size in Stack"
        case .balanceSizes: "Balance Sizes"
        case .setVisibleContainers(0): "Turn Off Automatic Fit"
        case .setVisibleContainers(1): "Fit 1 Column or Row"
        case let .setVisibleContainers(count): "Fit \(count) Columns or Rows"
        case let .setCenterFocusedColumn(mode): Self.centerFocusedColumnTitle(mode)
        case .undo: "Undo"
        case .redo: "Redo"
        }
    }

    private static func centerFocusedColumnTitle(_ mode: CenterFocusedColumn) -> String {
        switch mode {
        case .never: "Turn Off Automatic Centering"
        case .always: "Always Center Column or Row"
        case .onOverflow: "Center Column or Row When Needed"
        }
    }

    func ipcCommandName() -> IPCCommandName? {
        switch self {
        case .resizeContainerPrimarySpan,
             .resizeWindowPrimarySpan,
             .resizeWindowSecondarySpan,
             .undo,
             .redo:
            nil
        case .cycleSizeForward:
            .sizing(.cycleSizeForward)
        case .cycleSizeBackward:
            .sizing(.cycleSizeBackward)
        case .cycleWindowPrimarySpanForward:
            .sizing(.cycleWindowPrimarySpanForward)
        case .cycleWindowPrimarySpanBackward:
            .sizing(.cycleWindowPrimarySpanBackward)
        case .cycleWindowSecondarySpanForward:
            .sizing(.cycleWindowSecondarySpanForward)
        case .cycleWindowSecondarySpanBackward:
            .sizing(.cycleWindowSecondarySpanBackward)
        case .toggleContainerFullPrimarySpan:
            .sizing(.toggleContainerFullPrimarySpan)
        case .expandContainerToAvailablePrimarySpan:
            .sizing(.expandContainerToAvailablePrimarySpan)
        case .resetWindowSecondarySpan:
            .sizing(.resetWindowSecondarySpan)
        case .setContainerPrimarySpan:
            .sizing(.setContainerPrimarySpan)
        case .setWindowPrimarySpan:
            .sizing(.setWindowPrimarySpan)
        case .setWindowSecondarySpan:
            .sizing(.setWindowSecondarySpan)
        case .balanceSizes:
            .dwindle(.balanceSizes)
        case .setVisibleContainers:
            .sizing(.setVisibleContainers)
        case .setCenterFocusedColumn(.never):
            .sizing(.setCenterFocusedColumnNever)
        case .setCenterFocusedColumn(.always):
            .sizing(.setCenterFocusedColumnAlways)
        case .setCenterFocusedColumn(.onOverflow):
            .sizing(.setCenterFocusedColumnOnOverflow)
        }
    }

    var compatibility: LayoutCompatibility {
        switch self {
        case .cycleSizeForward,
             .cycleSizeBackward,
             .resizeContainerPrimarySpan,
             .balanceSizes,
             .setVisibleContainers,
             .setCenterFocusedColumn,
             .undo,
             .redo:
            .shared
        case .cycleWindowPrimarySpanForward,
             .cycleWindowPrimarySpanBackward,
             .cycleWindowSecondarySpanForward,
             .cycleWindowSecondarySpanBackward,
             .toggleContainerFullPrimarySpan,
             .expandContainerToAvailablePrimarySpan,
             .resetWindowSecondarySpan,
             .resizeWindowPrimarySpan,
             .resizeWindowSecondarySpan,
             .setContainerPrimarySpan,
             .setWindowPrimarySpan,
             .setWindowSecondarySpan:
            .niri
        }
    }
}
