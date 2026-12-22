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
        let prompt = ApplicationUninstallPrompt.makePresentation(app, related: related)
        prompt.alert.layout()
        XCTAssertEqual(prompt.alert.alertStyle, .warning)
        XCTAssertEqual(prompt.alert.buttons[0].title, "Cancel")
        XCTAssertEqual(prompt.alert.buttons[0].keyEquivalent, "\r")
        XCTAssertTrue(prompt.alert.window.defaultButtonCell === prompt.alert.buttons[0].cell)
        XCTAssertTrue(prompt.alert.buttons[1].hasDestructiveAction)
        XCTAssertEqual(prompt.alert.buttons[1].keyEquivalent, "")
        XCTAssertTrue(prompt.checkboxes.allSatisfy { $0.state == .off })
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), [])
        prompt.checkboxes[1].state = .on
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), Set([related[1]]))
        XCTAssertNil(prompt.selection(for: .alertFirstButtonReturn))
        XCTAssertNil(prompt.selection(for: .abort))
    }

    func testAppOnlyShowsExactSelectablePath() throws {
        let prompt = ApplicationUninstallPrompt.makePresentation(app, related: [])
        let accessory = try XCTUnwrap(prompt.alert.accessoryView)
        let scroll = try XCTUnwrap(accessory.subviews.compactMap { $0 as? NSScrollView }.first)
        let path = try XCTUnwrap(scroll.documentView as? NSTextView)
        XCTAssertEqual(path.string, app.path)
        XCTAssertTrue(path.isSelectable)
        XCTAssertFalse(path.isEditable)
        XCTAssertTrue(prompt.checkboxes.isEmpty)
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), [])
    }

    func testLongListUsesBoundedScrollableLayoutWithFullPathTooltips() throws {
        let related = (0 ..< 30).map { URL(fileURLWithPath: "/tmp/\(String(repeating: "long", count: 40))/\($0)") }
        let prompt = ApplicationUninstallPrompt.makePresentation(app, related: related)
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
        prompt.checkboxes[29].state = .on
        XCTAssertEqual(prompt.selection(for: .alertSecondButtonReturn), Set([related[29]]))
    }
}
