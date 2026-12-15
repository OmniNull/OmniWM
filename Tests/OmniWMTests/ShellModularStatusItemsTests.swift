// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

final class ShellModularStatusItemsTests: XCTestCase {
    func testSlotIDParsesBaseAndInstanceAndEnforcesByteBudget() {
        XCTAssertEqual(ShellSlotID.base("clock"), "clock")
        XCTAssertNil(ShellSlotID.instance("clock"))
        XCTAssertTrue(ShellSlotID.isValid("clock"))

        XCTAssertEqual(ShellSlotID.base("status-item@vorssaint"), "status-item")
        XCTAssertEqual(ShellSlotID.instance("status-item@vorssaint"), "vorssaint")
        XCTAssertTrue(ShellSlotID.isValid("status-item@com.vorssaint.utils-1"))

        XCTAssertFalse(ShellSlotID.isValid("status-item@"))
        XCTAssertFalse(ShellSlotID.isValid("@vorssaint"))
        XCTAssertFalse(ShellSlotID.isValid("status-item@a/b"))
        XCTAssertFalse(ShellSlotID.isValid("status-item@a:b"))

        let veryLongHint = String(repeating: "very.long.bundle.identifier.segment.", count: 4)
        let first = ShellSlotID.make(base: "status-item", hint: veryLongHint)
        XCTAssertLessThanOrEqual(first.utf8.count, ShellSlotID.maxUTF8Bytes)
        XCTAssertTrue(ShellSlotID.isValid(first))

        let second = ShellSlotID.make(base: "status-item", hint: veryLongHint, existing: [first])
        XCTAssertNotEqual(first, second)
        XCTAssertLessThanOrEqual(second.utf8.count, ShellSlotID.maxUTF8Bytes)
        XCTAssertTrue(ShellSlotID.isValid(second))
    }

    @MainActor
    func testConfiguredMultiInstanceSlotPersistsAndResetsSafelyWithDots() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let shellDir = tempRoot.appendingPathComponent("shell", isDirectory: true)
        _ = ShellDefaults.sync(into: shellDir)

        let coordinator = ShellConfigurationCoordinator(shellDirectory: shellDir)
        let slot = try await coordinator.addConfiguredSlot(
            base: "status-item",
            hint: "com.vorssaint.utils",
            options: [
                "bundleID": .string("com.vorssaint.utils"),
                "ordinal": .number(1),
                "display": .string("themed")
            ],
            to: .trailing
        )

        XCTAssertEqual(slot, "status-item@com.vorssaint.utils")
        let loaded = ShellConfig.resolve(shellDirectory: shellDir)
        XCTAssertTrue(loaded.trailing.contains(slot))
        XCTAssertNotNil(loaded.resolvedWidget(slot))

        let values = ShellWidgetSettingsModel.values(widget: slot, config: loaded)
        XCTAssertEqual(values["bundleID"], .string("com.vorssaint.utils"))
        XCTAssertEqual(values["ordinal"], .number(1))

