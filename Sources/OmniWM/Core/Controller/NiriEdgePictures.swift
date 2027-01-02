// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

struct NiriEdgePictureGeometry: Equatable {
    let frame: CGRect
    let visibleFrame: CGRect
    let otherDisplayFrames: [CGRect]
    let visibleDisplayFrame: CGRect?

    private let clipsToSourceDisplay: Bool

    init?(
        frame: CGRect, displayFrame: CGRect, otherDisplayFrames: [CGRect] = [],
        clipsToSourceDisplay: Bool = false, visibleDisplayFrame: CGRect? = nil
    ) {
        let onDisplay = frame.intersection(displayFrame)
        let visible = visibleDisplayFrame.map { onDisplay.intersection($0) } ?? onDisplay
        guard frame.size.hasFinitePositiveDimensions(), frame.origin.x.isFinite, frame.origin.y.isFinite,
              !visible.isNull, !visible.isEmpty else { return nil }
        self.clipsToSourceDisplay = clipsToSourceDisplay || visible != onDisplay
        self.frame = frame
        visibleFrame = visible
        self.otherDisplayFrames = otherDisplayFrames
        self.visibleDisplayFrame = visibleDisplayFrame
    }

    static func overlapsDisplay(_ frame: CGRect, otherDisplayFrames: [CGRect]) -> Bool {
        let extent = frame.union(SurfacePanelGeometry.backingFrame(for: frame))
        return otherDisplayFrames.contains {
            let overlap = extent.intersection($0)
            return !overlap.isNull && !overlap.isEmpty
        }
    }

    var requiresDisplayClip: Bool {
        clipsToSourceDisplay || Self.overlapsDisplay(frame, otherDisplayFrames: otherDisplayFrames)
    }

    var panelFrame: CGRect {
        requiresDisplayClip ? visibleFrame : frame
    }

    var pictureFrame: CGRect {
        frame.offsetBy(dx: -visibleFrame.minX, dy: -visibleFrame.minY)
    }
}

extension LayoutMonitorSnapshot {
    fileprivate var pictureVisibleDisplayFrame: CGRect? {
        orientation == .vertical && visibleFrame != frame ? visibleFrame : nil
    }
}

struct NiriEdgePicturePresentation: Equatable {
    let frame: CGRect
    let displayFrame: CGRect
    let scale: CGFloat
    let windowId: UInt32
    var otherDisplayFrames: [CGRect] = []
    var isMoving = false
    var clipsToSourceDisplay = false
}

@MainActor
protocol NiriEdgePictureSurface: AnyObject {
    var windowId: UInt32? { get }
    var isVisibleForCapture: Bool { get }
    func setOrderingTarget(_ windowId: Int?)
    func update(
        geometry: NiriEdgePictureGeometry,
        content: NiriPictureContent,
        activate: @escaping @MainActor () -> Void
    )
    func setContent(_ content: NiriPictureContent)
    func observeVisibility(_ changed: (@MainActor () -> Void)?)
    func hide()
    func destroy()
}

extension NiriEdgePictureSurface {
    func setContent(_: NiriPictureContent) {}
    func observeVisibility(_: (@MainActor () -> Void)?) {}

    var windowId: UInt32? {
        nil
    }
}

@MainActor
final class NiriEdgePictures {
    typealias Capture = @MainActor (WindowToken, @escaping @MainActor (CGImage?) -> Void) -> Task<Void, Never>?
    typealias ScheduleStillRetry = @MainActor (Duration, @escaping @MainActor () -> Void) -> Task<Void, Never>

    static let stillRetryDelays: [Duration] = [.seconds(1), .seconds(2)]

    enum PresentationEvent {
        case mountedOrRemoved
        case lastRevealCleared
    }

    @MainActor
    final class Picture {
        let workspaceId: WorkspaceDescriptor.ID
        let displayId: CGDirectDisplayID
        let orientation: Monitor.Orientation
        var captureRetry: Task<Void, Never>?
        var stillRetriesScheduled = 0
        let displayFrame: CGRect
        let scale: CGFloat
        var geometry: NiriEdgePictureGeometry
        var content: NiriPictureContent?
        var stream: NiriPictureStreamSession?
        var surface: (any NiriEdgePictureSurface)?
        var revealFrame: CGRect?
        var revealObservationFloor: UInt64 = 0
        var isResting = false

