// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

public enum IPCSystemCommand: String, CaseIterable, Hashable, Sendable {
    case emptyTrash = "empty-trash"
    case lockScreen = "lock-screen"
    case sleep = "sleep"
    case logOut = "log-out"
    case restart = "restart"
    case shutDown = "shut-down"
}
