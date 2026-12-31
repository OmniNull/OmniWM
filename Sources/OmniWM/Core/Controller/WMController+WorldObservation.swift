// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMIPC

extension WMController {
    func handleSessionStateChanged(surfaceScope: SessionSurfaceInvalidationScope) {
        pruneEdgePictures()
        intentLedger.cancelConfirmedWorkerRaise(unlessFocused: workspaceManager.nativeManagedFocusToken)
        let refreshController = layoutRefreshController
        refreshController.workspaceSwipe.retryDeferredFocusIfNeeded()
        refreshController.slidePictures?.focusChanged()
        retryDeferredNiriFocusWarp()
        axEventHandler.recheckVisibilityAfterFocusLoss()
        if let source = columnModeToast.source,
           workspaceManager.visibleWorkspaceId(on: source.monitorId) != source.workspaceId
        {
            columnModeToast.hide()
        }
        surfaceReconciler.noteSessionStateChanged(surfaceScope)
        if surfaceScope == .full {
            windowSwitcherControllerStorage?.refreshWindows()
        }
        let changeSet = focusNotificationDispatcher.notifyFocusChangesIfNeeded()
        noteFocusForDisplaySettings()
        let selectionChanged = changeSet.workspaceChanged || changeSet.monitorChanged
        if selectionChanged {
            mouseEventHandler.cancelModifierMouseResize(settles: false)
            deferredNativeFullscreenFocus = nil
        }
        if statusBarRefreshIsEnabled {
            refreshStatusBar()
        }
        if let ipcApplicationBridge {
            Task {
                if changeSet.focusChanged {
                    await ipcApplicationBridge.publishEvent(.focus)
                }
                if selectionChanged {
                    await ipcApplicationBridge.publishEvent(.activeWorkspace)
                }
                if changeSet.monitorChanged {
                    await ipcApplicationBridge.publishEvent(.focusedMonitor)
                    await ipcApplicationBridge.publishEvent(.displayChanged)
                }
            }
        }
    }

    func cancelPendingFrameJobsForInvalidation(workspaceId: WorkspaceDescriptor.ID?) {
        var windows: [(pid: pid_t, windowId: Int)] = []
        if let workspaceId {
            workspaceManager.windowQueries.forEachToken(in: workspaceId) { windows.append(($0.pid, $0.windowId)) }
        } else {
            workspaceManager.windowQueries.forEachToken { windows.append(($0.pid, $0.windowId)) }
        }
        guard !windows.isEmpty else { return }
        axManager.cancelPendingFrameJobs(windows, reason: "invalidation")
    }
}