        init(
            workspaceId: WorkspaceDescriptor.ID,
            monitor: LayoutMonitorSnapshot,
            geometry: NiriEdgePictureGeometry
        ) {
            self.workspaceId = workspaceId
            displayId = monitor.displayId
            orientation = monitor.orientation
            displayFrame = monitor.frame
            scale = monitor.scale
            self.geometry = geometry
        }
    }

    let capture: Capture
    let scheduleStillRetry: ScheduleStillRetry
    let makeStream: NiriPictureStreamSession.MakeStream?
    let isOverviewOpen: @MainActor () -> Bool
    let makeSurface: @MainActor () -> any NiriEdgePictureSurface
    private let activate: @MainActor (WindowToken, WorkspaceDescriptor.ID) -> Void
    let orderingWindowId: @MainActor () -> Int?
    let displayFrames: @MainActor () -> [CGRect]
    var spareSurfaces: [any NiriEdgePictureSurface] = []
    var pictures: [WindowToken: Picture] = [:]

    var isEmpty: Bool {
        pictures.isEmpty
    }

    var capturedPictures: [WindowToken: NiriCapturedPicture] = [:]
    var warmStates: [WorkspaceDescriptor.ID: NiriPictureWarmState] = [:]
    var pendingCaptures: [WindowToken: NiriPendingPictureCapture] = [:]
    var readyTokens: Set<WindowToken> = []
    var isUnderMemoryPressure = false
    var removeCaptureObservers: (@MainActor () -> Void)?
    var onPresentationEvent: @MainActor (PresentationEvent) -> Void = { _ in }
    let isCaptureEligible: @MainActor (WindowToken) -> Bool

    init(
        capture: @escaping Capture = NiriEdgePictures.captureWindow,
        scheduleStillRetry: @escaping ScheduleStillRetry = NiriEdgePictures.delayStillRetry,
        makeStream: NiriPictureStreamSession.MakeStream? = nil,
        makeSurface: @escaping @MainActor () -> any NiriEdgePictureSurface = { NiriEdgePictureWindow() },
        orderingWindowId: @escaping @MainActor () -> Int? = { nil },
        displayFrames: @escaping @MainActor () -> [CGRect] = { [] },
        isCaptureEligible: @escaping @MainActor (WindowToken) -> Bool = { _ in true },
        isOverviewOpen: @escaping @MainActor () -> Bool = { false },
        activate: @escaping @MainActor (WindowToken, WorkspaceDescriptor.ID) -> Void
    ) {
        self.orderingWindowId = orderingWindowId
        self.displayFrames = displayFrames
        self.isCaptureEligible = isCaptureEligible
        self.isOverviewOpen = isOverviewOpen
        self.capture = capture
        self.scheduleStillRetry = scheduleStillRetry
        self.makeStream = makeStream
        self.makeSurface = makeSurface
        self.activate = activate
    }

    isolated deinit {
        for picture in pictures.values {
            picture.stream?.stop()
            picture.captureRetry?.cancel()
            picture.surface?.destroy()
        }
        removeCaptureObservers?()
        for captured in capturedPictures.values { captured.task?.cancel() }
        for surface in spareSurfaces { surface.destroy() }
    }

    func requiresFullCarryDraw(in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        if pictures.values.contains(where: { $0.workspaceId == workspaceId }) { return true }
        guard let warm = warmStates[workspaceId] else { return false }
        return warm.isMoving || warm.warmCandidates.contains {
            capturedPictures[$0] == nil && pendingCaptures[$0]?.key.workspaceId != workspaceId
        }
    }

