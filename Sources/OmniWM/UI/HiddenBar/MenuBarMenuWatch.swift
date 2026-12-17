// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Synchronization

final class MenuBarMenuWatch: Sendable {
    static let appearBound = HiddenBarClickForwarder.menuOpenCheckDelay
    static let windowBound = HiddenBarMenuGuardPolicy.menuGuardWatchdogDuration

    private enum Opened {
        case nothing
        case menus(Int)
        case window(@Sendable () -> Bool)
    }

    private struct State {
        var observer: AXObserver?
        var runLoop: CFRunLoop?
        var deadline: CFRunLoopTimer?
        var opened = Opened.nothing
        var ended = false
    }

    let opened: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private let state = Mutex(State())

    init() {
        (opened, continuation) = AsyncStream.makeStream()
    }

    func arm(pid: pid_t) -> Bool {
        state.withLock { state in
            var created: AXObserver?
            guard !state.ended, AXObserverCreate(pid, menuBarMenuWatchCallback, &created) == .success,
                  let observer = created
            else { return false }
            let app = MenuBarItemLocator.bounded(AXUIElementCreateApplication(pid))
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            func subscribe(_ name: String) -> Bool {
                AXObserverAddNotification(observer, app, name as CFString, refcon) == .success
            }
            guard subscribe(kAXMenuClosedNotification), subscribe(kAXMenuOpenedNotification) else { return false }
            let runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(runLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
            state.observer = observer
            state.runLoop = runLoop
            return true
        }
    }

    func bound() {
        state.withLock { state in
            guard !state.ended, case .nothing = state.opened else { return }
            state.deadline = replace(state.deadline, with: Self.appearBound, on: state.runLoop)
        }
    }

    var observedMenu: Bool {
        state.withLock {
            if case .menus = $0.opened { return true }
            return false
        }
    }

    func menuOpened() {
        let first = state.withLock { state -> Bool in
            guard !state.ended else { return false }
            switch state.opened {
            case .nothing:
                state.opened = .menus(1)
                state.deadline = replace(state.deadline, with: nil, on: state.runLoop)
                return true
            case let .menus(count):
                state.opened = .menus(count + 1)
            case .window:
                break
            }
            return false
        }
        if first { continuation.yield() }
    }

    func menuClosed() {
        let closed = state.withLock { state -> Bool in
            guard !state.ended, case let .menus(count) = state.opened else { return false }
            state.opened = .menus(count - 1)
            return count == 1
        }
        if closed { end() }
    }

    func windowShown(while isOpen: @escaping @Sendable () -> Bool) {
        let first = state.withLock { state -> Bool in
            guard !state.ended, case .nothing = state.opened else { return false }
            state.opened = .window(isOpen)
            state.deadline = replace(state.deadline, with: Self.windowBound, on: state.runLoop)
            return true
        }
        if first { continuation.yield() }
    }

    @discardableResult
    func expire() -> Bool {
        let isOpen = state.withLock { state -> (@Sendable () -> Bool)? in
            guard !state.ended, case let .window(isOpen) = state.opened else { return nil }
            return isOpen
        }
        guard let isOpen, isOpen() else {
            end()
            return false
        }
        return state.withLock { state in
            guard !state.ended else { return false }
            state.deadline = replace(state.deadline, with: Self.windowBound, on: state.runLoop)
            return true
        }
    }

    func windowDismissed() {
        let closed = state.withLock { state -> Bool in
            guard !state.ended, case .window = state.opened else { return false }
            return true
        }
        if closed { end() }
    }

    func end() {
        state.withLock { state in
            guard !state.ended else { return }
            state.ended = true
            if let deadline = state.deadline { CFRunLoopTimerInvalidate(deadline) }
            if let observer = state.observer, let runLoop = state.runLoop {
                CFRunLoopRemoveSource(runLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
            }
            state.deadline = nil
            state.observer = nil
        }
        continuation.finish()
    }

    private func replace(
        _ deadline: CFRunLoopTimer?,
        with bound: Duration?,
        on runLoop: CFRunLoop?
    ) -> CFRunLoopTimer? {
        if let deadline { CFRunLoopTimerInvalidate(deadline) }
        guard let bound, let runLoop else { return nil }
        let timer = CFRunLoopTimerCreateWithHandler(
            kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + bound / .seconds(1), 0, 0, 0
        ) { [weak self] _ in
            self?.expire()
        }
        CFRunLoopAddTimer(runLoop, timer, .defaultMode)
        return timer
    }
}

private func menuBarMenuWatchCallback(
    _: AXObserver,
    _: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let watch = Unmanaged<MenuBarMenuWatch>.fromOpaque(refcon).takeUnretainedValue()
    switch notification as String {
    case kAXMenuOpenedNotification:
        watch.menuOpened()
    case kAXMenuClosedNotification:
        watch.menuClosed()
    default:
        break
    }
}
