// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class ApplicationUninstallPromptTests: XCTestCase {
    private let app = URL(fileURLWithPath: "/Applications/Example.app")

    func testCancelIsDefaultAndSelectionRequiresConfirmation() {
        let related = [URL(fileURLWithPath: "/tmp/example/settings"), URL(fileURLWithPath: "/tmp/example/data")]
        let prompt = ApplicationUninstallPrompt.makePresentation(app, related: related, policy: .verified)
        prompt.alert.layout()
        XCTAssertEqual(prompt.alert.alertStyle, .warning)
        XCTAssertEqual(prompt.alert.buttons[0].title, "Cancel")
        XCTAssertEqual(prompt.alert.buttons[0].keyEquivalent, "\r")
        XCTAssertTrue(prompt.alert.window.defaultButtonCell === prompt.alert.buttons[0].cell)
        XCTAssertTrue(prompt.alert.buttons[1].hasDestructiveAction)
        XCTAssertEqual(prompt.alert.buttons[1].keyEquivalent, "")
        XCTAssertTrue(prompt.checkboxes.allSatisfy { $0.state == .on })
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), Set(related))
        prompt.checkboxes[0].state = .off
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), Set([related[1]]))
        XCTAssertNil(prompt.selection(for: .alertFirstButtonReturn))
        XCTAssertNil(prompt.selection(for: .abort))
    }

    func testSelectionControlsHandleAllNoneAndPartialSelection() throws {
        let related = [URL(fileURLWithPath: "/tmp/example/settings"), URL(fileURLWithPath: "/tmp/example/data")]
        let prompt = ApplicationUninstallPrompt.makePresentation(app, related: related, policy: .verified)
        let controls = try XCTUnwrap(prompt.selectionControls)
        XCTAssertEqual(controls.summary.stringValue, "2 of 2 selected")
        XCTAssertFalse(controls.selectAll.isEnabled)
        XCTAssertTrue(controls.deselectAll.isEnabled)

        prompt.checkboxes[0].performClick(nil)
        XCTAssertEqual(controls.summary.stringValue, "1 of 2 selected")
        XCTAssertTrue(controls.selectAll.isEnabled)
        XCTAssertTrue(controls.deselectAll.isEnabled)
        controls.deselectAll.performClick(nil)
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), [])
        XCTAssertEqual(controls.summary.stringValue, "0 of 2 selected")
        XCTAssertFalse(controls.deselectAll.isEnabled)
        controls.selectAll.performClick(nil)
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), Set(related))
        XCTAssertEqual(controls.summary.stringValue, "2 of 2 selected")
    }

    func testUnverifiedRequiresOptInAndControlsUpdateSelection() throws {
        let related = [URL(fileURLWithPath: "/tmp/example/settings"), URL(fileURLWithPath: "/tmp/example/data")]
        let prompt = ApplicationUninstallPrompt.makePresentation(app, related: related, policy: .unverified)
        let controls = try XCTUnwrap(prompt.selectionControls)
        XCTAssertTrue(prompt.alert.informativeText.contains("could not be verified"))
        XCTAssertTrue(prompt.checkboxes.allSatisfy { $0.state == .off })
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), [])
        XCTAssertEqual(controls.summary.stringValue, "0 of 2 selected")
        XCTAssertTrue(controls.selectAll.isEnabled)
        XCTAssertFalse(controls.deselectAll.isEnabled)

        prompt.checkboxes[0].performClick(nil)
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), Set([related[0]]))
        XCTAssertEqual(controls.summary.stringValue, "1 of 2 selected")
        controls.selectAll.performClick(nil)
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), Set(related))
        XCTAssertEqual(controls.summary.stringValue, "2 of 2 selected")
        XCTAssertNil(prompt.selection(for: .alertFirstButtonReturn))
    }

    func testIncompleteScanOffersOnlyAppRemoval() {
        let prompt = ApplicationUninstallPrompt.makePresentation(app, related: [app], policy: .incomplete)
        XCTAssertTrue(prompt.alert.informativeText.contains("Only the app will move to Trash"))
        XCTAssertNil(prompt.selectionControls)
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), [])
        XCTAssertNil(prompt.selection(for: .alertFirstButtonReturn))
    }

    func testSharedDataIsNeverOfferedEvenIfRelatedItemsAreProvided() {
        let related = [URL(fileURLWithPath: "/tmp/example/settings")]
        let prompt = ApplicationUninstallPrompt.makePresentation(app, related: related, policy: .shared)
        XCTAssertTrue(prompt.alert.informativeText.contains("Shared app data will not be moved"))
        XCTAssertTrue(prompt.related.isEmpty)
        XCTAssertTrue(prompt.checkboxes.isEmpty)
        XCTAssertNil(prompt.selectionControls)
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), [])
        XCTAssertNil(prompt.selection(for: .alertFirstButtonReturn))
    }

    func testUnverifiedWithoutMatchesExplainsNoFilesFound() {
        let prompt = ApplicationUninstallPrompt.makePresentation(app, related: [], policy: .unverified)
        XCTAssertTrue(prompt.alert.informativeText.contains("could not be verified"))
        XCTAssertTrue(prompt.alert.informativeText.contains("No matching Library files"))
        XCTAssertTrue(prompt.checkboxes.isEmpty)
        XCTAssertNil(prompt.selectionControls)
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), [])
    }

    func testAppOnlyShowsExactSelectablePath() throws {
        let prompt = ApplicationUninstallPrompt.makePresentation(app, related: [], policy: .verified)
        let accessory = try XCTUnwrap(prompt.alert.accessoryView)
        let scroll = try XCTUnwrap(accessory.subviews.compactMap { $0 as? NSScrollView }.first)
        let path = try XCTUnwrap(scroll.documentView as? NSTextView)
        XCTAssertEqual(path.string, app.path)
        XCTAssertTrue(path.isSelectable)
        XCTAssertFalse(path.isEditable)
        XCTAssertTrue(prompt.checkboxes.isEmpty)
        XCTAssertNil(prompt.selectionControls)
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), [])
    }

    func testLongListUsesBoundedScrollableLayoutWithFullPathTooltips() throws {
        let related = (0 ..< 30).map { URL(fileURLWithPath: "/tmp/\(String(repeating: "long", count: 40))/\($0)") }
        let prompt = ApplicationUninstallPrompt.makePresentation(app, related: related, policy: .verified)
        let accessory = try XCTUnwrap(prompt.alert.accessoryView)
        accessory.layoutSubtreeIfNeeded()
        let scrolls = accessory.subviews.compactMap { $0 as? NSScrollView }
        let list = try XCTUnwrap(scrolls.first { !($0.documentView is NSTextView) })
        let document = try XCTUnwrap(list.documentView)
        XCTAssertLessThan(list.frame.height, document.frame.height)
        XCTAssertLessThan(accessory.frame.height, 400)
        XCTAssertEqual(prompt.checkboxes.count, related.count)
        for (checkbox, url) in zip(prompt.checkboxes, related) {
            XCTAssertEqual(checkbox.title, url.path)
            XCTAssertEqual(checkbox.toolTip, url.path)
            XCTAssertTrue(document.bounds.contains(checkbox.frame))
        }
        XCTAssertGreaterThan(list.contentView.bounds.origin.y, 0)
        prompt.checkboxes[29].state = .off
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), Set(related.dropLast()))
    }
}