        try await coordinator.resetWidgetOptions(widget: slot)
        let resetLoaded = ShellConfig.resolve(shellDirectory: shellDir)
        XCTAssertTrue(ShellWidgetSettingsModel.values(widget: slot, config: resetLoaded).isEmpty)
        XCTAssertTrue(resetLoaded.trailing.contains(slot))
    }

    private static let bundle = "com.example.utils"

    private static func item(
        _ ordinal: Int,
        at x: CGFloat,
        on display: CGRect,
        identifier: String? = nil
    ) -> ResolvedMenuBarItem {
        ResolvedMenuBarItem(
            key: MenuBarItemKey(bundleID: bundle, ordinal: ordinal),
            pid: 100,
            bounds: CGRect(x: display.minX + x, y: display.minY, width: 24, height: 24),
            semanticIdentity: identifier.map {
                .init(identifier: $0, title: nil, accessibilityDescription: nil, help: nil)
            }
        )
    }

    func testTargetsParseTheWidgetActionForms() {
        XCTAssertEqual(StatusItemTarget("\(Self.bundle)#2"), .init(bundleID: Self.bundle, ordinal: 2, identifier: nil))
        XCTAssertEqual(
            StatusItemTarget("\(Self.bundle)~cpu#1"),
            .init(bundleID: Self.bundle, ordinal: 0, identifier: "cpu#1")
        )
        XCTAssertEqual(StatusItemTarget(Self.bundle), .init(bundleID: Self.bundle, ordinal: 0, identifier: nil))
        for invalid in ["", "~cpu", "\(Self.bundle)~", "\(Self.bundle)#-1", "#1"] {
            XCTAssertNil(StatusItemTarget(invalid), invalid)
        }
        XCTAssertEqual(
            ShellRequest(words: ["status-item", "activate", "\(Self.bundle)#1", "native", "0"]),
            .statusItemActivate(target: "\(Self.bundle)#1", mode: .native, reanchor: false)
        )
    }

    @MainActor
    func testStatusItemMenusAreExplicitAndDefaultToOmniWM() throws {
        let defaults = try XCTUnwrap(ShellDefaults.bundled)
        let widget = try XCTUnwrap(ShellRootSettings.load("status-item", directories: [defaults]))
        let option = try XCTUnwrap(widget.options["clickMode"])
        XCTAssertEqual(option.choices, ["menu", "native"])
        XCTAssertEqual(option.defaultValue, .string("menu"))
        let action = ["status-item", "activate", Self.bundle]
        let styled = ShellRequest.statusItemActivate(target: Self.bundle, mode: .menu, reanchor: true)
        XCTAssertEqual(ShellRequest(words: action), styled)
        XCTAssertEqual(ShellRequest(words: action + ["menu"]), styled)
        XCTAssertNil(ShellRequest(words: action + ["auto"]))
        XCTAssertNil(ShellRequest(words: action + ["unknown"]))
        XCTAssertEqual(ShellWidgetSettingsModel.title("menu", for: "clickMode"), "OmniWM")
        XCTAssertEqual(ShellWidgetSettingsModel.title("native", for: "clickMode"), "Native")
        XCTAssertEqual(ShellWidgetSettingsModel.title("menu"), "Menu")
    }

    func testATargetResolvesOnlyTheExactItem() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let items = [
            Self.item(0, at: 10, on: display, identifier: "main"),
            Self.item(1, at: 40, on: display, identifier: "cpu"),
            Self.item(2, at: 70, on: display, identifier: "cpu")
        ]
        func resolve(_ target: StatusItemTarget) -> MenuBarItemKey? {
            target.item(in: items, on: display, displays: [display])?.key
        }
        XCTAssertEqual(resolve(.init(bundleID: Self.bundle, ordinal: 1, identifier: nil)), items[1].key)
        XCTAssertEqual(resolve(.init(bundleID: Self.bundle, ordinal: 0, identifier: "main")), items[0].key)
        XCTAssertNil(resolve(.init(bundleID: Self.bundle, ordinal: items.count, identifier: nil)))
        XCTAssertNil(resolve(.init(bundleID: Self.bundle, ordinal: 0, identifier: "cpu")))
        XCTAssertNil(resolve(.init(bundleID: Self.bundle, ordinal: 0, identifier: "missing")))
        XCTAssertNil(resolve(.init(bundleID: "com.example.other", ordinal: 0, identifier: nil)))
    }

    func testItemsShownOnSeveralDisplaysResolveOnTheClickedDisplay() {
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let side = CGRect(x: 1440, y: -200, width: 1920, height: 1080)
        let displays = [main, side]
        let items = [
            Self.item(0, at: 10, on: main), Self.item(1, at: 40, on: main),
            Self.item(2, at: 10, on: side), Self.item(3, at: 40, on: side)
        ]
        let second = StatusItemTarget(bundleID: Self.bundle, ordinal: 1, identifier: nil)
        XCTAssertEqual(second.item(in: items, on: main, displays: displays)?.key, items[1].key)
        XCTAssertEqual(second.item(in: items, on: side, displays: displays)?.key, items[3].key)
        XCTAssertEqual(
            StatusItemTarget.shown(items, on: side, displays: displays).map(\.key),
            [items[2].key, items[3].key]
        )

        let mainOnly = Array(items.prefix(2))
        XCTAssertEqual(second.item(in: mainOnly, on: side, displays: displays)?.key, items[1].key)
        XCTAssertEqual(StatusItemTarget.shown(mainOnly, on: side, displays: displays).map(\.key), mainOnly.map(\.key))
    }

    func testPopupsOpenAgainstTheClickedWidgetInWindowServerSpace() {
        let popup = CGSize(width: 300, height: 400)
        let top = StatusItemPopoverAnchor.Placement(
            windowServerAnchor: CGRect(x: 600, y: 4, width: 32, height: 28),
            visibleFrame: CGRect(x: 0, y: 32, width: 1440, height: 868),
            edge: .below
        )
        XCTAssertEqual(
            StatusItemPopoverAnchor.origin(of: popup, at: top),
            CGPoint(
                x: top.anchorFrame.midX - popup.width / 2,
                y: top.anchorFrame.maxY + StatusItemPopoverAnchor.gap
            )
        )
        let bottom = StatusItemPopoverAnchor.Placement(
            windowServerAnchor: CGRect(x: 600, y: 800, width: 32, height: 28),
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 868),
            edge: .above
        )
        XCTAssertEqual(
            StatusItemPopoverAnchor.origin(of: popup, at: bottom),
            CGPoint(
                x: bottom.anchorFrame.midX - popup.width / 2,
                y: bottom.anchorFrame.minY - StatusItemPopoverAnchor.gap - popup.height
            )
        )
    }

    @MainActor
    func testWidgetSettingsNameTheAppsAndOnlyTheMirroredItems() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        _ = ShellDefaults.sync(into: shell)
        let coordinator = ShellConfigurationCoordinator(shellDirectory: shell)
        let options: [(String, [String: ShellComponentValue])] = [
            ("themed", ["bundleID": .string("com.example.themed"), "display": .string("themed")]),
            (
                "ordinal",
                ["bundleID": .string("com.example.mirror"), "display": .string("mirror"), "ordinal": .number(2)]
            ),
            (
                "named",
                ["bundleID": .string("com.example.mirror"), "display": .string("mirror"), "identifier": .string("cpu")]
            ),
            ("empty", ["display": .string("mirror")])
        ]
        for (hint, values) in options {
            _ = try await coordinator.addConfiguredSlot(base: "status-item", hint: hint, options: values, to: .trailing)
        }
        let slots = StatusItemBridgeController.slots(in: ShellConfig.resolve(shellDirectory: shell))
        let targets = slots.values.reduce(into: StatusItemBridgeController.Targets()) { $0.merge($1) }
        XCTAssertEqual(targets.bundles, ["com.example.themed", "com.example.mirror"])
        XCTAssertTrue(targets.readouts)
        XCTAssertEqual(targets.mirrors, [
            StatusItemTarget(bundleID: "com.example.mirror", ordinal: 2, identifier: nil),
            StatusItemTarget(bundleID: "com.example.mirror", ordinal: 0, identifier: "cpu")
        ])
    }
}
