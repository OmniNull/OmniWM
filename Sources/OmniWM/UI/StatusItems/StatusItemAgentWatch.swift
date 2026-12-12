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

    private struct Source {
        let observer: AXObserver
        let runLoop: CFRunLoop
    }

    private struct Pending {
        var armed = false
        var owners: Set<pid_t> = []
        var changes = Changes()
    }

    private static let layoutNotifications = [kAXLayoutChangedNotification, kAXMovedNotification]
    private static let readoutNotifications = [kAXTitleChangedNotification, kAXValueChangedNotification]

    private let source = Mutex<Source?>(nil)
    private let pending = Mutex(Pending())
    private let onChange: @Sendable () -> Void

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
    }

    func arm(agent: pid_t, readouts: Bool) -> Bool {
        end()
        let armed = source.withLock { source -> Bool in
            var created: AXObserver?
            guard AXObserverCreate(agent, statusItemAgentWatchCallback, &created) == .success,
                  let observer = created
            else { return false }
            let app = MenuBarItemLocator.bounded(AXUIElementCreateApplication(agent))
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            var subscribed = false
            for name in Self.layoutNotifications + (readouts ? Self.readoutNotifications : []) {
                subscribed = AXObserverAddNotification(observer, app, name as CFString, refcon) == .success
                    || subscribed
            }
            guard subscribed, let runLoop = CFRunLoopGetCurrent() else { return false }
            CFRunLoopAddSource(runLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
            source = Source(observer: observer, runLoop: runLoop)
            return true
        }
        if armed { pending.withLock { $0.armed = true } }
        return armed
    }

    func watch(owners: Set<pid_t>) {
        pending.withLock { $0.owners = owners }
    }

    func takeChanges() -> Changes {
        pending.withLock { state in
            let changes = state.changes
            state.changes = Changes()
            return changes
        }
    }

    func end() {
        pending.withLock { $0 = Pending(owners: $0.owners) }
        source.withLock { source in
            guard let ended = source else { return }
            CFRunLoopRemoveSource(ended.runLoop, AXObserverGetRunLoopSource(ended.observer), .defaultMode)
            source = nil
        }
    }

    fileprivate func note(_ notification: String, owner: pid_t?) {
        let schedule = pending.withLock { state -> Bool in
            guard state.armed else { return false }
            let idle = state.changes.isEmpty
            switch notification {
            case kAXTitleChangedNotification,
                 kAXValueChangedNotification:
                guard let owner, state.owners.contains(owner) else { return false }
                state.changes.owners.insert(owner)
            default:
                state.changes.layout = true
            }
            return idle
        }
        if schedule { onChange() }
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
