// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class NiriSlidePresentation {
    static let restDuration: TimeInterval = 0.2

    private unowned let controller: WMController
    private let ownedWindowRegistry: OwnedWindowRegistry
    let backend: Backend
    private(set) var sessions: [CGDirectDisplayID: NiriSlideSession] = [:]
    private(set) var shortcutModifiers: Set<UInt32> = []
    private var holdsShortcutModifier = false
    private var fingers: (displayId: CGDirectDisplayID, movedAt: TimeInterval?)?
    private var eventMonitors: [Any] = []
    private var removeObservers: () -> Void = {}

    init(controller: WMController, backend: Backend = .live) {
        self.controller = controller
        ownedWindowRegistry = controller.ownedWindowRegistry
        self.backend = backend
        let previews = PreviewCaptureCoordinator.shared
        let pressure = previews.addMemoryPressureObserver { [weak self] isUnderPressure in
            if isUnderPressure { self?.endAll() }
        }
        let permission = ScreenCapturePermissionMonitor.shared.addChangeObserver { [weak self] _ in self?.endAll() }
        removeObservers = {
            previews.removeMemoryPressureObserver(pressure)
            ScreenCapturePermissionMonitor.shared.removeChangeObserver(permission)
        }
        installEventMonitors()
    }

    isolated deinit {
        stop()
    }

    func stop() {
        endAll()
        eventMonitors.forEach(NSEvent.removeMonitor)
        eventMonitors.removeAll()
        removeObservers()
        removeObservers = {}
    }

    private func installEventMonitors() {
        let types: NSEvent.EventTypeMask = [
            .flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown
        ]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: types, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.observe(event) }
        }) { eventMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: types, handler: { [weak self] event in
            self?.observe(event)
            return event
        }) { eventMonitors.append(monitor) }
    }

    private func observe(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            modifiersChanged(event.modifierFlags)
        case .keyDown:
            if event.modifierFlags.isDisjoint(with: [.option, .command, .control]) { showWindows() }
        default:
            showWindows()
        }
    }
}

extension NiriSlidePresentation {
    func setShortcuts(_ bindings: [HotkeyBinding]) {
        shortcutModifiers = Set(bindings.lazy.filter { Self.canMoveColumns($0.command) }.compactMap { binding in
            guard case let .chord(chord) = binding.binding, chord.modifiers != 0 else { return nil }
            return chord.modifiers
        })
    }

    private static func canMoveColumns(_ command: HotkeyCommand) -> Bool {
        switch command {
        case .focus,
             .focusNavigation,
             .move,
             .moveColumn,
             .column: true
        default: false
        }
    }

    func modifiersChanged(_ flags: NSEvent.ModifierFlags) {
        let holds = controller.hotkeysEnabled && shortcutModifiers
            .contains(ModifierFlagMask.carbonModifiers(independent: UInt64(flags.rawValue)))
        guard holds != holdsShortcutModifier else { return }
        holdsShortcutModifier = holds
        if holds, let monitor = controller.monitorForInteraction() {
            prepare(monitor.displayId)
        } else {
            releaseUnheld()
        }
    }

    func fingersArmed(on displayId: CGDirectDisplayID) {
        fingers = (displayId, nil)
        prepare(displayId)
    }

    func fingersReported(moved: Bool, at timestamp: TimeInterval) {
        guard let current = fingers else { return }
        guard !moved, let movedAt = current.movedAt else {
            fingers?.movedAt = timestamp
            return
        }
        guard timestamp - movedAt >= Self.restDuration, let session = sessions[current.displayId],
              session.phase == .sliding
        else { return }
        land(session)
    }

    func fingersLifted() {
        guard fingers != nil else { return }
        fingers = nil
        releaseUnheld()
    }

    private func isHeld(_ displayId: CGDirectDisplayID) -> Bool {
        holdsShortcutModifier || fingers?.displayId == displayId
    }

    private func releaseUnheld() {
        for (displayId, session) in sessions
            where !isHeld(displayId) && session.phase != .sliding && session.phase != .landing
            && !controller.workspaceManager.animationDriver.hasMotion(in: session.workspaceId)
        {
            end(displayId)
        }
    }
}

extension NiriSlidePresentation {
    func prepare(_ displayId: CGDirectDisplayID) {
        guard backend.canCapture(), !PreviewCaptureCoordinator.shared.isUnderMemoryPressure,
              let scene = backend.scene(controller, displayId)
        else {
            if sessions[displayId]?.phase == .ready { end(displayId) }
            return
        }
        let session: NiriSlideSession
        if let current = sessions[displayId], current.matches(scene) {
            session = current
        } else {
            end(displayId)
            session = NiriSlideSession(scene: scene)
            ownedWindowRegistry.register(
                session.panel, surfaceId: "niri-slide-\(displayId)",
                policy: SurfacePolicy(
                    kind: .niriEdgePicture, hitTestPolicy: .passthrough, capturePolicy: .excluded,
                    suppressesManagedFocusRecovery: false
                )
            )
            backend.orderIn(session.panel)
            sessions[displayId] = session
            startSurveys(of: session, on: displayId)
        }
        session.adopt(scene, outlining: unfocusedOutline())
        survey(session)
    }

