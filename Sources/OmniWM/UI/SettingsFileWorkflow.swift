// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension NSWorkspace {
    func sourceEditor(for url: URL) -> URL? {
        urlForApplication(toOpen: url) ?? urlForApplication(toOpen: .plainText)
    }

    func editSource(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path),
              let editor = sourceEditor(for: url) else { return false }
        open([url], withApplicationAt: editor, configuration: OpenConfiguration()) { _, error in
            guard let error else { return }
            Task { @MainActor in NSApp.presentError(error) }
        }
        return true
    }
}

enum SettingsFileAction {
    case reveal
    case open
}

@MainActor
enum SettingsFileWorkflow {
    static func perform(
        _ action: SettingsFileAction,
        settings: SettingsStore,
        openFile: (URL) -> Bool = { NSWorkspace.shared.editSource($0) },
        revealFile: ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    ) throws -> SettingsFileStatus {
        try settings.ensureSettingsFileAvailable()
        let targetURL = settings.settingsFileURL

        switch action {
        case .reveal:
            revealFile([targetURL])
            return .revealed
        case .open:
            guard openFile(targetURL) else {
                throw CocoaError(.fileNoSuchFile)
            }
            return .opened
        }
    }
}

enum SettingsFileStatus: Equatable {
    case revealed
    case opened
    case error(String)

    var message: String {
        switch self {
        case .revealed: "Settings file revealed in Finder"
        case .opened: "Settings file opened"
        case let .error(msg): "Error: \(msg)"
        }
    }

    var icon: String {
        switch self {
        case .opened,
             .revealed: "checkmark.circle.fill"
        case .error: "xmark.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .opened,
             .revealed: .green
        case .error: .red
        }
    }
}
