// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
enum SystemCommandPrompt {
    static let confirmTitle = "Empty Trash"
    static let cancelTitle = "Cancel"

    static func confirmEmptyTrash() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Empty Trash?"
        alert.informativeText = "This permanently deletes everything in your Trash. You cannot undo it."
        alert.addButton(withTitle: cancelTitle)
        alert.addButton(withTitle: confirmTitle).keyEquivalent = ""
        return CommandPaletteMarkModal.run(alert) == .alertSecondButtonReturn
    }
}
