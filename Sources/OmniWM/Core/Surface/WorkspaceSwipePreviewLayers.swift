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
        private(set) var preview: OverviewPreviewFrame

        init(
            preview: OverviewPreviewFrame, request: OverviewPreviewRequest, isSource: Bool, frame: CGRect,
            scale: CGFloat
        ) {
            self.preview = preview
            self.request = request
            self.isSource = isSource
            layer.frame = frame
            layer.contentsScale = scale
            layer.contentsGravity = .resize
            layer.contents = preview.surface
            layer.contentsRect = preview.contentsRect
        }

        func update(_ preview: OverviewPreviewFrame, presentation: PreviewCaptureCoordinator.Presentation) {
            let retirement = RetiredFrames(self.preview, presentation: presentation)
            self.preview = preview
            CATransaction.setCompletionBlock { withExtendedLifetime(retirement) {} }
            layer.contents = preview.surface
            layer.contentsRect = preview.contentsRect
        }
    }

    private enum RetiredFrameStorage {
        case one(OverviewPreviewFrame)
        case many([OverviewPreviewFrame])
    }

    @MainActor
    final class RetiredFrames {
        private let frames: RetiredFrameStorage
        private let presentation: PreviewCaptureCoordinator.Presentation

        init(_ frame: OverviewPreviewFrame, presentation: PreviewCaptureCoordinator.Presentation) {
            frames = .one(frame)
            self.presentation = presentation
        }

        init(_ frames: [OverviewPreviewFrame], presentation: PreviewCaptureCoordinator.Presentation) {
            self.frames = .many(frames)
            self.presentation = presentation
        }

        isolated deinit {
            switch frames {
            case let .one(frame): presentation.release(frame)
            case let .many(frames):
                for frame in frames { presentation.release(frame) }
            }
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
            guard let preview = frames[item.handle] else { return }
            let content = Content(
                preview: preview, request: item.captureRequest(backingScale: scale), isSource: source,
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
    private var waitingForSourceFrames: Set<ObjectIdentifier>

    func showIfReady() {
        if waitingForSourceFrames.isEmpty { orderFrontRegardless() }
    }

    func showAfterRefreshing(_ handle: WindowHandle) -> Bool {
        guard !waitingForSourceFrames.isEmpty, waitingForSourceFrames.remove(ObjectIdentifier(handle)) != nil,
              waitingForSourceFrames.isEmpty
        else { return false }
        orderFrontRegardless()
        return true
    }

    func showWithSourceSnapshot() {
        guard !waitingForSourceFrames.isEmpty else { return }
        cancelPendingReveal()
        orderFrontRegardless()
    }

    func cancelPendingReveal() {
        waitingForSourceFrames.removeAll()
    }

    init(frame: CGRect, waitingFor source: [WorkspaceSwipePreview.Item]) {
        waitingForSourceFrames = Set(source.map { ObjectIdentifier($0.handle) })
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
