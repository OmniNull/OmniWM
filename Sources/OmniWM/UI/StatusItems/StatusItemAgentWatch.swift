// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Synchronization

final class StatusItemAgentWatch: Sendable {
    struct Changes: Equatable, Sendable {
        var layout = false
        var owners: Set<pid_t> = []

        var isEmpty: Bool {
            !layout && owners.isEmpty
        }
    }

    private struct State {
        var observer: AXObserver?
        var runLoop: CFRunLoop?
        var owners: Set<pid_t> = []
        var pending = Changes()
    }

    private static let notifications = [
        kAXLayoutChangedNotification, kAXMovedNotification, kAXTitleChangedNotification, kAXValueChangedNotification
    ]

    private let state = Mutex(State())
    private let onChange: @Sendable () -> Void

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
    }

    func arm(agent: pid_t) -> Bool {
        state.withLock { state in
            Self.remove(&state)
            var created: AXObserver?
            guard AXObserverCreate(agent, statusItemAgentWatchCallback, &created) == .success,
                  let observer = created
            else { return false }
            let app = MenuBarItemLocator.bounded(AXUIElementCreateApplication(agent))
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            var subscribed = false
            for name in Self.notifications {
                subscribed = AXObserverAddNotification(observer, app, name as CFString, refcon) == .success
                    || subscribed
            }
            guard subscribed else { return false }
            let runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(runLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
            state.observer = observer
            state.runLoop = runLoop
            return true
        }
    }

    func watch(owners: Set<pid_t>) {
        state.withLock { $0.owners = owners }
    }

    func takeChanges() -> Changes {
        state.withLock { state in
            let changes = state.pending
            state.pending = Changes()
            return changes
        }
    }

    func end() {
        state.withLock { Self.remove(&$0) }
    }

    fileprivate func note(_ notification: String, owner: pid_t?) {
        let schedule = state.withLock { state -> Bool in
            guard state.observer != nil else { return false }
            let idle = state.pending.isEmpty
            switch notification {
            case kAXTitleChangedNotification,
                 kAXValueChangedNotification:
                guard let owner, state.owners.contains(owner) else { return false }
                state.pending.owners.insert(owner)
            default:
                state.pending.layout = true
            }
            return idle
        }
        if schedule { onChange() }
    }

    private static func remove(_ state: inout State) {
        if let observer = state.observer, let runLoop = state.runLoop {
            CFRunLoopRemoveSource(runLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        state.observer = nil
        state.runLoop = nil
        state.pending = Changes()
    }
}

private func statusItemAgentWatchCallback(
    _: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    var owner: pid_t = 0
    let known = AXUIElementGetPid(element, &owner) == .success
    Unmanaged<StatusItemAgentWatch>.fromOpaque(refcon).takeUnretainedValue()
        .note(notification as String, owner: known ? owner : nil)
}