    func reconcile(
        _ plan: WorkspaceLayoutPlan,
        observingRevealsWith observer: @autoclosure () -> AXEventHandler? = nil,
        checkingSizesWith axManager: @autoclosure () -> AXManager? = nil
    ) {
        defer { reconcileLiveStreams() }
        let enabled = plan
            .isActiveWorkspace && (plan.monitor.orientation == .vertical || plan.diff.showsSharedEdgePreviews)
        let desired = enabled ? plan.diff.edgeHiddenFrames : [:]
        preparePictures(plan, enabled: enabled, checkingSizesWith: axManager)
        guard !desired.isEmpty || pictures.values.contains(where: { $0.workspaceId == plan.workspaceId })
        else { return }
        let otherDisplays = displayFrames().filter { $0 != plan.monitor.frame }
        reconcileReveals(plan, enabled: enabled, desired: desired, otherDisplays: otherDisplays, observer: observer)
        let visibleDisplayFrame = plan.monitor.pictureVisibleDisplayFrame
        let resting = !plan.isInteractiveResize && plan.diff.picturePreparation?.isSettled == true
        for (token, frame) in desired {
            guard let geometry = NiriEdgePictureGeometry(
                frame: frame, displayFrame: plan.monitor.frame, otherDisplayFrames: otherDisplays,
                clipsToSourceDisplay: plan.diff.showsSharedEdgePreviews, visibleDisplayFrame: visibleDisplayFrame
            )
            else { retirePicture(token)
                continue
            }
            reconcilePicture(token, geometry: geometry, plan: plan, resting: resting)
        }
    }

    private func reconcileReveals(
        _ plan: WorkspaceLayoutPlan, enabled: Bool, desired: [WindowToken: CGRect], otherDisplays: [CGRect],
        observer: () -> AXEventHandler?
    ) {
        let visibleDisplayFrame = plan.monitor.pictureVisibleDisplayFrame
        for (token, picture) in pictures where picture.workspaceId == plan.workspaceId {
            guard enabled, picture.orientation == plan.monitor.orientation, picture.displayId == plan.monitor.displayId,
                  picture.displayFrame == plan.monitor.frame, picture.scale == plan.monitor.scale
            else { remove(token)
                continue
            }
            if desired[token] != nil { continue }
            guard picture.surface != nil, let change = plan.diff.frameChanges.first(where: { $0.token == token }),
                  let geometry = NiriEdgePictureGeometry(
                      frame: change.frame, displayFrame: plan.monitor.frame, otherDisplayFrames: otherDisplays,
                      clipsToSourceDisplay: plan.diff.showsSharedEdgePreviews, visibleDisplayFrame: visibleDisplayFrame
                  )
            else { retirePicture(token)
                continue
            }
            let target = change.applicationFrame
            if picture.revealFrame != target {
                let startsReveal = picture.revealFrame == nil
                picture.revealFrame = target
                if let handler = observer() {
                    picture.revealObservationFloor = handler.frameObservations.nextGeneration
                    if startsReveal { handler.frameObservations.watchesNiriReveal = true }
                }
            }
            picture.isResting = false
            picture.geometry = geometry
            present(token, picture: picture)
        }
    }

    private func reconcilePicture(
        _ token: WindowToken, geometry: NiriEdgePictureGeometry, plan: WorkspaceLayoutPlan, resting: Bool
    ) {
        if let picture = pictures[token] {
            if picture.workspaceId == plan.workspaceId {
                clearReveal(picture)
                picture.isResting = resting
                picture.geometry = geometry
                present(token, picture: picture)
                return
            }
            remove(token)
        }
        let picture = Picture(workspaceId: plan.workspaceId, monitor: plan.monitor, geometry: geometry)
        picture.isResting = resting
        pictures[token] = picture
        preparePicture(token, picture: picture, plan: plan)
    }
}

extension NiriEdgePictures {
    func frameApplicationEnded(
        token: WindowToken, targetFrame: CGRect, applied: Bool = true, confirmedFrame: CGRect? = nil
    ) {
        finishPendingCapture(token, targetFrame: targetFrame, applied: applied)
        guard let picture = pictures[token], let currentTarget = picture.revealFrame else { return }
        guard applied else {
            if currentTarget == targetFrame {
                picture.stream?.stop()
                picture.stream = nil
            }
            return
        }
        guard currentTarget.approximatelyEqual(to: targetFrame, tolerance: FrameTolerance.frameWrite),
              let confirmedFrame, isEligibleRevealFrame(confirmedFrame, picture: picture)
        else { return }
        retirePicture(token)
    }

