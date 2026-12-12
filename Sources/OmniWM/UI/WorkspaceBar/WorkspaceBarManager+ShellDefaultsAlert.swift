// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WorkspaceBarManager {
    static func presentReplacedShellDefaults(_ backups: [URL]) {
        Log.shell.notice("Replaced edited default shell files; kept \(backups.map(\.lastPathComponent))")
        Task { @MainActor in
            let alert = NSAlert()
            alert.messageText = "OmniWM updated its default shell files"
            alert.informativeText = "Files you had edited in the shell’s default folder were replaced. Your versions are kept next to them with “.edited” in their names."
            alert.addButton(withTitle: "Show in Finder")
            alert.addButton(withTitle: "OK")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting(backups)
            }
        }
    }
}
