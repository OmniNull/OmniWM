// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import OmniWMAutomation
import XCTest

@MainActor
final class ShortcutTextTests: XCTestCase {
    func testCommandTitlesUseEverydayWords() {
        let jargon = [
            "container",
            "primary span",
            "secondary span",
            "root",
            "split",
            "consume",
            "expel",
            "traverse",
            "preselect"
        ]
        for spec in ActionCatalog.allSpecs() {
            for term in jargon {
                XCTAssertFalse(spec.title.localizedCaseInsensitiveContains(term), spec.title)
            }
            XCTAssertEqual(spec.command.displayName, spec.title)
        }
    }

    func testPreviousTitlesFindTheSameActionsInBothSettingsSearchesAndThePalette() throws {
        let controller = InputControllerTestSupport.controller(for: self)
        let shortcuts = HotkeyIndex(controller.settings.hotkeyBindings)
        let settings = SettingsSearchIndex.commands(controller.settings.hotkeyBindings)
        let palette = CommandPaletteSearch.buildCommandItems(from: controller)
        for (command, old) in formerTitles {
            let spec = try XCTUnwrap(ActionCatalog.spec(for: command))
            let shown = try XCTUnwrap(ActionCatalog.spec(for: command.sharedForm ?? command))
            XCTAssertNotEqual(spec.title, old)
            let commands = CommandPaletteSearch.filterCommandItems(palette, query: old)
            XCTAssertTrue(commands.contains { $0.id == shown.id && $0.spec.title == shown.title }, old)
            let matches = shortcuts.matching(HotkeyFilter(text: old)).flatMap(\.indices)
            XCTAssertTrue(matches.contains { shortcuts.entries[$0].binding.command == command }, old)
            let results = SettingsSearchIndex.results(for: old, commands: settings)
            XCTAssertTrue(results.contains { $0.route.itemID == shown.id && $0.title == shown.title }, old)
        }
        for (command, old) in [
            (WindowMovementAction.consumeOrExpelLeft, "Consume or Expel Window Left"),
            (.consumeOrExpelRight, "Consume or Expel Window Right")
        ] {
            let spec = try XCTUnwrap(ActionCatalog.spec(for: .windowMovement(command)))
            XCTAssertEqual(spec.visibility, .unassignable)
            XCTAssertTrue(CommandPaletteSearch.filterCommandItems(palette, query: old).contains { $0.id == spec.id })
            XCTAssertNil(shortcuts.byID[spec.id])
        }
    }

    func testSharedShortcutsExplainBothLayoutsAndTheFullSizeToggleNamesBothAxes() throws {
        let commands: [HotkeyCommand] = [
            .move(.left), .move(.right), .move(.up), .move(.down),
            .moveColumn(.left), .moveColumn(.right),
            .sizing(.resizeContainerPrimarySpan(grow: true)), .sizing(.resizeContainerPrimarySpan(grow: false))
        ]
        for command in commands {
            let text = try XCTUnwrap(command.shortcutExplanation)
            XCTAssertTrue(text.contains("Columns"), text)
            XCTAssertTrue(text.contains("Splits"), text)
        }
        let toggle = try XCTUnwrap(HotkeyCommand.sizing(.toggleContainerFullPrimarySpan).shortcutExplanation)
        for word in ["width", "height", "restore"] { XCTAssertTrue(toggle.contains(word), toggle) }
    }

