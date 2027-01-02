// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import OmniWMShellCore
import XCTest

@MainActor
final class CommandPaletteStyleTests: XCTestCase {
    private typealias Label = (text: String, frame: CGRect)

    func testEveryStyleShowsTheWholeHintAndCursorInItsTextColor() throws {
        for style in try ShellStyleFixture.names() {
            try withPalette(in: style) { _, shell in
                let input = try XCTUnwrap(input(in: shell.surface.view), style)
                let (field, hint) = try (XCTUnwrap(input.field, style), XCTUnwrap(input.hint, style))
                let text = try XCTUnwrap(field.textColor, style)
                let editor = try XCTUnwrap(field.currentEditor() as? NSTextView, style)
                XCTAssertFalse(hint.isHidden, style)
                XCTAssertEqual(hint.frame, field.frame, style)
                XCTAssertGreaterThanOrEqual(hint.frame.height, try XCTUnwrap(hint.cell).cellSize.height, style)
                var colors: [NSColor?] = []
                field.effectiveAppearance.performAsCurrentDrawingAppearance {
                    colors = [hint.textColor, text, .placeholderTextColor].map { $0?.usingColorSpace(.sRGB) }
                }
                let (shown, wanted) = try (XCTUnwrap(colors[0], style), XCTUnwrap(colors[1], style))
                XCTAssertEqual(shown.redComponent, wanted.redComponent, style)
                XCTAssertEqual(shown.greenComponent, wanted.greenComponent, style)
                XCTAssertEqual(shown.blueComponent, wanted.blueComponent, style)
                XCTAssertEqual(
                    shown.alphaComponent, try wanted.alphaComponent * XCTUnwrap(colors[2], style).alphaComponent, style
                )
                XCTAssertEqual(editor.insertionPointColor, text, style)
            }
        }
    }

    func testTheHintLeavesForTypedAndComposedTextAndComesBack() throws {
        let style = try XCTUnwrap(ShellStyleFixture.names().first)
        try withPalette(in: style) { _, shell in
            let input = try XCTUnwrap(input(in: shell.surface.view))
            let hint = try XCTUnwrap(input.hint)
            let editor = try XCTUnwrap(input.textEditor)
            let whole = NSRange(location: NSNotFound, length: 0)
            editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: whole)
            XCTAssertTrue(input.hasMarkedText)
            XCTAssertTrue(hint.isHidden)
            editor.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: whole)
            XCTAssertFalse(hint.isHidden)
            editor.insertText("a", replacementRange: whole)
            XCTAssertTrue(hint.isHidden)
            editor.deleteBackward(nil)
            XCTAssertFalse(hint.isHidden)
        }
    }

    func testLabelsOfACommandStandSideBySide() throws {
        for style in try ShellStyleFixture.names() {
            try withPalette(in: style) { palette, shell in
                palette.selectMode(.commands)
                var row: ShellCommandPaletteData.Row?
                try awaitPaletteTree(shell) {
                    row = shell.published?.rows.first { $0.badges.count > 1 }
                    return row.flatMap { shell.surface.layout.handle(forKey: $0.id) } != nil
                }
                let handle = try XCTUnwrap(shell.surface.layout.handle(forKey: XCTUnwrap(row).id), style)
                let frame = CGRect(shell.surface.layout.core.absoluteFrame(of: handle))
                let trailing = labels(in: shell, within: frame).filter { $0.frame.minX > frame.midX }
                XCTAssertGreaterThanOrEqual(trailing.count, try XCTUnwrap(row).badges.count, style)
                for (label, next) in zip(trailing, trailing.dropFirst()) {
                    XCTAssertTrue(
                        label.frame.minY < next.frame.maxY && next.frame.minY < label.frame.maxY,
                        "\(style) puts \(label.text) and \(next.text) on different lines"
                    )
                }
            }
        }
    }

    func testMatrixNumbersAreTheShortcuts() throws {
        XCTAssertEqual(try matrixNumbers(disabling: [.clipboard]), [
            .windows: "1", .menu: "2", .commands: "4", .applications: "5", .files: "6"
        ])
        let hyper = KeyBinding(keyCode: UInt32(kVK_ANSI_8), modifiers: KeySymbolMapper.hyperModifiers)
        XCTAssertEqual(
            try matrixNumbers(rebinding: [.windows: hyper, .files: .unassigned]),
            [.windows: "8", .menu: "2", .clipboard: "3", .commands: "4", .applications: "5", .files: "·"]
        )
    }

    private func matrixNumbers(
        disabling modes: [CommandPaletteMode] = [], rebinding keys: [CommandPaletteMode: KeyBinding] = [:]
    ) throws -> [CommandPaletteMode: String] {
        var numbers: [CommandPaletteMode: String] = [:]
        try withPalette(in: "matrix", disabling: modes, rebinding: keys) { _, shell in
            try awaitPaletteTree(shell) {
                shell.surface.layout.handle(forKey: "mode-" + CommandPaletteMode.windows.rawValue) != nil
            }
            for mode in CommandPaletteMode.allCases {
                guard let handle = shell.surface.layout.handle(forKey: "mode-" + mode.rawValue) else { continue }
                let frame = CGRect(shell.surface.layout.core.absoluteFrame(of: handle))
                numbers[mode] = labels(in: shell, within: frame).map(\.text).joined(separator: " ")
            }
        }
        return numbers
    }

    private func withPalette(
        in style: String, disabling modes: [CommandPaletteMode] = [],
        rebinding keys: [CommandPaletteMode: KeyBinding] = [:],
        _ body: (CommandPaletteController, CommandPaletteShellPresenter) throws -> Void
    ) throws {
        let fixture = CommandPaletteFocusFixture()
        defer { fixture.cleanup() }
        let shellDirectory = fixture.controller.workspaceBarManager.shellConfiguration.shellDirectory
        XCTAssertEqual(try ShellStyleFixture.prepare(into: shellDirectory), [])
        XCTAssertTrue(try ShellProfiles.select(style, in: shellDirectory))
        let settings = fixture.controller.settings
        settings.commandPalette.disabledModes = modes
        for (mode, key) in keys {
            let id = try XCTUnwrap(settings.hotkeyBindings.first { $0.command == .paletteShortcut(.mode(mode)) }).id
            settings.updateBinding(for: id, newBinding: key)
        }
        _ = try fixture.show()
        let shell = try XCTUnwrap(fixture.palette.presentation.shell)
        try awaitPaletteTree(shell) {
            guard let placeholder = shell.published?.placeholder, !placeholder.isEmpty else { return false }
            return input(in: shell.surface.view)?.hint?.stringValue == placeholder
        }
        XCTAssertEqual(shell.config.profile, style)
        XCTAssertFalse(shell.fallback, style)
        try body(fixture.palette, shell)
    }

    private func input(in view: NSView) -> ShellTextInput? {
        (view as? ShellInputField)?.owner ?? view.subviews.lazy.compactMap { self.input(in: $0) }.first
    }

    private func labels(in shell: CommandPaletteShellPresenter, within area: CGRect) -> [Label] {
        let layout = shell.surface.layout
        return layout.core.elements { $0.text != 0 }.filter { layout.core.kind(of: $0) == .label }.map {
            (
                shell.surface.text?.string(layout.core.content(of: $0).text) ?? "",
                CGRect(layout.core.absoluteFrame(of: $0))
            )
        }.filter { area.contains($0.frame) }.sorted { $0.frame.minX < $1.frame.minX }
    }
}
