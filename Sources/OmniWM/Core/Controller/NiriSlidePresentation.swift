// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class NiriSlidePresentation {
    static let restDuration: TimeInterval = 0.2

    private unowned let controller: WMController
    private let ownedWindowRegistry: OwnedWindowRegistry
    private let picturedWindows: PicturedWindows
    private let animations: AnimationDriver
    let backend: Backend
    private(set) var sessions: [CGDirectDisplayID: NiriSlideSession] = [:]
    private(set) var shortcutModifiers: Set<UInt32> = []
    private var holdsShortcutModifier = false
    private var fingers: (displayId: CGDirectDisplayID, movedAt: TimeInterval?)?
    private var shown = PicturedWindows.Shown()
    private var eventMonitors: [Any] = []
    private var removeObservers: () -> Void = {}

    init(controller: WMController, backend: Backend = .live) {
        self.controller = controller
        ownedWindowRegistry = controller.ownedWindowRegistry
        picturedWindows = controller.mouseEventHandler.inputTapThread.picturedWindows
        animations = controller.workspaceManager.animationDriver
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
        for session in sessions.values { session.realWindows = .following }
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
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.modifiersChanged(event.modifierFlags) }
        }) { eventMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            self?.modifiersChanged(event.modifierFlags)
            return event
        }) { eventMonitors.append(monitor) }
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
        session.realWindows = .due
        if backend.placeUnderFingers(controller, session) { land(session) }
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
        session.adopt(scene)
        survey(session)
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
        if session.panel.isRevealed { sharePlaces() }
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
            let bytes = NiriSlideFeed.estimatedBytes(ofWindow: size, scale: scale)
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
    enum Step { case moveWindows, movePictures, windowsMayGoFirst }

    func follow(_ plan: WorkspaceLayoutPlan) -> Step {
        let isMoving = plan.isAnimationTick || plan.isSlideInFlight
        guard let session = session(for: plan, isMoving: isMoving),
              showsPictures(session, for: plan, isMoving: isMoving)
        else { return .moveWindows }
        if session.realWindows == .atRest, animations.hasGesture(in: session.workspaceId) {
            session.realWindows = .waiting
        }
        guard !plan.isInteractiveMove, !plan.isInteractiveResize,
              session.withoutActions({ session.strip.draw(plan.diff.frameChanges) })
        else {
            let areInPlace = session.realWindows == .atRest
            showWindows(session)
            if !isMoving { settle(session) }
            return areInPlace && isMoving ? .movePictures : .moveWindows
        }
        session.panel.reveal()
        sharePlaces()
        if session.strip.takeNewColumn() { lookAhead(session) }
        guard isMoving else {
            land(session)
            return .moveWindows
        }
        return step(of: session, for: plan)
    }

    private func step(of session: NiriSlideSession, for plan: WorkspaceLayoutPlan) -> Step {
        if session.realWindows == .atRest, plan.isAnimationTick { return .movePictures }
        let previous = session.motion
        session.motion = backend.motion(controller, plan.workspaceId)
        switch session.motion {
        case .live:
            session.realWindows = .following
            return .moveWindows
        case .fingers:
            defer { session.realWindows = .waiting }
            return session.realWindows == .due ? .moveWindows : .movePictures
        case .toRest:
            return !plan.isAnimationTick || previous != .toRest || session.strip.hasNewPicture
                ? .windowsMayGoFirst : .moveWindows
        }
    }

    func windowsGoFirst(to rest: WorkspaceLayoutPlan) -> Bool {
        guard let session = sessions[rest.monitor.displayId], session.workspaceId == rest.workspaceId,
              session.phase == .sliding
        else { return false }
        let isCovered = session.strip.canShowAtRest(rest.diff.frameChanges)
        session.realWindows = isCovered ? .atRest : .following
        if isCovered { CATransaction.flush() }
        return isCovered
    }

    private func sharePlaces() {
        shown.removeAll()
        for session in sessions.values where session.panel.isRevealed {
            session.strip.addPlaces(on: UInt32(session.panel.windowNumber), to: &shown)
        }
        picturedWindows.exchange(&shown)
    }

    private func lookAhead(_ session: NiriSlideSession) {
        guard let scene = backend.scene(controller, session.monitor.displayId), session.matches(scene) else { return }
        session.adopt(scene)
        startFeeds(session)
    }

    private func session(for plan: WorkspaceLayoutPlan, isMoving: Bool) -> NiriSlideSession? {
        let displayId = plan.monitor.displayId
        guard let session = sessions[displayId] else {
            if holdsShortcutModifier, isMoving, plan.isActiveWorkspace { prepare(displayId) }
            return nil
        }
        guard session.workspaceId == plan.workspaceId else {
            guard plan.isActiveWorkspace else { return nil }
            session.realWindows = .following
            end(displayId)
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
        session.motion = .live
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
            NiriSlideWindowLayer.Focus(
                border: controller.resolvedBorderConfig(), corners: controller.surfaceReconciler.cornerSample(for: $0)
            )
        }
        session.withoutActions { session.strip.moveFocus(to: token, focus: focus) }
        if session.panel.isRevealed { sharePlaces() }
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
        session.realWindows = .following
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
        concealed(session) { [weak self, weak session] in
            guard let self, let session, isCurrent(session), session.phase == .landing, !session.panel.isRevealed
            else { return }
            settle(session)
        }
    }

    private func concealed(_ session: NiriSlideSession, fading completion: (@MainActor () -> Void)? = nil) {
        session.panel.conceal(fading: completion)
        sharePlaces()
    }

    private func bringBack(_ session: NiriSlideSession) {
        guard session.realWindows != .following else { return }
        if !animations.layOutGestureAgain(in: session.workspaceId), session.realWindows == .atRest {
            backend.endMotion(controller, session.workspaceId)
        }
        session.realWindows = .following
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

    private func showWindows(_ session: NiriSlideSession) {
        guard session.phase != .native else { return }
        let isMoving = session.phase == .sliding
        session.stopLanding()
        concealed(session)
        if isMoving {
            session.withoutActions { session.strip.end() }
            session.phase = .native
            bringBack(session)
        } else {
            settle(session)
        }
    }

    func windowRemoved(_ token: WindowToken) {
        for session in sessions.values where session.strip.holds(token) { showWindows(session) }
    }

    func end(_ displayId: CGDirectDisplayID) {
        guard let session = sessions.removeValue(forKey: displayId) else { return }
        bringBack(session)
        sharePlaces()
        session.close()
        ownedWindowRegistry.unregister(session.panel)
        session.panel.orderOut(nil)
        session.panel.close()
    }

    func endAll() {
        for displayId in Array(sessions.keys) { end(displayId) }
    }
}
