// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct BorderBoundsObservation {
    private(set) var token: WindowToken?
    private(set) var revision: UInt64 = 0

    mutating func watch(_ token: WindowToken) -> UInt64 {
        if self.token != token {
            self.token = token
            invalidate()
        }
        return revision
    }

    mutating func windowChanged(_ windowId: Int) {
        if token?.windowId == windowId { invalidate() }
    }

    mutating func applicationChanged(_ pid: pid_t) {
        if token?.pid == pid { invalidate() }
    }

    mutating func invalidate() {
        revision &+= 1
    }
}

struct BorderBoundsRevisions {
    let observed: UInt64
    let written: UInt64
    let model: UInt64

    @MainActor
    init(
        watching token: WindowToken,
        events: borrowing AXEventHandler,
        writes: borrowing AXManager,
        model: borrowing WorkspaceManager
    ) {
        observed = events.borderBoundsObservation.watch(token)
        written = writes.borderBoundsObservation.watch(token)
        self.model = model.borderBoundsObservation.watch(token)
    }
}

struct SettledBorderBounds {
    let token: WindowToken
    let admission: UInt64
    let subscriptionRevision: UInt64
    let geometry: BorderBoundsRevisions
    let frame: CGRect
}

extension SurfaceReconciler {
    func makeBorderWorldView(_ controller: WMController) -> WorldView {
        WorldView(controller: controller, frameRegistrationsAvailableForTesting: frameRegistrationsAvailableForTesting)
    }

    func shouldRefreshCornerRadii(
        for border: DesiredBorderSurface?,
        controller: WMController
    ) -> Bool {
        guard let border,
              let workspaceId = controller.workspaceManager.workspace(for: border.token)
        else { return false }
        return !controller.workspaceManager.animationDriver.hasMotion(in: workspaceId)
            && !controller.axManager.hasPendingFrameWrite(for: border.windowId)
    }

    func invalidateBorderBounds(for windowId: Int) {
        if settledBorderBounds?.token.windowId == windowId {
            settledBorderBounds = nil
        }
        inactiveBorders.invalidateBounds(for: windowId)
    }

    func invalidateBorderBounds() {
        settledBorderBounds = nil
        inactiveBorders.invalidateBounds()
    }

    func handleVerifiedFrameApplySuccess(_ result: AXFrameApplyResult) {
        guard let controller else { return }
        let token = WindowToken(pid: result.pid, windowId: result.windowId)
        guard controller.workspaceManager.borderFocusToken == token
            || controller.drawsInactiveBorders && inactiveBorders.isShown(token)
        else { return }
        noteBorderChanged()
    }
}
