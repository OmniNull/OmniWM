// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Synchronization

struct StatusItemWindows {
    var windows: @MainActor (pid_t) async -> [UInt32: Bool]
    var owner: @MainActor (UInt32) -> pid_t?
    var subscribe: @MainActor ([UInt32]) -> Bool
    var unsubscribe: @MainActor ([UInt32]) -> Void
    var observe: @MainActor (@escaping @MainActor (CGSWindowEvent) -> Void) -> (@MainActor () -> Void)
    var move: @MainActor (StatusItemPopupWatch.Move) -> Void
}

final class StatusItemPopupMoveToken: Sendable {
    private let current = Mutex(true)

    var isCurrent: Bool {
        current.withLock { $0 }
    }

    func invalidate() {
        current.withLock { $0 = false }
    }
}

@MainActor
final class StatusItemPopupWatch {
    struct Move: Sendable {
        let pid: pid_t
        let window: UInt32
        let placement: StatusItemPopoverAnchor.Placement
        let token: StatusItemPopupMoveToken
    }

    let pid: pid_t
    private let windows: StatusItemWindows
    private let placement: StatusItemPopoverAnchor.Placement?
    private let menu: MenuBarMenuWatch
    private let token = StatusItemPopupMoveToken()
    private var hidden: Set<UInt32> = []
    private var shownBefore: Set<UInt32> = []
    private var subscribed: [UInt32] = []
    private var tracksHidden = false
    private var pressed = false
    private var popup: UInt32?
    private var stopObserving: (@MainActor () -> Void)?

    init(
        pid: pid_t,
        placement: StatusItemPopoverAnchor.Placement?,
        menu: MenuBarMenuWatch,
        windows: StatusItemWindows
    ) {
        self.pid = pid
        self.placement = placement
        self.menu = menu
        self.windows = windows
    }

    func arm() async {
        let snapshot = await windows.windows(pid)
        guard stopObserving == nil, token.isCurrent else { return }
        for (window, onScreen) in snapshot {
            if onScreen { shownBefore.insert(window) } else { hidden.insert(window) }
        }
        subscribed = Array(hidden)
        tracksHidden = windows.subscribe(subscribed)
        stopObserving = windows.observe { [weak self] in self?.handle($0) }
    }

    func pressSent() {
        pressed = true
    }

    func end() {
        token.invalidate()
        stopObserving?()
        stopObserving = nil
        windows.unsubscribe(subscribed)
        subscribed = []
    }

    private func handle(_ event: CGSWindowEvent) {
        switch event {
        case let .created(window, _):
            guard pressed, popup == nil, !shownBefore.contains(window), !hidden.contains(window),
                  windows.owner(window) == pid
            else { return }
            let tracked = windows.subscribe([window])
            subscribed.append(window)
            show(window, movable: tracked)
        case let .visibilityChanged(window, true):
            guard pressed, popup == nil, hidden.contains(window) else { return }
            show(window, movable: tracksHidden)
        case let .visibilityChanged(window, false),
             let .destroyed(window, _),
             let .closed(window):
            guard window == popup else { return }
            token.invalidate()
            menu.windowDismissed()
        default:
            break
        }
    }

    private func show(_ window: UInt32, movable: Bool) {
        popup = window
        if movable, let placement, token.isCurrent {
            windows.move(Move(pid: pid, window: window, placement: placement, token: token))
        }
        menu.windowShown()
    }
}

extension StatusItemWindows {
    @MainActor
    static func live(controller: WMController, service: MenuBarItemService) -> StatusItemWindows {
        StatusItemWindows(
            windows: { pid in await service.perform { _ in StatusItemPopupWatch.windows(of: pid) } ?? [:] },
            owner: { SkyLight.shared.queryWindowInfo($0)?.pid },
            subscribe: { [weak controller] in
                controller?.axEventHandler.retainPreparedWindowSubscriptions($0) == true
            },
            unsubscribe: { [weak controller] in controller?.axEventHandler.releasePreparedWindowSubscriptions($0) },
            observe: { observer in
                CGSEventObserver.shared.windowEventObserver = observer
                return { CGSEventObserver.shared.windowEventObserver = nil }
            },
            move: { move in service.post { StatusItemPopoverAnchor.move(move) } }
        )
    }
}

extension StatusItemPopupWatch {
    nonisolated static func windows(of pid: pid_t) -> [UInt32: Bool] {
        let raw = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        var windows: [UInt32: Bool] = [:]
        for entry in raw where entry[kCGWindowOwnerPID as String] as? pid_t == pid {
            guard let window = entry[kCGWindowNumber as String] as? UInt32 else { continue }
            windows[window] = entry[kCGWindowIsOnscreen as String] as? Bool == true
        }
        return windows
    }
}
