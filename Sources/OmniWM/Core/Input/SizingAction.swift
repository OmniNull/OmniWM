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
        case .cycleSizeForward: "Cycle Size Forward"
        case .cycleSizeBackward: "Cycle Size Backward"
        case .cycleWindowPrimarySpanForward: "Cycle Window Primary Span Forward"
        case .cycleWindowPrimarySpanBackward: "Cycle Window Primary Span Backward"
        case .cycleWindowSecondarySpanForward: "Cycle Window Secondary Span Forward"
        case .cycleWindowSecondarySpanBackward: "Cycle Window Secondary Span Backward"
        case .balanceSizes: "Balance Sizes"
        case let .setVisibleContainers(count): Self.visibleContainersTitle(count)
        case let .setCenterFocusedColumn(mode): Self.centerFocusedColumnTitle(mode)
        case .undo: "Undo"
        case .redo: "Redo"
        case .toggleContainerFullPrimarySpan,
             .expandContainerToAvailablePrimarySpan,
             .resetWindowSecondarySpan,
             .resizeContainerPrimarySpan,
             .resizeWindowPrimarySpan,
             .resizeWindowSecondarySpan,
             .setContainerPrimarySpan,
             .setWindowPrimarySpan,
             .setWindowSecondarySpan:
            spanTitle()
        }
    }

    private static func visibleContainersTitle(_ count: Int) -> String {
        guard count > 0 else {
            return "Set Visible Containers to Off"
        }
        return "Set Visible Containers to \(count)"
    }

    private static func centerFocusedColumnTitle(_ mode: CenterFocusedColumn) -> String {
        switch mode {
        case .never: "Center Focused Column: Never"
        case .always: "Center Focused Column: Always"
        case .onOverflow: "Center Focused Column: On Overflow"
        }
    }

    private func spanTitle() -> String {
        switch self {
        case .toggleContainerFullPrimarySpan: "Toggle Container Full Primary Span"
        case .expandContainerToAvailablePrimarySpan: "Expand Container to Available Primary Span"
        case .resetWindowSecondarySpan: "Reset Window Secondary Span"
        case .setContainerPrimarySpan: "Set Container Primary Span"
        case .setWindowPrimarySpan: "Set Window Primary Span"
        case .setWindowSecondarySpan: "Set Window Secondary Span"
        case .resizeContainerPrimarySpan,
             .resizeWindowPrimarySpan,
             .resizeWindowSecondarySpan:
            resizeTitle()
        case .cycleSizeForward,
             .cycleSizeBackward,
             .cycleWindowPrimarySpanForward,
             .cycleWindowPrimarySpanBackward,
             .cycleWindowSecondarySpanForward,
             .cycleWindowSecondarySpanBackward,
             .balanceSizes,
             .setVisibleContainers,
             .setCenterFocusedColumn,
             .undo,
             .redo:
            actionDisplayName()
        }
    }

    private func resizeTitle() -> String {
        switch self {
        case .resizeContainerPrimarySpan(grow: true): "Grow Container Primary Span"
        case .resizeContainerPrimarySpan(grow: false): "Shrink Container Primary Span"
        case .resizeWindowPrimarySpan(grow: true): "Grow Window Primary Span"
        case .resizeWindowPrimarySpan(grow: false): "Shrink Window Primary Span"
        case .resizeWindowSecondarySpan(grow: true): "Grow Window Secondary Span"
        case .resizeWindowSecondarySpan(grow: false): "Shrink Window Secondary Span"
        case .cycleSizeForward,
             .cycleSizeBackward,
             .cycleWindowPrimarySpanForward,
             .cycleWindowPrimarySpanBackward,
             .cycleWindowSecondarySpanForward,
             .cycleWindowSecondarySpanBackward,
             .toggleContainerFullPrimarySpan,
             .expandContainerToAvailablePrimarySpan,
             .resetWindowSecondarySpan,
             .setContainerPrimarySpan,
             .setWindowPrimarySpan,
             .setWindowSecondarySpan,
             .balanceSizes,
             .setVisibleContainers,
             .setCenterFocusedColumn,
             .undo,
             .redo:
            spanTitle()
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
             .resizeContainerPrimarySpan,
             .resizeWindowPrimarySpan,
             .resizeWindowSecondarySpan,
             .setContainerPrimarySpan,
             .setWindowPrimarySpan,
             .setWindowSecondarySpan:
            .niri
        }
    }
}
