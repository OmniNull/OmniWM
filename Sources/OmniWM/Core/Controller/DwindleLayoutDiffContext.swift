// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

struct DwindleLayoutDiffContext {
    let engine: DwindleLayoutEngine
    let workspaceId: WorkspaceDescriptor.ID
    let preferredHideSide: HideSide
    let canRestoreHiddenWorkspaceWindows: Bool
    let scale: CGFloat
    let reassertHidden: Bool
    let pendingParkWindowIds: Set<Int>
    let animationTime: TimeInterval?
    var allowsPostConfirmationReversion = false
}
