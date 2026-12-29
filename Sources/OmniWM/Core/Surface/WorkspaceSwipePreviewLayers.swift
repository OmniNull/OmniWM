// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import IOSurface
import QuartzCore

extension WorkspaceSwipePreview {
    @MainActor
    final class Content {
        let layer = CALayer()
        let request: OverviewPreviewRequest
        let isSource: Bool
        private(set) var preview: OverviewPreviewFrame?

        init(
            preview: OverviewPreviewFrame?, request: OverviewPreviewRequest, isSource: Bool, frame: CGRect,
            scale: CGFloat
        ) {
            self.preview = preview
            self.request = request
            self.isSource = isSource
            layer.frame = frame
            layer.contentsScale = scale
            layer.contentsGravity = .resize
            if let preview {
                layer.contents = preview.surface
                layer.contentsRect = preview.layerContentsRect
            }
        }

        func update(_ preview: OverviewPreviewFrame, presentation: PreviewCaptureCoordinator.Presentation) {
            if let previous = self.preview {
                let retirement = RetiredFrame(previous, presentation: presentation)
                CATransaction.setCompletionBlock { withExtendedLifetime(retirement) {} }
            }
            self.preview = preview
            layer.contents = preview.surface
            layer.contentsRect = preview.layerContentsRect
        }
    }

    @MainActor
    private final class RetiredFrame {
        private let frame: OverviewPreviewFrame
        private let presentation: PreviewCaptureCoordinator.Presentation

        init(_ frame: OverviewPreviewFrame, presentation: PreviewCaptureCoordinator.Presentation) {
            self.frame = frame
            self.presentation = presentation
        }

        isolated deinit {
            presentation.release(frame)
        }
    }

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

    struct LayerLayout {
        let frame: CGRect
        let monitorFrame: CGRect
        let wallpaper: CGImage
        let scale: CGFloat
        let ranks: [UInt32: Int]
    }

    func makeWorkspaceLayer(
        items: [Item], source: Bool, layout: borrowing LayerLayout, frames: [WindowHandle: OverviewPreviewFrame]
    ) -> CALayer {
        let frame = layout.frame
        let scale = layout.scale
        let layer = CALayer()
        layer.frame = CGRect(origin: .zero, size: frame.size)
        layer.masksToBounds = true
        layer.addSublayer(makeWallpaperLayer(layout.wallpaper, monitorFrame: layout.monitorFrame, frame: frame))
        Self.forEachBackToFrontIndex(in: items, ranks: layout.ranks) { index in
            let item = items[index]
            let content = Content(
                preview: frames[item.handle], request: item.captureRequest(backingScale: scale), isSource: source,
                frame: item.frame.offsetBy(dx: -frame.minX, dy: -frame.minY), scale: scale
            )
            contents[item.handle, default: []].append(content)
            layer.addSublayer(content.layer)
        }
        return layer
    }

    func makeSourceSnapshotLayer(_ snapshot: SourceSnapshot) -> CALayer {
        let layer = CALayer()
        layer.frame = CGRect(origin: .zero, size: snapshot.key.frame.size)
        layer.contentsScale = snapshot.key.scale
        layer.contentsGravity = .resize
        layer.contents = snapshot.image
        return layer
    }

    func makeWallpaperLayer(_ image: CGImage, monitorFrame: CGRect, frame: CGRect) -> CALayer {
        let layer = CALayer()
        layer.frame = monitorFrame.offsetBy(dx: -frame.minX, dy: -frame.minY)
        layer.contentsGravity = .resizeAspectFill
        layer.contents = image
        return layer
    }
}

@MainActor
final class WorkspaceSwipePreviewPanel: NSPanel {
    struct Previous: Sendable {
        let snapshot: WorkspaceSwipePreview.SourceSnapshot?
        let presentation: PreviewCaptureCoordinator.Presentation?
    }

    struct Replacement {
        let previous: Previous
        let source: CALayer
        let destination: CALayer
        var remaining: Int
    }

    private(set) var replacement: Replacement?
    private(set) var sourceLayer: CALayer?
    private var destinationLayer: CALayer?
    let root = CALayer()

    func install(_ source: CALayer, _ destination: CALayer, returning: Previous? = nil, count: Int = 0) {
        if let returning {
            replacement = Replacement(previous: returning, source: source, destination: destination, remaining: count)
            swap(&sourceLayer, &destinationLayer)
            sourceLayer?.isHidden = false
            return
        }
        guard let wallpaper = root.sublayers?.first else { return }
        root.sublayers = [wallpaper, source, destination]
        sourceLayer = source
        destinationLayer = destination
    }

    func update(sourceOffset: CGVector, destinationOffset: CGVector) {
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

    func receivedReturnFrame() {
        guard replacement != nil else { return }
        replacement?.remaining -= 1
        guard replacement?.remaining == 0, let replacement, let sourceLayer, let destinationLayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.replacement = nil
        CATransaction.setCompletionBlock { [previous = replacement.previous] in withExtendedLifetime(previous) {} }
        replacement.source.setAffineTransform(sourceLayer.affineTransform())
        replacement.destination.setAffineTransform(destinationLayer.affineTransform())
        replacement.destination.isHidden = false
        install(replacement.source, replacement.destination)
        CATransaction.commit()
    }

    private var sourceRemaining: Int
    private var destinationRemaining: Int

    func showIfReady() {
        guard sourceRemaining == 0, destinationRemaining == 0 else { return }
        orderFrontRegardless()
    }

    func receivedFrame(source: Bool) {
        if source {
            guard sourceRemaining > 0 else { return }
            sourceRemaining -= 1
        } else {
            guard destinationRemaining > 0 else { return }
            destinationRemaining -= 1
        }
        showIfReady()
    }

    func showWithSourceSnapshot() {
        guard sourceRemaining > 0 else { return }
        sourceRemaining = 0
        showIfReady()
    }

    func stopWaitingForDestination() {
        guard destinationRemaining > 0 else { return }
        destinationRemaining = 0
        showIfReady()
    }

    func cancelPendingReveal() {
        sourceRemaining = 0
        destinationRemaining = 0
    }

    init(frame: CGRect, waitingForSource: Int, waitingForDestination: Int) {
        sourceRemaining = waitingForSource
        destinationRemaining = waitingForDestination
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        root.frame = CGRect(origin: .zero, size: frame.size)
        root.masksToBounds = true
        let view = NSView(frame: root.frame)
        view.wantsLayer = true
        view.layer = root
        contentView = view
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
