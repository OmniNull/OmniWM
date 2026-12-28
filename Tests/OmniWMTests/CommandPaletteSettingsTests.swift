// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class CommandPaletteSettingsTests: XCTestCase {
    func testMissingTableTurnsUnifiedSearchOffWithDefaultSearchedModes() throws {
        let decoded = try SettingsLuauFixture.decode(Data(removingCommandPaletteTable().utf8))

        XCTAssertFalse(decoded.commandPalette.unifiedSearch)
        XCTAssertFalse(decoded.commandPalette.openExpanded)
        XCTAssertFalse(decoded.commandPalette.clipboardPasteOnEnter)
        XCTAssertTrue(decoded.commandPalette.disabledModes.isEmpty)
        XCTAssertEqual(decoded.commandPalette.searchedModes, [.windows, .applications, .commands, .files])
    }

    func testRoundTripKeepsUnifiedSearchAndSearchedModeOrder() throws {
        var settings = SettingsExport.defaults()
        settings.commandPalette.unifiedSearch = true
        settings.commandPalette.searchedModes = [.files, .clipboard, .windows]
        settings.commandPalette.openExpanded = true
        settings.commandPalette.clipboardPasteOnEnter = true
        settings.commandPalette.disabledModes = [.applications, .clipboard]

        let decoded = try SettingsLuauFixture.decode(SettingsLuauDocument.initialSource(settings))

        XCTAssertEqual(decoded.commandPalette, settings.commandPalette)
    }

    func testUnknownAndDuplicateSearchedModesAreDropped() throws {
        let source = "return { commandPalette = { unifiedSearch = true, searchedModes = { 'files', 'everything', 'windows', 'files' } } }"

        let decoded = try SettingsLuauFixture.decode(Data(source.utf8))

        XCTAssertTrue(decoded.commandPalette.unifiedSearch)
        XCTAssertEqual(decoded.commandPalette.searchedModes, [.files, .windows])
    }

    @MainActor
    func testSettingsOwnerImportsAndExportsCommandPalette() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: directory.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: directory.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
        var export = SettingsExport.defaults()
        export.commandPalette.unifiedSearch = true
        export.commandPalette.searchedModes = [.menu, .commands]
        export.commandPalette.openExpanded = true
        export.commandPalette.clipboardPasteOnEnter = true
        export.commandPalette.disabledModes = [.commands, .files]

        settings.applyExport(export)

        XCTAssertEqual(settings.commandPalette.export(), export.commandPalette)
        XCTAssertEqual(settings.toExport().commandPalette, export.commandPalette)
    }

    private func removingCommandPaletteTable() throws -> String {
        var fields = try SettingsLuauFixture.fields()
        fields.removeValue(forKey: "commandPalette")
        return String(decoding: SettingsLuauFixture.source(fields), as: UTF8.self)
    }
}
