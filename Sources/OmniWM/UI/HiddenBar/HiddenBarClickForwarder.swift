// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices

@MainActor
final class HiddenBarClickForwarder {
    private static let warpSettleDelay: Duration = .milliseconds(10)
    private static let cursorRestoreDelay: Duration = .milliseconds(50)
    nonisolated static let menuOpenCheckDelay: Duration = .milliseconds(1500)

    var onCursorWarp: ((CGPoint) -> Void)?

    private let itemService: MenuBarItemService
    private let recordsMissingMenus: Bool
    private var diagnosticTask: Task<Void, Never>?
    private var diagnosticGeneration = 0

    init(itemService: MenuBarItemService, recordsMissingMenus: Bool = true) {
        self.itemService = itemService
        self.recordsMissingMenus = recordsMissingMenus
    }

    @discardableResult
    func forward(
        to target: ResolvedMenuBarItem,
        button: CGMouseButton = .left,
        settles: Bool = true,
        dispatched: MenuBarItemDispatch? = nil
    ) async -> Bool {
        diagnosticTask?.cancel()
        diagnosticTask = nil
        diagnosticGeneration += 1
        return if button == .right {
            await postRightClick(to: target, dispatched: dispatched)
        } else {
            await run(target, settles: settles, dispatched: dispatched)
        }
    }

    func cancel() {
        diagnosticGeneration += 1
        diagnosticTask?.cancel()
        diagnosticTask = nil
    }

    private func run(_ target: ResolvedMenuBarItem, settles: Bool, dispatched: MenuBarItemDispatch?) async -> Bool {
        let key = target.key
        let covered = Self.isCoveredByOwnWindow(CGPoint(x: target.bounds.midX, y: target.bounds.midY))
        let candidates: [MenuBarItemActivationCandidate] = NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.bundleIdentifier == key.bundleID,
                  app.processIdentifier == target.pid
            else { return nil }
            return Self.activationCandidate(
                pid: app.processIdentifier,
                covered: covered,
                electron: Self.isElectronApp(app)
            )
        }
        guard !candidates.isEmpty else { return false }

        let activation = await itemService.activate(
            candidates: candidates,
            target: target,
            settles: settles,
            dispatched: dispatched
        )
        guard !Task.isCancelled else { return false }

