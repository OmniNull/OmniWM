// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices

struct SyntheticPointer {
    let location: @MainActor () -> CGPoint?
    let motion: @MainActor () -> [UInt32]
    let buttonsUp: @MainActor () -> Bool
    let warp: @MainActor (CGPoint) -> Void
    let settle: @MainActor () async -> Void
    let deliver: @MainActor (Int64, () -> Void) async -> Bool

    @MainActor
    func click(at point: CGPoint, tag: Int64, dispatched: MenuBarItemDispatch?, post: () -> Void) async -> Bool {
        let previous = location()
        warp(point)
        let moves = motion()
        await settle()
        guard !Task.isCancelled, isUntouched(at: point, since: moves) else {
            restore(previous, from: point, since: moves)
            return false
        }
        dispatched?.send()
        guard await deliver(tag, post) else { return false }
        restore(previous, from: point, since: moves)
        return true
    }

    @MainActor
    func restore(_ previous: CGPoint?, from point: CGPoint, since moves: [UInt32]) {
        guard let previous, isUntouched(at: point, since: moves) else { return }
        warp(previous)
    }

    @MainActor
    private func isUntouched(at point: CGPoint, since moves: [UInt32]) -> Bool {
        guard let cursor = location() else { return false }
        return cursor.distanceSquared(to: point) <= 2 && motion() == moves && buttonsUp()
    }
}

@MainActor
final class HiddenBarClickForwarder {
    private static let warpSettleDelay: Duration = .milliseconds(10)
    private static let deliveryBound: Duration = .milliseconds(50)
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
        let tag = SyntheticClickAcknowledgement.tag()
        mouseUp.setIntegerValueField(.eventSourceUserData, value: tag)
        return await pointer.click(at: clickPoint, tag: tag, dispatched: dispatched) {
            mouseDown.post(tap: .cghidEventTap)
            mouseUp.post(tap: .cghidEventTap)
        }
    }

    private lazy var pointer = SyntheticPointer(
        location: { CGEvent(source: nil)?.location },
        motion: { HiddenBarClickForwarder.pointerMotionCounts() },
        buttonsUp: { NSEvent.pressedMouseButtons == 0 },
        warp: { [weak self] point in
            CGWarpMouseCursorPosition(point)
            self?.onCursorWarp?(ScreenCoordinateSpace.toAppKit(point: point))
        },
        settle: { try? await Task.sleep(for: HiddenBarClickForwarder.warpSettleDelay) },
        deliver: { tag, post in
            let delivered = await SyntheticClickAcknowledgement.deliver(
                tag, until: { try? await Task.sleep(for: HiddenBarClickForwarder.deliveryBound) }, post: post
            )
            if !delivered { FallbackFiringRecorder.shared.note(.input, "syntheticClickUnacknowledged") }
            return delivered
        }
    )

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
        else {
            MouseTrace.record("menu.right unavailable pid=\(target.pid)")
            return false
        }
        var panels = ShellFocusPanel.beginMousePassThrough(at: point)
        defer { panels.forEach { $0.endMousePassThrough() } }
        guard await isUncovered(target, at: point, holding: &panels), !Task.isCancelled,
              itemService.isRunning, !CGEventSource.buttonState(.combinedSessionState, button: .left),
              !CGEventSource.buttonState(.combinedSessionState, button: .right)
        else {
            MouseTrace.record("menu.right aborted pid=\(target.pid) cancelled=\(Task.isCancelled)")
            return false
        }
        let pointer = pointer
        let previous = pointer.location()
        let motionCounts = pointer.motion()
        source.localEventsSuppressionInterval = 0
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(CGMouseButton.right.rawValue))
        }
        let tag = SyntheticClickAcknowledgement.tag()
        up.setIntegerValueField(.eventSourceUserData, value: tag)
        dispatched?.send()
        MouseTrace.record("menu.right post pid=\(target.pid)")
        let delivered = await pointer.deliver(tag) {
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
        MouseTrace.record("menu.right ack=\(delivered) pid=\(target.pid)")
        guard delivered else { return false }
        pointer.restore(previous, from: point, since: motionCounts)
        return true
    }

    private func isUncovered(
        _ target: ResolvedMenuBarItem,
        at point: CGPoint,
        holding panels: inout [ShellFocusPanel]
    ) async -> Bool {
        let covered = !panels.isEmpty
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(250))
        let hit = await itemService.isHitTarget(target, before: deadline, retrying: covered)
        MouseTrace.record("menu.right first hit=\(hit) panels=\(panels.count) pid=\(target.pid)")
        if hit { return true }
        guard !Task.isCancelled else { return false }
        let framing = ShellFocusPanel.beginMousePassThrough(
            at: point, includingTransparentContent: true, excluding: panels
        )
        panels += framing
        guard !covered || !framing.isEmpty else {
            MouseTrace.record("menu.right noMorePanels pid=\(target.pid)")
            return false
        }
        let uncovered = await itemService.isHitTarget(
            target, before: ContinuousClock.now.advanced(by: .milliseconds(250)), retrying: true
        )
        MouseTrace.record("menu.right expanded hit=\(uncovered) panels=\(panels.count) pid=\(target.pid)")
        return uncovered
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
