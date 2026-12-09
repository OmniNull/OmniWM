// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension SettingsFilePersistence {
    nonisolated static var fileURL: URL {
        defaultDirectoryURL.appendingPathComponent(fileName, isDirectory: false)
    }

    private static var evaluatedDefaultDocument: SettingsLuauDocument?

    static func defaultDocument() throws -> SettingsLuauDocument {
        if let evaluatedDefaultDocument { return evaluatedDefaultDocument }
        let document = try SettingsLuauDocument(SettingsLuauDocument.initialSource(SettingsExport.defaults()))
        evaluatedDefaultDocument = document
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
