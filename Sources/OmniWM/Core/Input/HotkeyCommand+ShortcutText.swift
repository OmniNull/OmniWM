// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension HotkeyCommand {
    var sharedForm: HotkeyCommand? {
        switch self {
        case let .dwindle(.resizeFocusedWindow(grow)),
             let .sizing(.resizeWindowPrimarySpan(grow)):
            .sizing(.resizeContainerPrimarySpan(grow: grow))
        default: nil
        }
    }

    var namesOfDoubles: [String] {
        guard case let .sizing(.resizeContainerPrimarySpan(grow)) = self else { return [] }
        let doubles: [HotkeyCommand] = [
            .dwindle(.resizeFocusedWindow(grow)), .sizing(.resizeWindowPrimarySpan(grow: grow))
        ]
        return doubles.flatMap { [$0.displayName, $0.previousTitle].compactMap(\.self) }
    }

    var previousTitle: String? {
        switch self {
        case let .moveColumn(direction): "Move Container \(direction.displayName)"
        case .focusNavigation(.columnFirst): "Focus First Column"
        case .focusNavigation(.columnLast): "Focus Last Column"
        case let .focusNavigation(.column(idx)): "Focus Column \(idx + 1)"
        case .focusNavigation(.windowTop): "Focus First Window in Column"
        case .focusNavigation(.windowBottom): "Focus Last Window in Column"
        case let .focusNavigation(.windowInColumn(idx)): "Focus Window \(idx) in Column"
        case .focusNavigation(.alignColumn(.left)): "Align Focused Column Left"
        case .focusNavigation(.alignColumn(.right)): "Align Focused Column Right"
        case .focusNavigation(.alignColumn(.center)): "Center Focused Column"
        case .focusNavigation(.centerVisibleColumns): "Center Visible Columns"
        case let .column(.moveToWorkspace(idx)): "Move Focused Column to Workspace \(idx + 1)"
        case .column(.moveToWorkspaceUp): "Move Focused Column to Workspace Up"
        case .column(.moveToWorkspaceDown): "Move Focused Column to Workspace Down"
        case .column(.moveToFirst): "Move Focused Column to First Position"
        case .column(.moveToLast): "Move Focused Column to Last Position"
        case let .column(.moveToIndex(idx)): "Move Focused Column to Position \(idx)"
        case .sizing(.setCenterFocusedColumn(.never)): "Center Focused Column: Never"
        case .sizing(.setCenterFocusedColumn(.always)): "Center Focused Column: Always"
        case .sizing(.setCenterFocusedColumn(.onOverflow)): "Center Focused Column: On Overflow"
        case .focusNavigation(.downOrLeft): "Traverse Backward"
        case .focusNavigation(.upOrRight): "Traverse Forward"
        case .windowMovement(.consumeOrExpelLeft): "Consume or Expel Window Left"
        case .windowMovement(.consumeOrExpelRight): "Consume or Expel Window Right"
        case .windowMovement(.consumeIntoColumn): "Pull Top Window from Next Column into Focused Column"
        case .windowMovement(.expelFromColumn): "Push Bottom Window from Focused Column into New Column"
        case .column(.toggleTabbed): "Toggle Tabbed Mode for Focused Column"
        case .dwindle(.moveToRoot): "Move to Root"
        case .dwindle(.toggleSplit): "Toggle Split"
        case .dwindle(.swapSplit): "Swap Split"
        case let .dwindle(.preselect(direction)): "Preselect \(direction.displayName)"
        case .dwindle(.preselectClear): "Clear Preselection"
        case let .dwindle(.resizeFocusedWindow(grow)): grow ? "Grow Focused Window" : "Shrink Focused Window"
        case .sizing(.cycleSizeForward): "Cycle Size Forward"
        case .sizing(.cycleSizeBackward): "Cycle Size Backward"
        case .sizing(.cycleWindowPrimarySpanForward): "Cycle Window Primary Span Forward"
        case .sizing(.cycleWindowPrimarySpanBackward): "Cycle Window Primary Span Backward"
        case .sizing(.cycleWindowSecondarySpanForward): "Cycle Window Secondary Span Forward"
        case .sizing(.cycleWindowSecondarySpanBackward): "Cycle Window Secondary Span Backward"
        case .sizing(.toggleContainerFullPrimarySpan): "Toggle Container Full Primary Span"
        case .sizing(.expandContainerToAvailablePrimarySpan): "Expand Container to Available Primary Span"
        case .sizing(.resetWindowSecondarySpan): "Reset Window Secondary Span"
        case let .sizing(.resizeContainerPrimarySpan(grow)):
            grow ? "Grow Container Primary Span" : "Shrink Container Primary Span"
        case let .sizing(.resizeWindowPrimarySpan(grow)):
            grow ? "Grow Window Primary Span" : "Shrink Window Primary Span"
        case let .sizing(.resizeWindowSecondarySpan(grow)):
            grow ? "Grow Window Secondary Span" : "Shrink Window Secondary Span"
        case .sizing(.setVisibleContainers(0)): "Set Visible Containers to Off"
        case let .sizing(.setVisibleContainers(count)): "Set Visible Containers to \(count)"
        default: nil
        }
    }

    var shortcutExplanation: String? {
        switch self {
        case .move(.left),
             .move(.right):
            "Columns: stack or unstack a window, or reorder it within a row.\nSplits: join or leave a tab group."
        case .move(.up),
             .move(.down):
            "Columns: reorder a window in a column, or join or leave a row.\nSplits: join or leave a tab group."
        case .moveColumn(.left),
             .moveColumn(.right):
            "Columns: swap whole columns when they go sideways.\nSplits: swap whole tiles, including their tabs."
        case .moveColumn(.up),
             .moveColumn(.down):
            "Columns: swap whole rows when they go up and down.\nSplits: swap whole tiles, including their tabs."
        case .windowMovement(.up),
             .windowMovement(.down):
            "Columns: change the order within a stack.\nSplits: change the order of tabs in a tile."
        case .windowMovement(.consumeIntoColumn):
            "Columns: take the top window of the next column or the rightmost window of the next row."
        case .windowMovement(.expelFromColumn):
            "Columns: start a new column with the bottom window or a new row with the leftmost window."
        case .focusNavigation(.downOrLeft):
            "Columns: go down a column before moving left, or left along a row before moving down."
        case .focusNavigation(.upOrRight):
            "Columns: go up a column before moving right, or right along a row before moving up."
        case .focusNavigation(.windowDownOrTop),
             .focusNavigation(.windowUpOrBottom):
            "Starts over at the end of the stack or tab group."
        case .focusNavigation(.alignColumn(.left)):
            "Columns: line the column up with the left edge or the row with the bottom edge."
        case .focusNavigation(.alignColumn(.right)):
            "Columns: line the column up with the right edge or the row with the top edge."
        case .focusNavigation(.alignColumn(.center)):
            "Columns: center the current column or row once."
        case .column(.toggleTabbed):
            "Columns: show all windows of this column or row together, or one tab at a time."
        case .dwindle(.moveToRoot):
            "Splits: give this tile one side of the workspace and put all other tiles on the other side."
        case .dwindle(.toggleSplit):
            "Splits: switch the nearest divider between horizontal and vertical."
        case .dwindle(.swapSplit):
            "Splits: exchange everything on either side of the nearest divider."
        case .dwindle(.preselect):
            "Splits: use this side of the focused tile for the next window only."
        case .dwindle(.preselectClear):
            "Splits: let OmniWM choose the place of the next window again."
        case .dwindle(.resizeFocusedWindow):
            "Splits only. Resizes the focused tile and all its tabs."
        case .dwindle(.resizeAlongAxis(.horizontal, _)):
            "Splits: change the width by moving the nearest vertical divider."
        case .dwindle(.resizeAlongAxis(.vertical, _)):
            "Splits: change the height by moving the nearest horizontal divider."
        case let .sizing(action): action.shortcutExplanation
        default: nil
        }
    }
}

