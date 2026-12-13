// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMIPC

extension StatusMenuModel {
    var keyboardModeKind: KeyboardModeKind {
        controller?.keyboardModeKind ?? .normal
    }

    var leaveKeyboardModeTitle: String? {
        switch keyboardModeKind {
        case .normal: nil
        case .paused: "Resume Shortcuts"
        case .prefix: "Cancel Prefix"
        case .window: "Leave Window Mode"
        case .named: "Leave \(controller?.keyboardModeName ?? "Key") Mode"
        }
    }

    func leaveKeyboardMode() {
        _ = controller?.performKeyboardModeCommand(.exit)
    }
}
