// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class BarOptionTests: XCTestCase {
    func testOnlyAWidgetWithAPanelCanBeTheFirstInANewDrawer() {
        let name = "weather"
        let drawer = NewDrawer(widget: name)
        XCTAssertEqual(drawer.availableWidget(in: [name: .available]), name)
        XCTAssertNil(drawer.availableWidget(in: [:]))
        XCTAssertNil(drawer.availableWidget(in: [name: .missing]))
        XCTAssertNil(drawer.availableWidget(in: [name: .failed("The widget failed to load.")]))
    }

    func testWidgetTextChecksTheLengthOfEveryLineAndTheNumberOfLines() {
        let line = "London", limit = line.count
        let valid = Array(repeating: line, count: ShellComponentOption.listLimit).joined(separator: "\n")
        XCTAssertNil(ShellOptionText.problem(in: line, isLong: false, limit: limit))
        XCTAssertNil(ShellOptionText.problem(in: valid, isLong: true, limit: limit))
        XCTAssertNotNil(ShellOptionText.problem(in: line + "!", isLong: false, limit: limit))
        XCTAssertNotNil(ShellOptionText.problem(in: valid + "!", isLong: true, limit: limit))
        XCTAssertNotNil(ShellOptionText.problem(in: valid + "\n" + line, isLong: true, limit: limit))
    }
}

@MainActor
extension ShellDesktopEditorTests {
    func testUndoOfFirstWeatherLocationRestoresNoLocation() async throws {
        let fixture = try await fixture()
        let editor = fixture.editor, undo = SettingsUndo()
        let context = SettingsControlContext(settings: editor.settings, controller: editor.controller, undo: undo)
        try await fixture.configuration.setWeather(nil as ShellWeatherChoice.Stored?)
        await editor.loadWeather()
        let initial = try XCTUnwrap(editor.weatherPlace)
        XCTAssertFalse(initial.valid)
        let city = "Toronto"
        context.choose(city, in: editor.weatherField(initial).map(\.city))
        let saved = await editor.writes.drain()
        XCTAssertTrue(saved)
        let place = try await fixture.configuration.sharedWeather()
        XCTAssertEqual(place?.place, .city(city))
        undo.undo()
        await editor.flush()
        let after = try await fixture.configuration.sharedWeather()
        XCTAssertNil(after)
        XCTAssertEqual(editor.weatherPlace, initial)
    }
}