extension SizingAction {
    fileprivate var shortcutExplanation: String? {
        switch self {
        case .resizeContainerPrimarySpan:
            "Columns: resize the whole column or row.\nSplits: move the tile’s nearest divider, resizing all its tabs."
        case .toggleContainerFullPrimarySpan:
            "Columns: give a column the full width or a row the full height. Press again to restore its size."
        case .expandContainerToAvailablePrimarySpan:
            "Columns: expand the column into free space. Rows and always-centered columns use the full available size."
        case .resizeWindowPrimarySpan:
            "Columns only. Changes the width of a column or the height of a row, including all its windows."
        case .resizeWindowSecondarySpan:
            "Columns: change one window’s height in a column or width in a row."
        case .resetWindowSecondarySpan:
            "Columns: restore automatic sizing for this window, or for all tabs in a tabbed stack."
        case .cycleSizeForward,
             .cycleSizeBackward:
            "Columns: go through the preset column or row sizes.\nSplits: go through the divider positions."
        case .cycleWindowPrimarySpanForward,
             .cycleWindowPrimarySpanBackward:
            "Columns: go through the preset widths of the column or heights of the row."
        case .cycleWindowSecondarySpanForward,
             .cycleWindowSecondarySpanBackward:
            "Columns: go through the preset heights in a column or widths in a row."
        case .setCenterFocusedColumn:
            "Changes when the focused column or row is centered, even if you run this in splits."
        case .setVisibleContainers(0):
            "Columns and rows keep their own sizes. Splits stay as they are."
        case .setVisibleContainers:
            "Sets how many columns or rows OmniWM tries to fit on screen, even if you run this in splits."
        default: nil
        }
    }
}

extension HotkeyBinding {
    var coveringCommand: HotkeyCommand? {
        binding.isUnassigned && modeKey == nil ? command.sharedForm : nil
    }
}
