// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Dispatch
import Foundation

struct AppAXContextShutdown: Sendable {
    let state: AppAXWindowOperationState
    let axApp: ThreadGuardedValue<AXUIElement>
    let focusedWindowObserver: ThreadGuardedValue<AXObserver?>
    let enhancedUISession: AppAXEnhancedUISession

    func perform() {
        let subscribed = state.subscribedWindows.valueIfExists ?? [:]
        if let obs = state.axObserver.valueIfExists.flatMap({ $0 }) {
            for (_, subscription) in subscribed {
                _ = AppAXContext.removeWindowNotifications(
                    observer: obs,
                    subscription: subscription
                )
            }
            try? AppAXContext.drainPendingNotificationRemovals(
                state.pendingNotificationRemovals,
                observer: obs,
                checkCancellation: {}
            )
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(obs), .defaultMode)
        }
        if let focusObs = focusedWindowObserver.valueIfExists.flatMap({ $0 }) {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(focusObs), .defaultMode)
        }
        if let axAppElement = axApp.valueIfExists {
            enhancedUISession.restoreNow(axApp: axAppElement)
        }
        state.subscribedWindows.destroy()
        state.pendingNotificationRemovals.destroy()
        state.axObserver.destroy()
        focusedWindowObserver.destroy()
        state.windows.destroy()
        axApp.destroy()
        CFRunLoopStop(CFRunLoopGetCurrent())
    }
}