    private func unfocusedOutline() -> ((WindowToken) -> NiriSlideWindowLayer.Outline?)? {
        guard controller.drawsInactiveBorders else { return nil }
        let border = controller.resolvedBorderConfig()
        return { [controller] token in
            let config = controller.workspaceManager.withEntry(token) { entry in
                entry.ruleEffects.hidesFocusBorder ? nil : border.inactive(entry.mode, entry.ruleEffects)
            }
            return (config ?? nil).map {
                .init(border: $0, corners: controller.surfaceReconciler.inactiveBorders.cornerSample(for: token))
            }
        }
    }

    private func startSurveys(of session: NiriSlideSession, on displayId: CGDirectDisplayID) {
        let interval = WorkspaceSwipeDisplaySnapshot.refreshInterval
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in self?.survey(displayId) }
        session.surveys = timer
        timer.activate()
    }

    func survey(_ displayId: CGDirectDisplayID) {
        if holdsShortcutModifier { modifiersChanged(backend.modifiers()) }
        guard let session = sessions[displayId] else { return }
        if session.phase != .ready {
            survey(session)
        } else if isHeld(displayId) {
            prepare(displayId)
        } else {
            end(displayId)
        }
    }

    private func survey(_ session: NiriSlideSession) {
        startFeeds(session)
        guard session.survey == nil else { return }
        session.survey = Task { [weak self, weak session] in
            await self?.arrange(session)
            await self?.takeWallpaper(for: session)
            session?.survey = nil
        }
    }

    private func arrange(_ session: NiriSlideSession?) async {
        guard let session else { return }
        let windows = await backend.windowOrder(session.strip.area)
        guard !Task.isCancelled else { return }
        let isIntact = session.withoutActions { session.strip.arrange(windows) }
        if !isIntact, session.panel.isRevealed { showWindows(session) }
        startFeeds(session)
    }

    private func takeWallpaper(for session: NiriSlideSession?) async {
        guard let session, !session.panel.hasWallpaper else { return }
        let frame = session.monitor.frame
        let bytes = WorkspaceSwipeDisplaySnapshot.estimatedBytes(of: frame, scale: 1)
        guard let reservation = PreviewCaptureCoordinator.shared.reserve(bytes: bytes, prioritizingPresentation: true),
              let image = await backend.wallpaper(frame), !Task.isCancelled,
              reservation.resize(to: image.bytesPerRow * image.height)
        else { return }
        session.panel.setWallpaper(image, reservation: reservation)
    }

    private func startFeeds(_ session: NiriSlideSession) {
        let scale = session.strip.scale
        session.strip.startFeeds { token, size, isInView, id in
            let frame = CGRect(origin: .zero, size: size)
            let bytes = WorkspaceSwipeDisplaySnapshot.estimatedBytes(of: frame, scale: scale)
                * SkyLightWindowStream.Pace.slide.queueDepth
            guard let reservation = PreviewCaptureCoordinator.shared.reserve(
                bytes: bytes, prioritizingPresentation: isInView
            ), let source = backend.feed(token, size, scale, { [weak session] picture in
                guard let session, let layer = session.strip.accept(picture, from: id) else { return }
                session.withoutActions { layer.setPicture(picture) }
            }, { [weak self, weak session] in
                guard let session, session.strip.lose(id) else { return }
                self?.showWindows(session)
            }) else { return nil }
            return NiriSlideStrip.Feed(id: id, source: source, reservation: reservation)
        }
    }
}

extension NiriSlidePresentation {
    func follow(_ plan: WorkspaceLayoutPlan) {
        let isMoving = plan.isAnimationTick || plan.isSlideInFlight
        guard let session = session(for: plan, isMoving: isMoving),
              showsPictures(session, for: plan, isMoving: isMoving)
        else { return }
        guard !plan.isInteractiveMove, !plan.isInteractiveResize,
              session.withoutActions({ session.strip.draw(plan.diff.frameChanges) })
        else {
            showWindows(session)
            if !isMoving { settle(session) }
            return
        }
        session.panel.reveal()
        if session.strip.takeNewColumn() { lookAhead(session) }
        if !isMoving { land(session) }
    }

    private func lookAhead(_ session: NiriSlideSession) {
        guard let scene = backend.scene(controller, session.monitor.displayId), session.matches(scene) else { return }
        session.adopt(scene, outlining: unfocusedOutline())
        startFeeds(session)
    }

    private func session(for plan: WorkspaceLayoutPlan, isMoving: Bool) -> NiriSlideSession? {
        let displayId = plan.monitor.displayId
        guard let session = sessions[displayId] else {
            if holdsShortcutModifier, isMoving, plan.isActiveWorkspace { prepare(displayId) }
            return nil
        }
        guard session.workspaceId == plan.workspaceId else {
            if plan.isActiveWorkspace { end(displayId) }
            return nil
        }
        return session
    }