    func observeNativeReveal(_ token: WindowToken, frame: @autoclosure () -> CGRect, generation: UInt64) {
        guard let picture = pictures[token],
              let target = picture.revealFrame, generation >= picture.revealObservationFloor else { return }
        let actual = frame()
        guard axFrameMatches(actual, target: target, components: .all),
              isEligibleRevealFrame(actual, picture: picture) else { return }
        retirePicture(token)
    }

    func clearReveal(_ picture: Picture) {
        guard picture.revealFrame != nil else { return }
        picture.revealFrame = nil
        if !pictures.values.contains(where: { $0.revealFrame != nil }) {
            onPresentationEvent(.lastRevealCleared)
        }
    }

    private func isEligibleRevealFrame(_ frame: CGRect, picture: Picture) -> Bool {
        let visible = frame.intersection(picture.geometry.visibleFrame)
        return !visible.isEmpty && !picture.geometry.otherDisplayFrames.contains { display in
            let overlap = frame.intersection(display)
            return !overlap.isEmpty
        }
    }

    func retainCurrentContexts(
        _ isCurrent: (WindowToken, WorkspaceDescriptor.ID, CGDirectDisplayID, CGRect) -> Bool
    ) {
        for (token, pending) in pendingCaptures
            where !isCurrent(token, pending.key.workspaceId, pending.key.displayId, pending.key.displayFrame)
        { remove(token) }
        for (token, captured) in capturedPictures
            where !isCurrent(token, captured.key.workspaceId, captured.key.displayId, captured.key.displayFrame)
        { remove(token) }
        for (token, picture) in pictures
            where !isCurrent(token, picture.workspaceId, picture.displayId, picture.displayFrame)
        {
            remove(token)
        }
    }

    func retainWorkspaces(_ workspaceIds: Set<WorkspaceDescriptor.ID>) {
        for (token, pending) in pendingCaptures where !workspaceIds.contains(pending.key.workspaceId) { remove(token) }
        for (token, captured) in capturedPictures
            where !workspaceIds.contains(captured.key.workspaceId) { remove(token) }
        let warmCount = warmStates.count
        for workspaceId in warmStates.keys where !workspaceIds.contains(workspaceId) { warmStates[workspaceId] = nil }
        for (token, picture) in pictures where !workspaceIds.contains(picture.workspaceId) {
            remove(token)
        }
        if warmStates.count < warmCount { trimSpareSurfaces() }
    }

    func remove(_ token: WindowToken) {
        let picture = pictures.removeValue(forKey: token)
        if let picture { clearReveal(picture) }
        picture?.captureRetry?.cancel()
        picture?.stream?.stop()
        if let surface = picture?.surface {
            surface.observeVisibility(nil)
            surface.destroy()
            onPresentationEvent(.mountedOrRemoved)
        }
        discardCapture(token)
        pendingCaptures[token] = nil
        reconcileLiveStreams()
    }

    func reset() {
        for token in pictures.keys { remove(token) }
        for token in capturedPictures.keys { discardCapture(token) }
        pendingCaptures.removeAll()
        warmStates.removeAll()
        for surface in spareSurfaces { surface.destroy() }
        spareSurfaces.removeAll()
    }

    func present(_ token: WindowToken, picture: Picture) {
        guard let content = picture.content else { return }
        let mounted = picture.surface == nil
        if mounted {
            picture.surface = spareSurfaces.popLast() ?? makeSurface()
            picture.surface?.setOrderingTarget(orderingWindowId())
            picture.surface?.observeVisibility { [weak self, weak picture] in
                guard let self, let picture, pictures[token] === picture else { return }
                reconcileLiveStreams()
            }
        }
        picture.surface?.update(geometry: picture.geometry, content: content) { [weak self, weak picture] in
            guard let self, let picture, pictures[token] === picture else { return }
            activate(token, picture.workspaceId)
        }
        if mounted {
            onPresentationEvent(.mountedOrRemoved)
            reconcileLiveStreams()
        }
    }

