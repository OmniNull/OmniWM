// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
import OmniWMIPC

extension ActionCatalog {
    static func appendSystemBindings(_ specs: inout [ActionSpec]) {
        specs.append(contentsOf: IPCSystemCommand.allCases.map { $0.actionSpec() })
    }
}

extension IPCSystemCommand {
    func actionDisplayName() -> String {
        switch self {
        case .emptyTrash: "Empty Home Trash"
        case .lockScreen: "Lock Screen"
        case .sleep: "Sleep"
        case .logOut: "Log Out"
        case .restart: "Restart"
        case .shutDown: "Shut Down"
        }
    }

    func actionSpec() -> ActionSpec {
        ActionCatalog.action(
            id: actionID,
            command: .system(self),
            category: .system,
            binding: .unassigned,
            keywords: keywords
        )
    }

    private var actionID: String {
        switch self {
        case .emptyTrash: "emptyTrash"
        case .lockScreen: "lockScreen"
        case .sleep: "sleep"
        case .logOut: "logOut"
        case .restart: "restart"
        case .shutDown: "shutDown"
        }
    }

    private var keywords: [String] {
        switch self {
        case .emptyTrash: ["trash", "delete", "finder", "bin", "clear"]
        case .lockScreen: ["lock", "screen", "secure", "password"]
        case .sleep: ["sleep", "power", "energy"]
        case .logOut: ["log", "logout", "session", "user"]
        case .restart: ["restart", "reboot", "power"]
        case .shutDown: ["shut", "shutdown", "power", "off"]
        }
    }
}
