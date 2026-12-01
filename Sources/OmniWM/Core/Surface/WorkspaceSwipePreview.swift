// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import IOSurface
import QuartzCore

@MainActor
final class WorkspaceSwipePreview {
    struct Item {
        let handle: WindowHandle
        let token: WindowToken
        let frame: CGRect

        init(handle: WindowHandle, frame: CGRect) {
            self.handle = handle
            token = handle.token
            self.frame = frame
        }

        func captureRequest(backingScale: CGFloat) -> OverviewPreviewRequest {
            let scale = min(2, backingScale)
            return OverviewPreviewRequest(
                handle: handle,
                pixelWidth: Int(ceil(frame.width * scale)),
                pixelHeight: Int(ceil(frame.height * scale))
            )
        }
    }

    private final class Content {
        let layer = CALayer()
        var preview: OverviewPreviewFrame

        init(preview: OverviewPreviewFrame, frame: CGRect, scale: CGFloat) {
            self.preview = preview
            layer.frame = frame
            layer.contentsScale = scale
            layer.contentsGravity = .resize
            layer.contents = preview.surface
            layer.contentsRect = preview.contentsRect
        }

        func update(_ preview: OverviewPreviewFrame) {
            let previous = self.preview
            self.preview = preview
            CATransaction.setCompletionBlock { withExtendedLifetime(previous) {} }
            layer.contents = preview.surface
            layer.contentsRect = preview.contentsRect
        }
    }

