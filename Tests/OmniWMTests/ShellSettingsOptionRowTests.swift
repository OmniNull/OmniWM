// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class ShellSettingsOptionRowTests: XCTestCase {
    func testWorkspaceIndicatorChoicesRenderTheirEnglishNames() throws {
        let schema = try XCTUnwrap(ShellRootSettings.load(
            "workspaces", directories: [try XCTUnwrap(ShellDefaults.bundled)]
        ))
        var option = try XCTUnwrap(schema.options["indicator"])
        let titles = ["Pills", "Underline", "Dots", "Numbers", "Minimal"]
        XCTAssertEqual(option.choices, ["pills", "underline", "dots", "numbers", "minimal"])
        for (choice, title) in zip(option.choices, titles) {
            option.defaultValue = .string(choice)
            var expected = option
            expected.choices = titles
            expected.defaultValue = .string(title)
            XCTAssertEqual(
                try snapshot(option, key: "indicator"),
                try snapshot(expected, key: "indicator"),
                choice
            )
        }
    }

    func testNativeRowsRenderTheAuthoredTitle() throws {
        let schema = try XCTUnwrap(ShellRootSettings.load(
            "workspaces", directories: [try XCTUnwrap(ShellDefaults.bundled)]
        ))
        let options: [(String, ShellComponentOption)] = [
            ("showDate", .init(kind: .boolean, title: "Show date")),
            ("indicator", try XCTUnwrap(schema.options["indicator"])),
            ("threshold", .init(kind: .number, title: "Low battery threshold (%)", minimum: 1, maximum: 100)),
            ("label", .init(kind: .string, title: "Initial label")),
            ("selectedColor", .init(kind: .string, title: "Selected tab color")),
            ("regions", .init(kind: .strings, title: "Component regions"))
        ]
        for (key, option) in options {
            var renamed = option
            renamed.title = "Custom \(option.title)"
            XCTAssertNotEqual(try snapshot(option, key: key), try snapshot(renamed, key: key), key)
        }
    }

    private let chinese = Locale(identifier: "zh-Hans")

    private func snapshot(_ option: ShellComponentOption, key: String) throws -> Data {
        _ = NSApplication.shared
        let host = NSHostingView(
            rootView: Form {
                ShellSettingsOptionRow(key: key, option: option, value: nil) { _ in }
            }
            .formStyle(.grouped)
            .environment(\.locale, chinese)
            .transaction { $0.animation = nil }
        )
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 600, height: 180),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil
            window.close()
        }
        NSApp.updateWindows()
        host.layoutSubtreeIfNeeded()
        window.display()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        let bytes = try XCTUnwrap(bitmap.bitmapData)
        let count = bitmap.bytesPerRow * bitmap.pixelsHigh
        bytes.initialize(repeating: 0, count: count)
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let pixels = Data(bytes: bytes, count: count)
        XCTAssertGreaterThan(Set(pixels).count, 8, "\(option.title): native content must render before comparison")
        return pixels
    }
}
