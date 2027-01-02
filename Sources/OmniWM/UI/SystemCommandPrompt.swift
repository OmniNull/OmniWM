// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
enum SystemCommandPrompt {
    static func confirmEmptyTrash() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Empty your Trash?"
        alert.informativeText = "Everything in it is deleted for good. The Trash of other drives stays as it is."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Empty Trash").keyEquivalent = ""
        return CommandPaletteMarkModal.run(alert) == .alertSecondButtonReturn
    }

    static func reportTrashProblem(_ problem: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Your Trash isn’t empty yet"
        alert.informativeText = problem
        alert.addButton(withTitle: "OK")
        _ = CommandPaletteMarkModal.run(alert)
    }
}