    private let ownedWindowRegistry: OwnedWindowRegistry
    private let capture: OverviewThumbnailCapture
    let hasCaptureAccess: @MainActor () -> Bool
    private let backdrop: WorkspaceSwipeBackdrop
    private let captureDisplay: @MainActor (Monitor, CGRect) async -> CGImage?
    private var sourceSnapshot: CGImage?
    private var sourceSnapshotLayer: CALayer?
    private(set) var sourceSnapshotTask: Task<Void, Never>?
    private var previewBackingScale: CGFloat?
    private var previewCaptureScale: CGFloat?
    private var tokens: [WindowHandle: WindowToken] = [:]
    private var panel: WorkspaceSwipePreviewPanel?
    private var sourceLayer: CALayer?
    private var destinationLayer: CALayer?
    private var contents: [WindowHandle: [Content]] = [:]
    private(set) var isWarming = false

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
        captureDisplay: (@MainActor (Monitor, CGRect) async -> CGImage?)? = nil
    ) {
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
            maximumRetainedBytes: 512 * 1_024 * 1_024
        )
        capture.onPreview = { [weak self] handle, frame in
            self?.updatePreview(frame, for: handle)
        }
        capture.onReadinessChange = { [weak self] in self?.finishWarmupIfReady() }
    }

    isolated deinit {
        stop()
    }

    func remove(token: WindowToken) {
        tokens = tokens.filter { $0.value != token && $0.key.token != token }
        capture.remove(token: token)
    }

    func prepare(source: [Item], destination: [Item], monitor: Monitor, workingFrame: CGRect? = nil) {
        reconcile(
            source: source,
            destination: destination,
            monitor: monitor,
            workingFrame: workingFrame,
            warming: false
        )
    }

    func warm(source: [Item], destination: [Item], monitor: Monitor, workingFrame: CGRect? = nil) {
        guard panel == nil else { return }
        reconcile(source: source, destination: destination, monitor: monitor, workingFrame: workingFrame, warming: true)
    }

    func captureSource(monitor: Monitor, workingFrame: CGRect? = nil) {
        dropSourceSnapshot()
        guard panel == nil, hasCaptureAccess() else { return }
        let frame = workingFrame ?? monitor.visibleFrame
        sourceSnapshotTask = Task { [weak self, captureDisplay] in
            let image = await captureDisplay(monitor, frame)
            guard let self, !Task.isCancelled else { return }
            sourceSnapshotTask = nil
            sourceSnapshot = image
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            sourceSnapshotLayer?.contents = image
            CATransaction.commit()
        }
    }

    func freezeSource() {
        sourceSnapshotTask?.cancel()
        sourceSnapshotTask = nil
    }

    private func dropSourceSnapshot() {
        freezeSource()
        sourceSnapshot = nil
        sourceSnapshotLayer = nil
    }

    func prefetch(shown: [Item], upcoming: [Item], monitor: Monitor, workingFrame: CGRect? = nil) {
        let frame = workingFrame ?? monitor.visibleFrame
        let missing = upcoming.filter { $0.frame.intersects(frame) && capture.preview(for: $0.handle) == nil }
        guard panel != nil, !missing.isEmpty else { return }
        reconcile(
            source: shown, destination: missing, monitor: monitor, workingFrame: frame, warming: false,
            firstFrameHandles: Set(missing.map(\.handle))
        )
    }

    private func reconcile(
        source: [Item], destination: [Item], monitor: Monitor, workingFrame: CGRect?, warming: Bool,
        firstFrameHandles: Set<WindowHandle> = []
    ) {
        isWarming = false
        let frame = workingFrame ?? monitor.visibleFrame
        let items = (source + destination).filter { $0.frame.intersects(frame) }
        if !backdrop.hasImage(for: monitor), hasCaptureAccess() { _ = backdrop.image(for: monitor) }
        let represented = Set(items.map(\.handle))
        for item in items where tokens[item.handle] != nil && tokens[item.handle] != item.handle.token {
            capture.remove(handle: item.handle)
        }
        tokens = Dictionary(items.map { ($0.handle, $0.handle.token) }, uniquingKeysWith: { _, latest in latest })
        let backingScale = Self.scale(for: monitor)
        updatePreviewBackingScale(backingScale)
        // Keep the warm set's scale when a swipe narrows it to the two workspaces being shown.
        let scale = if let previewCaptureScale, !warming || items.isEmpty {
            previewCaptureScale
        } else {
            captureScaleFittingBudget(for: items, represented: represented, backingScale: backingScale)
        }
        if let previewCaptureScale, previewCaptureScale != scale { invalidatePreviewCacheForScaleChange() }
        previewCaptureScale = scale
        isWarming = warming
        let requested = warming ? items.filter { capture.preview(for: $0.handle) == nil } : items
        capture.reconcile(
            represented: represented,
            visible: requested.map { $0.captureRequest(backingScale: scale) },
            retainingUnrepresentedPreviews: true,
            firstFrameOnly: warming,
            firstFrameHandles: firstFrameHandles
        )
    }

    private func finishWarmupIfReady() {
        guard isWarming, !capture.hasPendingFirstFrames else { return }
        isWarming = false
        capture.clear()
    }

    func begin(source: [Item], destination: [Item], monitor: Monitor, workingFrame: CGRect? = nil) -> Bool {
        guard panel == nil, hasCaptureAccess() else { return false }
        guard let wallpaperImage = backdrop.image(for: monitor) else {
            backdrop.clear()
            return false
        }
        updatePreviewBackingScale(Self.scale(for: monitor))
        let frame = workingFrame ?? monitor.visibleFrame
        let source = source.filter { $0.frame.intersects(frame) }
        let destination = destination.filter { $0.frame.intersects(frame) }
        guard (source + destination).allSatisfy({
            tokens[$0.handle] == $0.handle.token && capture.preview(for: $0.handle) != nil
        }) else { return false }

        let panel = WorkspaceSwipePreviewPanel(frame: frame)
        let root = CALayer()
        root.frame = CGRect(origin: .zero, size: frame.size)
        root.masksToBounds = true
        let view = NSView(frame: root.frame)
        view.wantsLayer = true
        view.layer = root
        panel.contentView = view

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.addSublayer(makeWallpaperLayer(wallpaperImage, monitor: monitor, frame: frame))
        let (sourceLayer, destinationLayer) = makeWorkspaceLayers(
            source: source, destination: destination, monitor: monitor, frame: frame, image: wallpaperImage
        )
        destinationLayer.isHidden = true
        sourceSnapshotLayer = makeSourceSnapshotLayer(in: sourceLayer)
        root.addSublayer(sourceLayer)
        root.addSublayer(destinationLayer)
        self.sourceLayer = sourceLayer
        self.destinationLayer = destinationLayer
        self.panel = panel
        CATransaction.commit()

        ownedWindowRegistry.register(
            panel,
            surfaceId: "workspace-swipe-\(monitor.displayId)",
            policy: SurfacePolicy(
                kind: .workspaceSwipe,
                hitTestPolicy: .passthrough,
                capturePolicy: .excluded,
                suppressesManagedFocusRecovery: false
            )
        )
        panel.orderFrontRegardless()
        return true
    }

    func replace(source: [Item], destination: [Item], monitor: Monitor, workingFrame: CGRect? = nil) -> Bool {
        guard let root = panel?.contentView?.layer, hasCaptureAccess(),
              let wallpaperImage = backdrop.image(for: monitor)
        else { return false }
        let frame = workingFrame ?? monitor.visibleFrame
        let source = source.filter { $0.frame.intersects(frame) }
        let destination = destination.filter { $0.frame.intersects(frame) }
        guard (source + destination).allSatisfy({ capture.preview(for: $0.handle) != nil }) else { return false }
        reconcile(source: source, destination: destination, monitor: monitor, workingFrame: frame, warming: false)
        guard (source + destination).allSatisfy({
            tokens[$0.handle] == $0.handle.token && capture.preview(for: $0.handle) != nil
        }) else { return false }

        let previous = contents.values.flatMap { $0.map(\.preview) }
        dropSourceSnapshot()
        contents.removeAll()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { withExtendedLifetime(previous) {} }
        let (sourceLayer, destinationLayer) = makeWorkspaceLayers(
            source: source, destination: destination, monitor: monitor, frame: frame, image: wallpaperImage
        )
        destinationLayer.isHidden = true
        self.sourceLayer?.removeFromSuperlayer()
        self.destinationLayer?.removeFromSuperlayer()
        root.addSublayer(sourceLayer)
        root.addSublayer(destinationLayer)
        self.sourceLayer = sourceLayer
        self.destinationLayer = destinationLayer
        CATransaction.commit()
        return true
    }

    func update(sourceOffset: CGVector, destinationOffset: CGVector) {
        guard panel != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sourceLayer?.setAffineTransform(CGAffineTransform(translationX: sourceOffset.dx, y: sourceOffset.dy))
        destinationLayer?.setAffineTransform(CGAffineTransform(
            translationX: destinationOffset.dx,
            y: destinationOffset.dy
        ))
        destinationLayer?.isHidden = false
        CATransaction.commit()
    }

    func stop() {
        isWarming = false
        dropSourceSnapshot()
        let previous = contents.values.flatMap { $0.map(\.preview) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { withExtendedLifetime(previous) {} }
        if let panel {
            ownedWindowRegistry.unregister(panel)
            panel.orderOut(nil)
            panel.close()
            backdrop.clear()
        }
        panel = nil
        sourceLayer = nil
        destinationLayer = nil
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
    static func forEachBackToFrontIndex(in items: [Item], ranks: [UInt32: Int], draw: (Int) -> Void) {
        guard items.count > 1, !ranks.isEmpty else {
            items.indices.forEach(draw)
            return
        }
        func rank(at index: Int) -> Int? {
            guard let id = UInt32(exactly: items[index].token.windowId) else { return nil }
            return ranks[id]
        }
        withTemporaryAllocation(of: (index: Int, rank: Int).self, capacity: items.count) { ranked in
            for index in items.indices {
                if let rank = rank(at: index) { ranked.append((index, rank)) }
            }
            var elements = ranked.mutableSpan
            elements.withUnsafeMutableBufferPointer { buffer in
                var order = buffer
                order.sort { $0.rank > $1.rank }
            }
            var next = 0
            for index in items.indices {
                if rank(at: index) == nil {
                    draw(index)
                } else {
                    draw(ranked[next].index)
                    next += 1
                }
            }
        }
    }

    private func makeWorkspaceLayers(
        source: [Item], destination: [Item], monitor: Monitor, frame: CGRect, image: CGImage
    ) -> (CALayer, CALayer) {
        let scale = previewBackingScale ?? Self.scale(for: monitor)
        let ranks = source.count > 1 || destination.count > 1 ? SkyLight.shared.onScreenWindowRanksFrontToBack() : [:]

        func makeLayer(for items: [Item]) -> CALayer {
            let layer = CALayer()
            layer.frame = CGRect(origin: .zero, size: frame.size)
            layer.masksToBounds = true
            layer.addSublayer(makeWallpaperLayer(image, monitor: monitor, frame: frame))
            Self.forEachBackToFrontIndex(in: items, ranks: ranks) { index in
                let item = items[index]
                guard let preview = capture.preview(for: item.handle) else { return }
                let content = Content(
                    preview: preview,
                    frame: item.frame.offsetBy(dx: -frame.minX, dy: -frame.minY),
                    scale: scale
                )
                contents[item.handle, default: []].append(content)
                layer.addSublayer(content.layer)
            }
            return layer
        }
        return (makeLayer(for: source), makeLayer(for: destination))
    }

    private func makeSourceSnapshotLayer(in sourceLayer: CALayer) -> CALayer {
        let layer = CALayer()
        layer.frame = sourceLayer.bounds
        layer.contentsGravity = .resize
        layer.contents = sourceSnapshot
        sourceLayer.addSublayer(layer)
        return layer
    }

    private func makeWallpaperLayer(_ image: CGImage, monitor: Monitor, frame: CGRect) -> CALayer {
        let layer = CALayer()
        layer.frame = monitor.frame.offsetBy(dx: -frame.minX, dy: -frame.minY)
        layer.contentsGravity = .resizeAspectFill
        layer.contents = image
        return layer
    }

    private func updatePreview(_ frame: OverviewPreviewFrame?, for handle: WindowHandle) {
        guard let frame, tokens[handle] == handle.token, let layers = contents[handle] else { return }
        for content in layers {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.update(frame)
            CATransaction.commit()
        }
    }

    private func captureScaleFittingBudget(
        for items: [Item], represented: Set<WindowHandle>, backingScale: CGFloat
    ) -> CGFloat {
        guard backingScale > 1 else { return backingScale }
        var order: [ObjectIdentifier] = []
        let requests = OverviewThumbnailSizing.collectRequests(
            represented: represented,
            visible: items.map { $0.captureRequest(backingScale: backingScale) },
            selectedHandle: nil, sourceOrder: &order
        )
        var remaining = capture.availableRetainedBytes
        for request in requests.values {
            let rowBytes = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, request.pixelWidth * 4)
            // Allow extra rows for Core Video padding and IOSurface allocation overhead.
            let paddedHeight = request.pixelHeight + 8
            let bytes = IOSurfaceAlignProperty(kIOSurfaceAllocSize, rowBytes * paddedHeight)
            guard bytes <= remaining else { return 1 }
            remaining -= bytes
        }
        return backingScale
    }

    private func updatePreviewBackingScale(_ scale: CGFloat) {
        if let previewBackingScale, previewBackingScale != scale {
            invalidatePreviewCacheForScaleChange()
            previewCaptureScale = nil
        }
        previewBackingScale = scale
    }

    private func invalidatePreviewCacheForScaleChange() {
        isWarming = false
        capture.clear()
        capture.releaseCache(reason: .scaleChanged)
    }

    private static func scale(for monitor: Monitor) -> CGFloat {
        NSScreen.screens.first(where: { $0.displayId == monitor.displayId })?.backingScaleFactor ?? monitor.backingScale
    }
}

@MainActor
private final class WorkspaceSwipePreviewPanel: NSPanel {
    init(frame: CGRect) {
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        level = .screenSaver
        ignoresMouseEvents = true
        hasShadow = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }
}
