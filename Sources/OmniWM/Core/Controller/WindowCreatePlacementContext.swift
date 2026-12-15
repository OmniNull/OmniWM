// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

struct InitialTabAnchor: Equatable {
    let token: WindowToken
    let workspaceId: WorkspaceDescriptor.ID
    var activatingPID: pid_t?
}

struct WindowCreatePlacementContext: Equatable {
    let nativeSpaceMonitorId: Monitor.ID?
    let pendingFocusedWorkspaceId: WorkspaceDescriptor.ID?
    let pendingFocusedMonitorId: Monitor.ID?
    let focusedWorkspaceId: WorkspaceDescriptor.ID?
    let focusedMonitorId: Monitor.ID?
    let interactionWorkspaceId: WorkspaceDescriptor.ID?
    let interactionMonitorId: Monitor.ID?
    let createdAt: Date
    var initialPlacementAnchor: InitialTabAnchor?
}
