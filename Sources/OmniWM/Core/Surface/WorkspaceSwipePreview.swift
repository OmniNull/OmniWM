// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class WorkspaceSwipePreview {
    private let ownedWindowRegistry: OwnedWindowRegistry
    private let capture: OverviewThumbnailCapture
    let hasCaptureAccess: @MainActor () -> Bool
    private let backdrop: WorkspaceSwipeBackdrop
    private let captureDisplay: @MainActor (Monitor, CGRect) async -> CGImage?
    private var sourceSnapshot: SourceSnapshot?
    private var snapshotKey: WorkspaceSwipeDisplaySnapshot.Key?
    private var sourceFallback: Scene?
    private var contactDeadline: DispatchTime?
    private var refreshTimer: DispatchSourceTimer?
    private var freshAfter: UInt64?
    private var staleWindows: Set<WindowHandle> = []
    private let now: @MainActor () -> DispatchTime
    private var sourceSnapshotLayer: CALayer?
    private(set) var sourceSnapshotTask: Task<Void, Never>?
    private var scene: Scene?
    private var sessionScale: (display: CGFloat, windows: CGFloat)?
    private var presentation: PreviewCaptureCoordinator.Presentation?
    private var panel: WorkspaceSwipePreviewPanel?
    var contents: [WindowHandle: [Content]] = [:]
    private(set) var isWarming = false
    var onFrameAvailable: (@MainActor () -> Void)?

    var isVisible: Bool {
        panel?.isVisible == true
    }

    var presentedSourceSnapshot: Any? {
        sourceSnapshotLayer?.contents
    }

    init(
        ownedWindowRegistry: OwnedWindowRegistry,
        previewCapture: OverviewThumbnailCapture? = nil,
        backdrop: WorkspaceSwipeBackdrop = WorkspaceSwipeBackdrop(),
        hasCaptureAccess: @escaping @MainActor () -> Bool = { ScreenCapturePermissionMonitor.shared.isGranted },
        captureDisplay: (@MainActor (Monitor, CGRect) async -> CGImage?)? = nil,
        now: @escaping @MainActor () -> DispatchTime = { .now() }
    ) {
        self.now = now
        self.ownedWindowRegistry = ownedWindowRegistry
        self.hasCaptureAccess = hasCaptureAccess
        self.backdrop = backdrop
        self.captureDisplay = captureDisplay ?? { [ownedWindowRegistry] monitor, frame in
            await WorkspaceSwipeDisplaySnapshot.capture(monitor: monitor, frame: frame, registry: ownedWindowRegistry)
        }
        capture = previewCapture ?? OverviewThumbnailCapture(
            consumer: .workspaceSwipe,
            hasCaptureAccess: hasCaptureAccess,
            adoptsProvisionalPreviews: false,
            maximumRetainedBytes: PreviewCaptureCoordinator.workspaceSwipeBudget
        )
        capture.onPreview = { [weak self] handle, frame in
            guard let self, let frame else { return }
            staleWindows.remove(handle)
            updatePreview(frame, for: handle)
            if let notify = onFrameAvailable { Task { notify() } }
        }
        capture.onReadinessChange = { [weak self] in self?.captureReadinessChanged() }
    }

    isolated deinit {
        stop()
    }

    func remove(token: WindowToken) {
        if let handle = staleWindows.first(where: { $0.token == token }) { staleWindows.remove(handle) }
        capture.remove(token: token)
    }

    func begin(
        source: [Item], destination: [Item], monitor: Monitor, workingFrame: CGRect? = nil,
        sourceWorkspace: WorkspaceDescriptor.ID? = nil
    ) -> Bool {
        guard panel == nil, hasCaptureAccess() else { return false }
        guard let wallpaper = backdrop.image(for: monitor) else {
            backdrop.clear()
            return false
        }
        let scene = scaled(Scene(
            source: source, destination: destination, monitor: monitor, workingFrame: workingFrame,
            sourceWorkspace: sourceWorkspace
        ), raising: false)
        if snapshotKey != scene.key { dropSourceSnapshot() }
        if let deadline = contactDeadline, deadline < now() {
            guard sourceSnapshotTask == nil else { return false }
            contactDeadline = nil
            sourceSnapshot = nil
            takeSourceSnapshot(monitor: monitor)
        }
        let sourceWindows = sourceSnapshot == nil ? scene.source : []
        let shown = sourceWindows + scene.destination
        guard let frames = readyFrames(for: shown, scale: scene.windowScale),
              let presentation = pinFrames(shown, frames)
        else { return false }

        let missingSource = sourceWindows.count { frames[$0.handle] == nil }
        let pendingDisplay = sourceSnapshot == nil && sourceSnapshotTask != nil && !scene.destination.isEmpty
        let panel = WorkspaceSwipePreviewPanel(
            frame: scene.key.frame, waitingForSource: max(missingSource, pendingDisplay ? 1 : 0),
            waitingForDestination: scene.destination.count { frames[$0.handle] == nil }
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.root.addSublayer(makeWallpaperLayer(wallpaper, monitorFrame: scene.monitorFrame, frame: scene.key.frame))
        installLayers(scene, panel: panel, wallpaper: wallpaper, frames: frames)
        self.panel = panel
        self.scene = scene
        self.presentation = presentation
        CATransaction.commit()
        if snapshotKey != nil, !needsSourceWindows {
            staleWindows.formUnion(scene.source.lazy.map(\.handle))
            startRefreshing(monitor: monitor)
        }

        ownedWindowRegistry.register(
            panel, surfaceId: "workspace-swipe-\(monitor.displayId)",
            policy: SurfacePolicy(
                kind: .workspaceSwipe, hitTestPolicy: .passthrough,
                capturePolicy: .excluded, suppressesManagedFocusRecovery: false
            )
        )
        panel.showIfReady()
        return true
    }

    func replace(
        source: [Item], destination: [Item], monitor: Monitor, workingFrame: CGRect? = nil,
        destinationWorkspace: WorkspaceDescriptor.ID? = nil
    ) -> Bool {
        guard let panel, panel.isVisible, panel.replacement == nil, hasCaptureAccess(),
              let wallpaper = backdrop.image(for: monitor)
        else { return false }
        let scene = scaled(Scene(
            source: source, destination: destination, monitor: monitor, workingFrame: workingFrame,
            sourceWorkspace: nil
        ), raising: false)
        let returning = destinationWorkspace != nil && destinationWorkspace == sourceSnapshot?.key.workspace
            && !scene.destination.isEmpty
        let shown = returning ? scene.source : scene.source + scene.destination
        guard let frames = readyFrames(for: shown, scale: scene.windowScale),
              let presentation = pinFrames(shown, frames)
        else { return false }

        let previous = WorkspaceSwipePreviewPanel.Previous(snapshot: sourceSnapshot, presentation: self.presentation)
        dropSourceSnapshot(chaining: true)
        contents.removeAll()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !returning { CATransaction.setCompletionBlock { withExtendedLifetime(previous) {} } }
        installLayers(scene, panel: panel, wallpaper: wallpaper, frames: frames, returning: returning ? previous : nil)
        self.scene = scene
        self.presentation = presentation
        CATransaction.commit()
        reconcile(scene, includeSource: true, warming: false)
        return true
    }

    private func pinFrames(
        _ items: [Item], _ frames: [WindowHandle: OverviewPreviewFrame]
    ) -> PreviewCaptureCoordinator.Presentation? {
        let presentation = capture.pinPresentation(items.compactMap { frames[$0.handle] })
        if presentation == nil {
            FallbackFiringRecorder.shared.note(.capture, "workspaceSwipePreviewBudget")
        }
        return presentation
    }

    private func installLayers(
        _ scene: Scene, panel: WorkspaceSwipePreviewPanel, wallpaper: CGImage,
        frames: [WindowHandle: OverviewPreviewFrame], returning: WorkspaceSwipePreviewPanel.Previous? = nil
    ) {
        let source = sourceSnapshot == nil ? scene.source : []
        let ranks = source.count > 1 || scene.destination.count > 1
            ? SkyLight.shared.onScreenWindowRanksFrontToBack() : [:]
        let layout = LayerLayout(
            frame: scene.key.frame, monitorFrame: scene.monitorFrame, wallpaper: wallpaper,
            scale: scene.windowScale, ranks: ranks
        )
        let sourceLayer: CALayer
        if let sourceSnapshot {
            sourceLayer = makeSourceSnapshotLayer(sourceSnapshot)
            sourceSnapshotLayer = sourceLayer
        } else {
            sourceLayer = makeWorkspaceLayer(items: source, source: true, layout: layout, frames: frames)
        }
        let destinationLayer = makeWorkspaceLayer(
            items: scene.destination, source: false, layout: layout, frames: frames
        )
        destinationLayer.isHidden = true
        panel.install(sourceLayer, destinationLayer, returning: returning, count: scene.destination.count)
    }

    private func adoptSourceSnapshot(_ snapshot: SourceSnapshot) {
        let previous = sourceSnapshot
        sourceSnapshot = snapshot
        guard let sourceLayer = panel?.sourceLayer else {
            onFrameAvailable?()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let sourceSnapshotLayer {
            CATransaction.setCompletionBlock { withExtendedLifetime(previous) {} }
            sourceSnapshotLayer.contents = snapshot.image
        } else {
            if let scene {
                for item in scene.source {
                    contents[item.handle]?.removeAll(where: \.isSource)
                    if contents[item.handle]?.isEmpty == true { contents[item.handle] = nil }
                }
            }
            let layer = makeSourceSnapshotLayer(snapshot)
            sourceLayer.sublayers = [layer]
            sourceSnapshotLayer = layer
        }
        CATransaction.commit()
        if previous == nil { panel?.showWithSourceSnapshot() }
    }

    func update(sourceOffset: CGVector, destinationOffset: CGVector) {
        panel?.update(sourceOffset: sourceOffset, destinationOffset: destinationOffset)
    }

    func stop() {
        onFrameAvailable = nil
        isWarming = false
        let previous = presentation
        let snapshot = sourceSnapshotLayer == nil ? nil : sourceSnapshot
        dropSourceSnapshot()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let replacement = panel?.replacement?.previous
        CATransaction.setCompletionBlock { withExtendedLifetime((previous, snapshot, replacement)) {} }
        if let panel {
            ownedWindowRegistry.unregister(panel)
            panel.orderOut(nil)
            panel.close()
            backdrop.clear()
        }
        panel = nil
        scene = nil
        presentation = nil
        contents.removeAll()
        capture.clear()
        CATransaction.commit()
    }

    func release() {
        stop()
        backdrop.clear()
        capture.releaseCache(reason: .shutdown)
    }
}

extension WorkspaceSwipePreview {
    func prepare(source: [Item], destination: [Item], monitor: Monitor, workingFrame: CGRect? = nil) {
        let scene = scaled(Scene(
            source: source, destination: destination, monitor: monitor, workingFrame: workingFrame,
            sourceWorkspace: nil
        ), raising: false)
        if panel == nil, snapshotKey != scene.key { dropSourceSnapshot() }
        prepareBackdrop(for: monitor)
        reconcile(scene, includeSource: needsSourceWindows, warming: false)
    }

    private var needsSourceWindows: Bool {
        sourceSnapshotTask == nil && sourceSnapshot == nil
    }

    func startPresentationCaptures() {
        guard let scene else { return }
        reconcile(scene, includeSource: needsSourceWindows, warming: false)
    }

    func warm(
        source: [Item], destination: [Item], monitor: Monitor, workingFrame: CGRect? = nil,
        sourceWorkspace: WorkspaceDescriptor.ID? = nil
    ) {
        guard panel == nil else { return }
        let scene = scaled(Scene(
            source: source, destination: destination, monitor: monitor, workingFrame: workingFrame,
            sourceWorkspace: sourceWorkspace
        ), raising: true)
        prepareBackdrop(for: monitor)
        let pending = sourceSnapshotTask != nil && snapshotKey == scene.key
        sourceFallback = pending ? scene : nil
        reconcile(scene, includeSource: !pending && sourceSnapshot?.key != scene.key, warming: true)
    }

    func captureSource(monitor: Monitor, workingFrame: CGRect? = nil, sourceWorkspace: WorkspaceDescriptor.ID? = nil) {
        guard panel == nil else { return }
        dropSourceSnapshot()
        guard hasCaptureAccess() else { return }
        let key = WorkspaceSwipeDisplaySnapshot.Key(monitor: monitor, frame: workingFrame, workspace: sourceWorkspace)
        if capture.isPresenting { capture.clear() }
        freshAfter = capture.coordinator.nextUse()
        snapshotKey = key
        contactDeadline = now() + WorkspaceSwipeDisplaySnapshot.refreshInterval
        takeSourceSnapshot(monitor: monitor)
    }

    private func startRefreshing(monitor: Monitor) {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let interval = WorkspaceSwipeDisplaySnapshot.refreshInterval
        timer.schedule(deadline: contactDeadline ?? now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in self?.refreshSource(monitor: monitor) }
        refreshTimer = timer
        timer.activate()
    }

    func refreshSource(monitor: Monitor) {
        guard refreshTimer != nil, sourceSnapshotTask == nil else { return }
        takeSourceSnapshot(monitor: monitor)
    }

    private func takeSourceSnapshot(monitor: Monitor) {
        guard let key = snapshotKey else { return }
        guard hasCaptureAccess() else {
            sourceSnapshotUnavailable(for: key)
            return
        }
        guard let reservation = capture.reserveSnapshot(bytes: key.estimatedBytes) else {
            FallbackFiringRecorder.shared.note(.capture, "workspaceSwipeSnapshotBudget")
            sourceSnapshotUnavailable(for: key)
            return
        }
        sourceSnapshotTask = Task { [weak self, captureDisplay] in
            guard !Task.isCancelled else { return }
            let image = await captureDisplay(monitor, key.frame)
            guard let self, !Task.isCancelled, snapshotKey == key else { return }
            sourceSnapshotTask = nil
            guard hasCaptureAccess(), let image, key.covers(image),
                  reservation.resize(to: image.bytesPerRow * image.height)
            else {
                _ = reservation.resize(to: 0)
                sourceSnapshotUnavailable(for: key)
                return
            }
            sourceFallback = nil
            adoptSourceSnapshot(SourceSnapshot(key: key, image: image, reservation: reservation))
        }
    }

    private func sourceSnapshotUnavailable(for key: WorkspaceSwipeDisplaySnapshot.Key) {
        guard snapshotKey == key else { return }
        contactDeadline = nil
        if !hasCaptureAccess() {
            freezeSource()
            if panel == nil { sourceSnapshot = nil }
            panel?.orderOut(nil)
            return
        }
        if sourceSnapshot != nil, panel != nil { return }
        sourceSnapshot = nil
        refreshTimer?.cancel()
        refreshTimer = nil
        let fallback = sourceFallback
        sourceFallback = nil
        if let scene {
            if scene.source.isEmpty { panel?.showWithSourceSnapshot() }
            reconcile(scene, includeSource: true, warming: false)
        } else if let fallback {
            reconcile(fallback, includeSource: true, warming: true)
        }
    }

    func freezeSource() {
        refreshTimer?.cancel()
        refreshTimer = nil
        sourceSnapshotTask?.cancel()
        sourceSnapshotTask = nil
        sourceFallback = nil
        panel?.cancelPendingReveal()
    }

    private func dropSourceSnapshot(chaining: Bool = false) {
        freezeSource()
        contactDeadline = nil
        if !chaining { freshAfter = nil }
        snapshotKey = nil
        sourceSnapshot = nil
        sourceSnapshotLayer = nil
    }

    func prefetch(shown: [Item], upcoming: [Item], monitor: Monitor, workingFrame: CGRect? = nil) {
        guard panel != nil else { return }
        let combined = !needsSourceWindows
        let scene = scaled(Scene(
            source: shown.filter { item in
                contents[item.handle]?.contains { !combined || !$0.isSource } == true
            }, destination: upcoming,
            monitor: monitor, workingFrame: workingFrame, sourceWorkspace: nil
        ), raising: false)
        let shownScale = self.scene?.windowScale ?? scene.windowScale
        let live = scene.requests(for: scene.source, scale: max(shownScale, scene.windowScale))
        let next = scene.requests(for: scene.destination)
        capture.discardInsufficientPreviews(for: next + live)
        let liveHandles = Set(live.map(\.handle))
        let missing = next.filter { request in
            if combined, self.scene?.source.contains(where: { $0.handle === request.handle }) == true { return false }
            if capture.preview(satisfying: request) == nil { return true }
            return !isCurrent(request.handle)
        }
        capture.reconcile(
            represented: liveHandles.union(next.map(\.handle)),
            visible: live + missing,
            retainingUnrepresentedPreviews: true,
            firstFrameHandles: Set(missing.map(\.handle)).subtracting(liveHandles),
            requiresFreshFrames: freshAfter != nil
        )
    }

    private func scaled(_ scene: consuming Scene, raising: Bool) -> Scene {
        let fitting = scene.sharpBytes <= WorkspaceSwipeDisplaySnapshot.sharpSetBudget ? scene.key.scale : 1
        if !raising, let sessionScale, sessionScale.display == scene.key.scale {
            scene.windowScale = min(sessionScale.windows, fitting)
        } else {
            scene.windowScale = fitting
        }
        sessionScale = (scene.key.scale, scene.windowScale)
        return scene
    }

    private func prepareBackdrop(for monitor: Monitor) {
        if !backdrop.hasImage(for: monitor), hasCaptureAccess() { _ = backdrop.image(for: monitor) }
    }

    private func reconcile(_ scene: Scene, includeSource: Bool, warming: Bool) {
        let destination = scene.requests(for: scene.destination)
        let requests = includeSource ? destination + scene.requests(for: scene.source) : destination
        capture.discardInsufficientPreviews(for: requests)
        let requested = warming
            ? requests.filter { staleWindows.contains($0.handle) || capture.preview(satisfying: $0) == nil } : requests
        isWarming = warming
        capture.reconcile(
            represented: Set(requests.map(\.handle)),
            visible: requested,
            retainingUnrepresentedPreviews: true,
            firstFrameOnly: warming,
            requiresFreshFrames: !staleWindows.isEmpty || (!warming && freshAfter != nil)
        )
    }

    private func captureReadinessChanged() {
        if isWarming, !capture.hasPendingFirstFrames {
            isWarming = false
            capture.clear()
        } else if let panel, panel.replacement != nil, !hasCaptureAccess() {
            panel.orderOut(nil)
        } else if !capture.hasPendingFirstFrames, hasCaptureAccess() {
            panel?.stopWaitingForDestination()
        }
    }

    private func isCurrent(_ handle: WindowHandle) -> Bool {
        guard let freshAfter else { return true }
        return (capture.previewCache[handle]?.capturedAt ?? 0) > freshAfter
    }

    private func readyFrames(for items: [Item], scale: CGFloat) -> [WindowHandle: OverviewPreviewFrame]? {
        guard !items.isEmpty else { return [:] }
        let requests = items.map { $0.captureRequest(backingScale: scale) }
        capture.discardInsufficientPreviews(for: requests)
        var result: [WindowHandle: OverviewPreviewFrame] = [:]
        result.reserveCapacity(items.count)
        for (item, request) in zip(items, requests) {
            if freshAfter == nil, staleWindows.contains(item.handle) { return nil }
            guard item.token == request.token, let frame = capture.preview(satisfying: request) else { return nil }
            if isCurrent(item.handle) { result[item.handle] = frame }
        }
        return result
    }

    private func updatePreview(_ frame: OverviewPreviewFrame, for handle: WindowHandle) {
        guard let presentation, let layers = contents[handle] else { return }
        for content in layers where content.request.token == handle.token && frame.covers(content.request) {
            guard content.preview !== frame, !content.isSource || needsSourceWindows else { continue }
            let first = content.preview == nil
            presentation.retainAdmitted(frame)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.update(frame, presentation: presentation)
            CATransaction.commit()
            if first, hasCaptureAccess() {
                panel?.receivedFrame(source: content.isSource)
                if !content.isSource { panel?.receivedReturnFrame() }
            }
        }
    }
}