    private var formerTitles: [(HotkeyCommand, String)] {
        var titles: [(HotkeyCommand, String)] = [
            (.focusNavigation(.columnFirst), "Focus First Column"),
            (.focusNavigation(.columnLast), "Focus Last Column"),
            (.focusNavigation(.windowTop), "Focus First Window in Column"),
            (.focusNavigation(.windowBottom), "Focus Last Window in Column"),
            (.focusNavigation(.alignColumn(.left)), "Align Focused Column Left"),
            (.focusNavigation(.alignColumn(.right)), "Align Focused Column Right"),
            (.focusNavigation(.alignColumn(.center)), "Center Focused Column"),
            (.focusNavigation(.centerVisibleColumns), "Center Visible Columns"),
            (.column(.moveToWorkspaceUp), "Move Focused Column to Workspace Up"),
            (.column(.moveToWorkspaceDown), "Move Focused Column to Workspace Down"),
            (.column(.moveToFirst), "Move Focused Column to First Position"),
            (.column(.moveToLast), "Move Focused Column to Last Position"),
            (.sizing(.setCenterFocusedColumn(.never)), "Center Focused Column: Never"),
            (.sizing(.setCenterFocusedColumn(.always)), "Center Focused Column: Always"),
            (.sizing(.setCenterFocusedColumn(.onOverflow)), "Center Focused Column: On Overflow"),
            (.focusNavigation(.downOrLeft), "Traverse Backward"),
            (.focusNavigation(.upOrRight), "Traverse Forward"),
            (.windowMovement(.consumeIntoColumn), "Pull Top Window from Next Column into Focused Column"),
            (.windowMovement(.expelFromColumn), "Push Bottom Window from Focused Column into New Column"),
            (.column(.toggleTabbed), "Toggle Tabbed Mode for Focused Column"),
            (.dwindle(.moveToRoot), "Move to Root"),
            (.dwindle(.toggleSplit), "Toggle Split"),
            (.dwindle(.swapSplit), "Swap Split"),
            (.dwindle(.preselectClear), "Clear Preselection"),
            (.sizing(.cycleSizeForward), "Cycle Size Forward"),
            (.sizing(.cycleSizeBackward), "Cycle Size Backward"),
            (.sizing(.cycleWindowPrimarySpanForward), "Cycle Window Primary Span Forward"),
            (.sizing(.cycleWindowPrimarySpanBackward), "Cycle Window Primary Span Backward"),
            (.sizing(.cycleWindowSecondarySpanForward), "Cycle Window Secondary Span Forward"),
            (.sizing(.cycleWindowSecondarySpanBackward), "Cycle Window Secondary Span Backward"),
            (.sizing(.toggleContainerFullPrimarySpan), "Toggle Container Full Primary Span"),
            (.sizing(.expandContainerToAvailablePrimarySpan), "Expand Container to Available Primary Span"),
            (.sizing(.resetWindowSecondarySpan), "Reset Window Secondary Span"),
            (.sizing(.setVisibleContainers(0)), "Set Visible Containers to Off")
        ]
        for index in ActionCatalog.digitCodes.indices {
            let number = index + 1
            titles.append((.focusNavigation(.column(index)), "Focus Column \(number)"))
            titles.append((.focusNavigation(.windowInColumn(number)), "Focus Window \(number) in Column"))
            titles.append((.column(.moveToWorkspace(index)), "Move Focused Column to Workspace \(number)"))
            titles.append((.column(.moveToIndex(number)), "Move Focused Column to Position \(number)"))
        }
        for count in IPCVisibleContainerCounts.range where count > 0 {
            titles.append((.sizing(.setVisibleContainers(count)), "Set Visible Containers to \(count)"))
        }
        for direction in [Direction.left, .right, .up, .down] {
            titles.append((.dwindle(.preselect(direction)), "Preselect \(direction.displayName)"))
            titles.append((.moveColumn(direction), "Move Container \(direction.displayName)"))
        }
        for (grow, verb) in [(true, "Grow"), (false, "Shrink")] {
            titles.append((.sizing(.resizeContainerPrimarySpan(grow: grow)), "\(verb) Container Primary Span"))
            titles.append((.sizing(.resizeWindowPrimarySpan(grow: grow)), "\(verb) Window Primary Span"))
            titles.append((.sizing(.resizeWindowSecondarySpan(grow: grow)), "\(verb) Window Secondary Span"))
            titles.append((.dwindle(.resizeFocusedWindow(grow)), "\(verb) Focused Window"))
        }
        return titles
    }
}
