// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMIPC

extension StatusMenuModel {
    var keyboardModeKind: KeyboardModeKind {
        controller?.keyboardModeKind ?? .normal
    }

    var keyboardModeNotice: StatusMenuNotice? {
        let (title, button): (String, String)
        switch keyboardModeKind {
        case .normal: return nil
        case .paused: (title, button) = ("Shortcuts are paused", "Resume")
        case .prefix: (title, button) = ("Waiting for the next key", "Cancel")
        case .window: (title, button) = ("Window Mode is on", "Leave")
        case .named: (title, button) = ("\(controller?.keyboardModeName ?? "Key") Mode is on", "Leave")
        }
        return StatusMenuNotice(
            title: title, icon: keyboardModeKind == .paused ? "pause.fill" : "keyboard", button: button,
            tint: keyboardModeKind == .paused ? .orange : .mint, action: leaveKeyboardMode
        )
    }

    func leaveKeyboardMode() {
        _ = controller?.performKeyboardModeCommand(.exit)
    }
}
