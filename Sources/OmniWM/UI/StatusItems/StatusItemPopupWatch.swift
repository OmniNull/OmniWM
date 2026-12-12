// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Synchronization

struct StatusItemWindows {
    var windows: @MainActor (pid_t) async -> [UInt32: Bool]
    var info: @MainActor (UInt32) -> WindowServerInfo?
    var subscribe: @MainActor ([UInt32]) -> Bool
    var unsubscribe: @MainActor ([UInt32]) -> Void
    var observe: @MainActor (@escaping @MainActor (CGSWindowEvent, UInt64) -> Void) -> (@MainActor () -> Void)
    var move: @MainActor (StatusItemPopupWatch.Move) async -> Void
    var sequence: @Sendable () -> UInt64
    var shown: @Sendable (UInt32, pid_t) -> Bool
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
        let shown: @Sendable (UInt32, pid_t) -> Bool

        var isWritable: Bool {
            shown(window, pid) && token.isCurrent
        }
    }

    private struct Candidate {
        let window: UInt32
        let movable: Bool
        let sequence: UInt64
    }

    let pid: pid_t
    private let windows: StatusItemWindows
    private let placement: StatusItemPopoverAnchor.Placement?
    private let menu: MenuBarMenuWatch
    private let token = StatusItemPopupMoveToken()
    private var hidden: Set<UInt32> = []
    private var shownBefore: Set<UInt32> = []
    private var created: [UInt32: Bool] = [:]
    private var subscribed: [UInt32] = []
    private var tracksHidden = false
    private var popup: UInt32?
    private var press: MenuBarItemDispatch?
    private var pressed = false
    private var candidate: Candidate?
    private var item: CGRect?
    private var moving: Task<Void, Never>?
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
        stopObserving = windows.observe { [weak self] in self?.handle($0, $1) }
    }

    func beginPress(at item: CGRect) -> MenuBarItemDispatch {
        let press = MenuBarItemDispatch(sequence: windows.sequence)
        self.press = press
        self.item = item
        pressed = false
        return press
    }

    func pressSucceeded() {
        pressed = true
        dropStaleCandidate()
        guard let candidate else { return }
        self.candidate = nil
        accept(candidate.window, movable: candidate.movable)
    }

    func pressRefused() {
        press = nil
        candidate = nil
    }

    func settled() async {
        await moving?.value
    }

    func end() {
        token.invalidate()
        stopObserving?()
        stopObserving = nil
        windows.unsubscribe(subscribed)
        subscribed = []
    }

    private func handle(_ event: CGSWindowEvent, _ sequence: UInt64) {
        switch event {
        case let .created(window, _):
            guard press?.admits(sequence) == true, created[window] == nil, !shownBefore.contains(window),
                  !hidden.contains(window),
                  let info = windows.info(window), info.pid == pid
            else { return }
            let tracked = windows.subscribe([window])
            subscribed.append(window)
            created[window] = tracked
            if info.hasVisibleAttribute { consider(window, info, movable: tracked, sequence: sequence) }
        case let .visibilityChanged(window, true):
            guard press?.admits(sequence) == true,
                  let movable = hidden.contains(window) ? tracksHidden : created[window] else { return }
            consider(window, windows.info(window), movable: movable, sequence: sequence)
        case let .visibilityChanged(window, false),
             let .destroyed(window, _),
             let .closed(window):
            if window == candidate?.window { candidate = nil }
            guard window == popup else { return }
            token.invalidate()
            menu.windowDismissed()
        default:
            break
        }
    }

    private func dropStaleCandidate() {
        if let candidate, press?.admits(candidate.sequence) != true { self.candidate = nil }
    }

    private func consider(_ window: UInt32, _ info: WindowServerInfo?, movable: Bool, sequence: UInt64) {
        dropStaleCandidate()
        guard let info, let item, Self.isPopupSurface(info), Self.isAnchored(info.frame, to: item),
              window != popup, window != candidate?.window
        else { return }
        guard popup == nil, candidate == nil else { return token.invalidate() }
        if pressed {
            accept(window, movable: movable)
        } else {
            candidate = Candidate(window: window, movable: movable, sequence: sequence)
        }
    }

    private func accept(_ window: UInt32, movable: Bool) {
        popup = window
        let shown = windows.shown
        if movable, let placement, token.isCurrent {
            let move = Move(pid: pid, window: window, placement: placement, token: token, shown: shown)
            let apply = windows.move
            moving = Task { await apply(move) }
        }
        menu.windowShown { [pid] in shown(window, pid) }
    }

    nonisolated static func isPopupSurface(_ info: WindowServerInfo) -> Bool {
        info.level > CGWindowLevelForKey(.normalWindow) || info.hasParentWindow || info.hasPreventsActivationTag
    }

    nonisolated static func isAnchored(_ frame: CGRect, to item: CGRect) -> Bool {
        frame.minX <= item.midX && item.midX <= frame.maxX
            && frame.minY >= item.minY && frame.minY <= item.maxY + item.height
    }
}

extension StatusItemWindows {
    @MainActor
    static func live(controller: WMController, service: MenuBarItemService) -> StatusItemWindows {
        StatusItemWindows(
            windows: { pid in await service.perform { _ in StatusItemPopupWatch.windows(of: pid) } ?? [:] },
            info: { SkyLight.shared.queryWindowInfo($0) },
            subscribe: { [weak controller] in
                controller?.axEventHandler.retainPreparedWindowSubscriptions($0) == true
            },
            unsubscribe: { [weak controller] in controller?.axEventHandler.releasePreparedWindowSubscriptions($0) },
            observe: { observer in
                CGSEventObserver.shared.windowEventObserver = observer
                return { CGSEventObserver.shared.windowEventObserver = nil }
            },
            move: { move in _ = await service.perform { _ in StatusItemPopoverAnchor.move(move) } },
            sequence: { EventIntake.currentSeq() },
            shown: StatusItemPopoverAnchor.isShown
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
