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
        var passThrough = DispatchQueue.main.sync { ClockPassThrough.begin(at: point) }
        defer {
            if let passThrough { DispatchQueue.main.sync { passThrough.end(reason: "completion") } }
        }
        let clockReady = try uncoverClock(clock, at: point, passThrough: &passThrough)
        guard clockReady,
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
        if let passThrough {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                passThrough.end(reason: "deadline")
            }
        }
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

    private func uncoverClock(
        _ clock: AXUIElement, at point: CGPoint, passThrough: inout ClockPassThrough?
    ) throws -> Bool {
        let hit = try waitForClock(clock, at: point, within: passThrough == nil ? 0 : 0.25)
        trace("native.clock.first", fields: "hit=\(hit)")
        if hit { return true }
        if ownWindowMayBeAtPoint(point) {
            let held = passThrough
            let expanded = DispatchQueue.main.sync {
                ClockPassThrough.begin(at: point, includingTransparentContent: true, extending: held)
            }
            if let expanded {
                passThrough = expanded
                let uncovered = try waitForClock(clock, at: point, within: 0.25)
                trace("native.clock.expanded", fields: "hit=\(uncovered)")
                if uncovered { return true }
            }
        }
        return try revealMenuBar(clock, at: point)
    }

    private func waitForOpenedHistory() throws -> AXUIElement {
        // A cancelled action still needs the window identity to restore the panel it opened.
        try waitUntil(checkCancellation: false) {
            try snapshot(includeItems: false, checkCancellation: false).historyWindow
        }
    }

    private func waitForClock(_ clock: AXUIElement, at point: CGPoint, within duration: TimeInterval) throws -> Bool {
        // WindowServer can take a moment to update the hit target after changing a panel's mouse routing.
        let hitDeadline = ProcessInfo.processInfo.systemUptime + duration
        return try waitUntil {
            if self.clockIsAtPoint(clock, point: point) { return true }
            return ProcessInfo.processInfo.systemUptime >= hitDeadline ? false : nil
        }
    }

    // An auto-hidden menu bar keeps the clock off screen, so a click would land on whatever is below it.
    private func revealMenuBar(_ clock: AXUIElement, at point: CGPoint) throws -> Bool {
        guard !holdsMenuBarAccess else { return false }
        let access = menuBarAccess
        holdsMenuBarAccess = DispatchQueue.main.sync { access(true) }
        trace("native.menuBar.reveal", fields: "held=\(holdsMenuBarAccess)")
        guard holdsMenuBarAccess else { return false }
        return try waitForClock(clock, at: point, within: 1)
    }

    func releaseMenuBar() {
        guard holdsMenuBarAccess else { return }
        holdsMenuBarAccess = false
        let access = menuBarAccess
        let restored = DispatchQueue.main.sync { access(false) }
        trace("native.menuBar.release", fields: "restored=\(restored)")
    }

    private func ownWindowMayBeAtPoint(_ point: CGPoint) -> Bool {
        var pid: pid_t = 0
        guard let hit = Self.clockHit(at: point), AXUIElementGetPid(hit, &pid) == .success
        else { return true }
        return pid == getpid()
    }

    private func clockIsAtPoint(_ clock: AXUIElement, point: CGPoint) -> Bool {
        guard let hit = Self.clockHit(at: point) else { return false }
        return CFEqual(hit, clock)
    }

    static func clockHit(
        at point: CGPoint,
        using lookup: @Sendable (CGPoint) -> AXUIElement? = systemHit
    ) -> AXUIElement? {
        if Thread.isMainThread { return lookup(point) }
        return DispatchQueue.main.sync { lookup(point) }
    }

    private static func systemHit(at point: CGPoint) -> AXUIElement? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
            == .success else { return nil }
        return hit
    }
}

@MainActor
private final class ClockPassThrough {
    private var panels: [ShellFocusPanel]

    private init(_ panels: [ShellFocusPanel]) {
        self.panels = panels
    }

    static func begin(
        at point: CGPoint, includingTransparentContent: Bool = false, extending held: ClockPassThrough? = nil
    ) -> ClockPassThrough? {
        let panels = ShellFocusPanel.beginMousePassThrough(
            at: point, includingTransparentContent: includingTransparentContent, excluding: held?.panels ?? []
        )
        MouseTrace.record("clock.pass expanded=\(includingTransparentContent) added=\(panels.count)")
        guard !panels.isEmpty else { return nil }
        guard let held else { return ClockPassThrough(panels) }
        held.panels += panels
        return held
    }

    func end(reason: StaticString) {
        let ended = panels
        panels = []
        MouseTrace.record("clock.end reason=\(reason) panels=\(ended.count)")
        ended.forEach { $0.endMousePassThrough() }
    }
}