    private func showsPictures(_ session: NiriSlideSession, for plan: WorkspaceLayoutPlan, isMoving: Bool) -> Bool {
        switch session.phase {
        case .native:
            if !isMoving { settle(session) }
            return false
        case .ready:
            return isMoving && start(session, with: plan)
        case .landing:
            guard isMoving else { return session.panel.isRevealed }
            session.stopLanding()
            session.phase = .sliding
            return true
        case .sliding:
            return true
        }
    }

    private func start(_ session: NiriSlideSession, with plan: WorkspaceLayoutPlan) -> Bool {
        if let obstacle = obstacle(to: plan, on: session) {
            session.phase = .native
            NiriLayoutTrace.record(.viewport, workspaceId: plan.workspaceId, "real windows: \(obstacle.rawValue)")
            return false
        }
        NiriLayoutTrace.record(.viewport, workspaceId: plan.workspaceId, "pictures")
        session.withoutActions { session.strip.begin() }
        session.phase = .sliding
        showFocus(on: controller.workspaceManager.borderFocusToken, in: session)
        return true
    }

    func focusChanged() {
        guard !sessions.isEmpty else { return }
        let token = controller.workspaceManager.borderFocusToken
        for session in sessions.values where session.phase == .sliding || session.phase == .landing {
            showFocus(on: token, in: session)
        }
    }

    private func showFocus(on token: WindowToken?, in session: NiriSlideSession) {
        guard session.strip.focused != token else { return }
        let focus = token.map {
            NiriSlideWindowLayer.Outline(
                border: controller.resolvedBorderConfig(), corners: controller.surfaceReconciler.cornerSample(for: $0)
            )
        }
        session.withoutActions { session.strip.moveFocus(to: token, focus: focus) }
    }

    func motionEnded(on displayId: CGDirectDisplayID) {
        guard let session = sessions[displayId] else { return }
        switch session.phase {
        case .sliding: land(session)
        case .native: settle(session)
        case .ready: if !isHeld(displayId) { end(displayId) }
        case .landing: break
        }
    }

    private func obstacle(to plan: WorkspaceLayoutPlan, on session: NiriSlideSession) -> NiriSlideSession.Obstacle? {
        guard plan.diff.nativeFullscreenSlots.isEmpty, !controller.isOverviewOpen() else {
            return .fullscreenOrOverview
        }
        return session.obstacle(to: plan.diff.frameChanges)
    }

    private func land(_ session: NiriSlideSession) {
        guard session.phase != .landing else {
            confirm(session)
            return
        }
        session.phase = .landing
        session.deadline = Task { [weak self, weak session, backend] in
            do { try await backend.sleep(WorkspaceSwipePresentation.handoffTimeout) } catch { return }
            guard let self, let session, isCurrent(session), session.phase == .landing else { return }
            finish(session)
        }
        confirm(session)
    }

    func windowFrameChanged(_ windowId: UInt32) {
        for session in sessions.values {
            session.strip.allowAnotherFeed(ofWindow: windowId)
            if session.phase == .landing, session.panel.isRevealed, session.strip.awaits(windowId) { confirm(session) }
        }
    }

    private func confirm(_ session: NiriSlideSession) {
        session.readback?.cancel()
        session.readback = Task { [weak self, weak session, backend] in
            guard let ids = session?.strip.awaitedWindowIds else { return }
            let windows = try? await backend.windowInfo(ids)
            guard !Task.isCancelled, let self, let session, session.phase == .landing,
                  let windows, session.strip.hasLanded(in: windows)
            else { return }
            finish(session)
        }
    }

    private func finish(_ session: NiriSlideSession) {
        session.stopLanding()
        guard session.panel.isRevealed else { return }
        session.panel.conceal { [weak self, weak session] in
            guard let self, let session, isCurrent(session), session.phase == .landing, !session.panel.isRevealed
            else { return }
            settle(session)
        }
    }

    private func isCurrent(_ session: NiriSlideSession) -> Bool {
        sessions[session.monitor.displayId] === session
    }

    private func settle(_ session: NiriSlideSession) {
        session.withoutActions { session.strip.end() }
        session.phase = .ready
        let displayId = session.monitor.displayId
        if isHeld(displayId) {
            prepare(displayId)
        } else {
            end(displayId)
        }
    }

    func showWindows() {
        for session in sessions.values where session.phase == .sliding || session.phase == .landing {
            showWindows(session)
        }
    }

    private func showWindows(_ session: NiriSlideSession) {
        guard session.phase != .native else { return }
        let isMoving = session.phase == .sliding
        session.stopLanding()
        session.panel.conceal()
        if isMoving {
            session.withoutActions { session.strip.end() }
            session.phase = .native
        } else {
            settle(session)
        }
    }

    func windowRemoved(_ token: WindowToken) {
        for session in sessions.values where session.strip.holds(token) { showWindows(session) }
    }

    func end(_ displayId: CGDirectDisplayID) {
        guard let session = sessions.removeValue(forKey: displayId) else { return }
        session.close()
        ownedWindowRegistry.unregister(session.panel)
        session.panel.orderOut(nil)
        session.panel.close()
    }

    func endAll() {
        for displayId in Array(sessions.keys) { end(displayId) }
    }
}