        switch activation {
        case .axPressed:
            return true
        case let .clickFrame(frame):
            let posted = await postClick(at: frame, dispatched: dispatched)
            if posted, recordsMissingMenus, !Task.isCancelled { scheduleMenuOpenDiagnostic(bundleID: key.bundleID) }
            return posted
        case .unavailable:
            FallbackFiringRecorder.shared.note(.ax, "hiddenBarLocateTimeout")
            return false
        }
    }

    nonisolated static func activationCandidate(
        pid: pid_t,
        covered: Bool,
        electron: Bool
    ) -> MenuBarItemActivationCandidate {
        MenuBarItemActivationCandidate(pid: pid, useAXPress: covered || electron, allowsClick: !covered)
    }

    nonisolated static func isCoveredByOwnWindow(_ point: CGPoint) -> Bool {
        isCoveredByOwnWindow(
            point,
            windows: CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] ?? []
        )
    }

    nonisolated static func isCoveredByOwnWindow(_ point: CGPoint, windows: [[String: Any]]) -> Bool {
        let own = ProcessInfo.processInfo.processIdentifier
        return windows.contains { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == own,
                  let info = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: info)
            else { return false }
            return bounds.contains(point)
        }
    }

    private static func isElectronApp(_ app: NSRunningApplication) -> Bool {
        guard let bundleURL = app.bundleURL else { return false }
        let framework = bundleURL.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
        return FileManager.default.fileExists(atPath: framework.path)
    }

    static func pointerMotionCounts(
        readCounter: (CGEventType) -> UInt32 = { CGEventSource.counterForEventType(.hidSystemState, eventType: $0) }
    ) -> [UInt32] {
        [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged].map(readCounter)
    }

    private func postClick(at frame: CGRect, dispatched: MenuBarItemDispatch?) async -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            FallbackFiringRecorder.shared.note(.input, "hiddenBarClickSourceFailed")
            return false
        }
        let clickPoint = CGPoint(x: frame.midX, y: frame.midY)
        guard let mouseDown = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseDown,
            mouseCursorPosition: clickPoint,
            mouseButton: .left
        ), let mouseUp = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseUp,
            mouseCursorPosition: clickPoint,
            mouseButton: .left
        ) else {
            FallbackFiringRecorder.shared.note(.input, "hiddenBarClickEventFailed")
            return false
        }

        for event in [mouseDown, mouseUp] {
            event.setIntegerValueField(.mouseEventClickState, value: 1)
        }

        let restorePoint = CGEvent(source: nil)?.location
        CGWarpMouseCursorPosition(clickPoint)
        onCursorWarp?(ScreenCoordinateSpace.toAppKit(point: clickPoint))
        try? await Task.sleep(for: Self.warpSettleDelay)
        let posted = !Task.isCancelled
        if posted {
            dispatched?.send()
            mouseDown.post(tap: .cghidEventTap)
            mouseUp.post(tap: .cghidEventTap)
            await Self.awaitPostedEvents()
        }
        if let restorePoint {
            CGWarpMouseCursorPosition(restorePoint)
            onCursorWarp?(ScreenCoordinateSpace.toAppKit(point: restorePoint))
        }
        return posted
    }

    private func postRightClick(to target: ResolvedMenuBarItem, dispatched: MenuBarItemDispatch?) async -> Bool {
        let point = target.bounds.center
        guard point.x.isFinite, point.y.isFinite, target.bounds.size.hasFinitePositiveDimensions(),
              itemService.isRunning, CGPreflightPostEventAccess(),
              let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(
                  mouseEventSource: source,
                  mouseType: .rightMouseDown,
                  mouseCursorPosition: point,
                  mouseButton: .right
              ),
              let up = CGEvent(
                  mouseEventSource: source,
                  mouseType: .rightMouseUp,
                  mouseCursorPosition: point,
                  mouseButton: .right
              )
        else { return false }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(250))
        let panels = ShellFocusPanel.beginMousePassThrough(at: point)
        defer { panels.forEach { $0.endMousePassThrough() } }
        guard await itemService.isHitTarget(target, before: deadline, retrying: !panels.isEmpty), !Task.isCancelled,
              itemService.isRunning, !CGEventSource.buttonState(.combinedSessionState, button: .left),
              !CGEventSource.buttonState(.combinedSessionState, button: .right) else { return false }
        let previous = CGEvent(source: nil)?.location
        let motionCounts = Self.pointerMotionCounts()
        source.localEventsSuppressionInterval = 0
        dispatched?.send()
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(CGMouseButton.right.rawValue))
            event.post(tap: .cghidEventTap)
        }
        await Self.awaitPostedEvents()
        if let previous, let cursor = CGEvent(source: nil)?.location, cursor.distanceSquared(to: point) <= 2,
           Self.pointerMotionCounts() == motionCounts, NSEvent.pressedMouseButtons == 0
        {
            CGWarpMouseCursorPosition(previous)
            onCursorWarp?(ScreenCoordinateSpace.toAppKit(point: previous))
        }
        return true
    }

    private static func awaitPostedEvents() async {
        await Task { try? await Task.sleep(for: cursorRestoreDelay) }.value
    }

    private func scheduleMenuOpenDiagnostic(bundleID: String) {
        diagnosticTask?.cancel()
        diagnosticGeneration += 1
        let generation = diagnosticGeneration
        diagnosticTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.menuOpenCheckDelay)
            guard let self, !Task.isCancelled, generation == diagnosticGeneration else { return }
            let ownerPIDs = Set(
                NSWorkspace.shared.runningApplications.compactMap { app in
                    app.bundleIdentifier == bundleID ? app.processIdentifier : nil
                }
            )
            let menuOpen = await itemService.isMenuOpen(ownerPIDs: ownerPIDs)
            guard !Task.isCancelled, generation == diagnosticGeneration else { return }
            if menuOpen == false {
                FallbackFiringRecorder.shared.note(.input, "hiddenBarClickNoMenu")
            }
            if generation == diagnosticGeneration {
                diagnosticTask = nil
            }
        }
    }
}
