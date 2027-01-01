// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Carbon
import Foundation

extension ShellNotificationAccessibility.Session {
    func showCenter() -> ShellNotificationActionOutcome {
        defer {
            stopObserving()
            releaseMenuBar()
        }
        do {
            enter("center")
            if #available(macOS 27.2, *) {
                try observe()
                guard try !retryAX({ try snapshot(includeItems: false).history }) else { return .dispatched }
                _ = try openHistory()
            } else {
                guard try !snapshot(includeItems: false).history else { return .dispatched }
                try pressClock(opening: true)
            }
            return .dispatched
        } catch let error as ShellNotificationAccessibility.ActionFailure {
            return error.outcome
        } catch {
            return .failed
        }
    }

    func openHistory() throws -> AXUIElement {
        if #available(macOS 27.2, *) {
            return try clickClock()
        }
        try pressClock(opening: true)
        didDispatchHistoryOpen = true
        return try waitForOpenedHistory()
    }

    func closeHistory() throws {
        guard #available(macOS 27.2, *) else {
            try pressClock(opening: false)
            return
        }
        guard CGPreflightPostEventAccess() else {
            throw ShellNotificationAccessibility.ActionFailure(outcome: .denied)
        }
        let key = CGKeyCode(kVK_Escape)
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false)
        else { throw ShellNotificationAccessibility.ActionFailure(outcome: .failed) }
        try check(false)
        for event in [down, up] {
            event.flags = []
            event.postToPid(notificationPID)
        }
        trace("native.history.escape")
    }

    private func pressClock(opening: Bool) throws {
        let clock = try clock(checkCancellation: opening)
        try check(opening)
        let result = AXUIElementPerformAction(clock, kAXPressAction as CFString)
        trace(opening ? "native.clock.open" : "native.clock.close", fields: "ax=\(result.rawValue)")
        guard result == .success else { throw ShellNotificationAccessibility.ActionFailure(outcome: .failed) }
    }

    private func clickClock() throws -> AXUIElement {
        guard CGPreflightPostEventAccess() else {
            throw ShellNotificationAccessibility.ActionFailure(outcome: .denied)
        }
        let clock = try clock()
        guard let frame = AXAttributeValue.rectValue(try copy(clock, "AXFrame")),
              frame.size.hasFinitePositiveDimensions(),
              frame.midX.isFinite, frame.midY.isFinite
        else { throw ShellNotificationAccessibility.ActionFailure(outcome: .unavailable) }
        let point = frame.center
        let passThrough = DispatchQueue.main.sync { MousePassThrough(at: point) }
        defer { DispatchQueue.main.sync { passThrough.end() } }
        guard try clockIsReady(clock, at: point),
              !CGEventSource.buttonState(.combinedSessionState, button: .left),
              let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(
                  mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left
              ),
              let up = CGEvent(
                  mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left
              )
        else { throw ShellNotificationAccessibility.ActionFailure(outcome: .unavailable) }
        try check()
        let cursorBeforeClick = CGEvent(source: nil)?.location
        let hardwareMoveCount = CGEventSource.counterForEventType(.hidSystemState, eventType: .mouseMoved)
        defer {
            if let cursorBeforeClick, let cursor = CGEvent(source: nil)?.location,
               cursor.distanceSquared(to: point) <= 2,
               CGEventSource.counterForEventType(.hidSystemState, eventType: .mouseMoved) == hardwareMoveCount
            {
                CGWarpMouseCursorPosition(cursorBeforeClick)
            }
        }
        // The clock's AXPress skips ControlCenter's mouse-down path on macOS 27.2.
        post(down, up, from: source)
        didDispatchHistoryOpen = true
        trace("native.clock.click")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { passThrough.end() }
        return try waitForOpenedHistory()
    }

    private func post(_ down: CGEvent, _ up: CGEvent, from source: CGEventSource) {
        source.localEventsSuppressionInterval = 0
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cghidEventTap)
        }
    }

    private func clockIsReady(_ clock: AXUIElement, at point: CGPoint) throws -> Bool {
        let first = try waitForRoute(to: clock, at: point, within: 0.25) { $0 != .undecided }
        trace("native.clock.first", fields: "route=\(first)")
        return try first == .clock || revealMenuBar(clock, at: point)
    }

    private func waitForOpenedHistory() throws -> AXUIElement {
        // A cancelled action still needs the window identity to restore the panel it opened.
        try waitUntil(checkCancellation: false) {
            try snapshot(includeItems: false, checkCancellation: false).historyWindow
        }
    }

    private func waitForRoute(
        to clock: AXUIElement, at point: CGPoint, within duration: TimeInterval, until isSettled: (ClockRoute) -> Bool
    ) throws -> ClockRoute {
        let deadline = ProcessInfo.processInfo.systemUptime + duration
        return try waitUntil(retryInterval: SkyLightWindowRouting.retryInterval) {
            let route = route(to: clock, at: point)
            return isSettled(route) || ProcessInfo.processInfo.systemUptime >= deadline ? route : nil
        }
    }

    // An auto-hidden menu bar keeps the clock off screen, so a click would land on whatever is below it.
    private func revealMenuBar(_ clock: AXUIElement, at point: CGPoint) throws -> Bool {
        guard !holdsMenuBarAccess else { return false }
        let access = menuBarAccess
        holdsMenuBarAccess = DispatchQueue.main.sync { access(true) }
        trace("native.menuBar.reveal", fields: "held=\(holdsMenuBarAccess)")
        guard holdsMenuBarAccess else { return false }
        return try waitForRoute(to: clock, at: point, within: 1) { $0 == .clock } == .clock
    }

    func releaseMenuBar() {
        guard holdsMenuBarAccess else { return }
        holdsMenuBarAccess = false
        let access = menuBarAccess
        let restored = DispatchQueue.main.sync { access(false) }
        trace("native.menuBar.release", fields: "restored=\(restored)")
    }

    enum ClockRoute {
        case clock
        case elsewhere
        case undecided
    }

    func route(to clock: AXUIElement, at point: CGPoint) -> ClockRoute {
        guard let routing = SkyLightWindowRouting.live else { return .undecided }
        return Self.route(through: routing.receivers(at: point), menuBarAgent: menuPID) {
            var hit: AXUIElement?
            return AXUIElementCopyElementAtPosition(menu, Float(point.x), Float(point.y), &hit) == .success
                && hit == clock
        }
    }

    static func route(
        through receivers: some Sequence<pid_t?>, menuBarAgent: pid_t, showsClock: () -> Bool
    ) -> ClockRoute {
        var route = ClockRoute.undecided
        for pid in receivers {
            if pid == menuBarAgent { return showsClock() ? .clock : .undecided }
            guard let pid, pid != getpid() else { break }
            route = .elsewhere
        }
        return route
    }
}
