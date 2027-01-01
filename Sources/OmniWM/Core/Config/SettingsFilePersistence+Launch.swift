// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension SettingsFilePersistence {
    nonisolated static var fileURL: URL {
        defaultDirectoryURL.appendingPathComponent(fileName, isDirectory: false)
    }

    static func hasSettings(in directory: URL) -> Bool {
        [fileName, TOMLImportLaunch.settingsFileName].contains {
            (try? directory.appendingPathComponent($0).checkResourceIsReachable()) == true
        }
    }

    private static var evaluatedNewDocument: SettingsLuauDocument?

    static func newDocument() throws -> SettingsLuauDocument {
        if let evaluatedNewDocument { return evaluatedNewDocument }
        let document = try SettingsLuauDocument(SettingsLuauDocument.initialSource(SettingsExport.newSetup()))
        evaluatedNewDocument = document
        return document
    }

    static func validate(_ export: SettingsExport, monitorProvider: () -> [Monitor]) throws {
        try OverviewInputSettingsValidation.validate(
            mouseButton: export.overview.mouseButton,
            hyperTrigger: export.systemHyperTrigger,
            hotkeyBindings: export.hotkeyBindings
        )
        try GestureSettingsValidation.validate(export, monitorProvider: monitorProvider)
    }
}