    func presentation(for token: WindowToken) -> NiriEdgePicturePresentation? {
        guard let picture = pictures[token], let windowId = picture.surface?.windowId else { return nil }
        return NiriEdgePicturePresentation(
            frame: picture.geometry.frame,
            displayFrame: picture.geometry.visibleDisplayFrame ?? picture.displayFrame,
            scale: picture.scale, windowId: windowId,
            otherDisplayFrames: picture.geometry.otherDisplayFrames, isMoving: !picture.isResting,
            clipsToSourceDisplay: picture.orientation == .horizontal || picture.geometry.visibleDisplayFrame != nil
        )
    }

    static func captureWindow(
        _ token: WindowToken,
        completion: @escaping @MainActor (CGImage?) -> Void
    ) -> Task<Void, Never>? {
        guard ScreenCapturePermissionMonitor.shared.isGranted else { completion(nil)
            return nil
        }
        return Task {
            let image = try? await SkyLight.shared.windowPictureDeferred(for: token)
            guard !Task.isCancelled else { return }
            completion(image)
        }
    }

    private static func delayStillRetry(
        _ delay: Duration, action: @escaping @MainActor () -> Void
    ) -> Task<Void, Never> {
        Task { @MainActor in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled else { return }
            action()
        }
    }
}

extension WMController {
    func makeEdgePictures() -> NiriEdgePictures {
        let pictures = NiriEdgePictures(
            makeStream: NiriPictureStreamSession.makeNative,
            orderingWindowId: { [weak self] in self?.workspaceManager.nativeManagedFocusToken?.windowId },
            displayFrames: { [weak self] in self?.workspaceManager.monitors.map(\.frame) ?? [] },
            isCaptureEligible: { [weak self] token in
                self?.workspaceManager.entry(for: token)?.axRef != nil && ScreenCapturePermissionMonitor.shared
                    .isGranted
            },
            isOverviewOpen: { [weak self] in self?.windowActionHandler.overviewState.isOpen == true },
            activate: { [weak self] in self?.activateEdgePicture($0, in: $1) }
        )
        pictures.onPresentationEvent = { [weak self] event in
            switch event {
            case .mountedOrRemoved:
                self?.surfaceReconciler.noteWorldChanged()
            case .lastRevealCleared:
                self?.axEventHandler.frameObservations.watchesNiriReveal = false
            }
        }
        observePictureCaptureState(pictures)
        return pictures
    }

    func pruneEdgePictures() {
        niriEdgePictures.retainCurrentContexts { token, workspaceId, displayId, displayFrame in
            guard let monitor = workspaceManager.monitor(for: workspaceId),
                  monitor.displayId == displayId, monitor.frame == displayFrame,
                  settings.monitors.effectiveOrientation(for: monitor) == .vertical || settings.niri
                      .showSharedEdgePreviews,
                  workspaceManager.activeWorkspaceOrFirst(on: monitor.id)?.id == workspaceId,
                  workspaceManager.entry(for: token)?.workspaceId == workspaceId,
                  workspaceManager.layoutReason(for: token) != .nativeFullscreen
            else { return false }
            return true
        }
    }

    func activateEdgePicture(_ token: WindowToken, in workspaceId: WorkspaceDescriptor.ID) {
        guard let node = niriEngine?.findNode(for: token, in: workspaceId),
              let monitor = workspaceManager.monitor(for: workspaceId),
              workspaceManager.activeWorkspaceOrFirst(on: monitor.id)?.id == workspaceId
        else { return }
        let options = NodeActivationOptions(focusOrigin: .pointerSelection)
        let state = workspaceManager.withNiriViewportState(for: workspaceId) { state in
            niriLayoutHandler.prepareNodeActivation(node, in: workspaceId, state: &state, options: options)
            return state
        }
        niriLayoutHandler.completeNodeActivation(node, in: workspaceId, state: state, options: options)
    }
}
