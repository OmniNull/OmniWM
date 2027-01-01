// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import OmniWMIPC

extension WorldStore {
    func applyWindowStateAndRefreshRestoreIntent(
        _ plan: ActionPlan,
        to token: WindowToken,
        monitors: [Monitor]
    ) -> RestoreIntent? {
        applyWindowState(plan, to: token)
        guard let entry = windows.entry(for: token) else { return nil }
        let restoreIntent = StateReducer.restoreIntent(for: entry, monitors: monitors)
        guard entry.restoreIntent != restoreIntent else { return nil }
        setRestoreIntent(restoreIntent, for: token)
        return restoreIntent
    }

    func carryStoredFloatingFrames(from previousMonitors: [Monitor], to monitors: [Monitor]) {
        for monitor in monitors {
            guard let previous = previousMonitors.first(where: { $0.id == monitor.id }),
                  previous.frame.size == monitor.frame.size, previous.frame.origin != monitor.frame.origin
            else { continue }
            let dx = monitor.frame.minX - previous.frame.minX
            let dy = monitor.frame.minY - previous.frame.minY
            for entry in windows.allEntries() where entry.mode == .tiling || entry.hiddenState != nil {
                guard var floatingState = entry.floatingState, floatingState.referenceMonitorId == monitor.id
                else { continue }
                floatingState.lastFrame = floatingState.lastFrame.offsetBy(dx: dx, dy: dy)
                setFloatingState(floatingState, for: entry.token)
                var desiredState = entry.desiredState
                desiredState.floatingFrame = desiredState.floatingFrame?.offsetBy(dx: dx, dy: dy)
                setDesiredState(desiredState, for: entry.token)
            }
        }
    }

    func refreshRestoreIntents(monitors: [Monitor]) {
        for entry in windows.allEntries() {
            setRestoreIntent(StateReducer.restoreIntent(for: entry, monitors: monitors), for: entry.token)
        }
    }

    func refreshWindowMonitorReferences(resolveMonitorId: (WorkspaceDescriptor.ID) -> Monitor.ID?) {
        for entry in windows.allEntries() {
            let currentMonitorId = resolveMonitorId(entry.workspaceId)
            if entry.observedState.monitorId != currentMonitorId {
                var observedState = entry.observedState
                observedState.monitorId = currentMonitorId
                if entry.mode == .floating, case .external = entry.target {
                    observedState.frame = nil
                }
                setObservedState(observedState, for: entry.token)
            }
            if entry.desiredState.monitorId != currentMonitorId {
                var desiredState = entry.desiredState
                desiredState.monitorId = currentMonitorId
                setDesiredState(desiredState, for: entry.token)
            }
        }
    }
}
