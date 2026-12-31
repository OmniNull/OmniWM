// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import IOSurface
import QuartzCore

@MainActor
final class OverviewDragGhost: NSPanel {
    let thumbnail = CALayer()
    private let root = CALayer()
    private let picture = CALayer()
    private let placeholder = CALayer()
    private let pill = OverviewPillLayer()
    private let metrics: OverviewMetrics
    private let accent: CGColor
    private let ownedWindowRegistry: OwnedWindowRegistry
    private var surfaceId: String?
    private(set) var preview: OverviewPreviewFrame?
    let pictureFrame: CGRect
    private static let largestPicture = CGSize(width: 154, height: 142)
    private static let widestLabel: CGFloat = 480

    init(
        originalFrame: CGRect,
        ownedWindowRegistry: OwnedWindowRegistry,
        appIcon: CGImage? = nil,
        palette: OverviewRenderPalette = .default,
        metrics: OverviewMetrics = OverviewMetrics()
    ) {
        self.ownedWindowRegistry = ownedWindowRegistry
        self.metrics = metrics
        accent = palette.selectedBorder
        let pictureSize = OverviewRenderGeometry.aspectFitRect(
            contentSize: originalFrame.size,
            in: CGRect(
                x: 0, y: 0, width: Self.largestPicture.width * metrics.unit,
                height: Self.largestPicture.height * metrics.unit
            )
        ).size
        let pillHeight = OverviewPillLayer.height(metrics)
        let size = CGSize(
            width: Self.widestLabel * metrics.unit, height: ceil(pictureSize.height + 8 * metrics.unit + pillHeight)
        )
        pictureFrame = CGRect(
            x: 0, y: size.height - pictureSize.height, width: pictureSize.width, height: pictureSize.height
        )
        super.init(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        ignoresMouseEvents = true
        hasShadow = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        alphaValue = 1
        configureLayers(size: size)
        picture.backgroundColor = palette.style.window
        placeholder.contents = appIcon
        pill.dress(icon: appIcon, palette: palette, metrics: metrics, contentsScale: backingScaleFactor)

        register()
    }

    private func register() {
        let surfaceId = "overview-drag-ghost-\(ObjectIdentifier(self).hashValue)"
        self.surfaceId = surfaceId
        ownedWindowRegistry.register(
            self,
            surfaceId: surfaceId,
            policy: SurfacePolicy(
                kind: .dragGhost,
                hitTestPolicy: .passthrough,
                capturePolicy: .excluded,
                suppressesManagedFocusRecovery: false
            )
        )
    }

    private func configureLayers(size: CGSize) {
        let view = NSView(frame: CGRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer = root
        contentView = view
        root.frame = view.bounds
        picture.frame = pictureFrame
        picture.cornerRadius = metrics.windowCornerRadius
        picture.masksToBounds = true
        picture.borderColor = accent
        picture.borderWidth = 2.3 * metrics.unit
        picture.opacity = 0.94
        root.addSublayer(picture)
        let iconSize = min(pictureFrame.width, pictureFrame.height) / 2
        placeholder.contentsGravity = .resizeAspect
        placeholder.frame = CGRect(
            x: (pictureFrame.width - iconSize) / 2, y: (pictureFrame.height - iconSize) / 2,
            width: iconSize, height: iconSize
        )
        picture.addSublayer(placeholder)
        thumbnail.contentsGravity = .resize
        thumbnail.frame = picture.bounds
        picture.addSublayer(thumbnail)
        pill.root.anchorPoint = .zero
        root.addSublayer(pill.root)
    }

    isolated deinit {
        destroy()
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }

    func updatePreview(_ frame: OverviewPreviewFrame?) {
        guard surfaceId != nil, preview !== frame else { return }
        let previous = preview
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { withExtendedLifetime(previous) {} }
        preview = frame
        thumbnail.contents = frame?.surface
        thumbnail.contentsRect = frame?.contentsRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let contentSize = frame.map {
            CGSize(
                width: CGFloat($0.surface.width) * $0.contentsRect.width,
                height: CGFloat($0.surface.height) * $0.contentsRect.height
            )
        } ?? .zero
        let height = contentSize.width > 0
            ? pictureFrame.width * contentSize.height / contentSize.width : pictureFrame.height
        thumbnail.frame = CGRect(
            x: 0, y: pictureFrame.height - height, width: pictureFrame.width, height: height
        )
        CATransaction.commit()
    }

    var feedbackText: String {
        pill.content.text
    }

    func updateFeedback(_ text: String, isValid: Bool) {
        OverviewRenderer.withoutAnimation {
            pill.show(OverviewPillLayer.Content(text: text, isValid: isValid), widest: root.bounds.width)
        }
    }

    func moveTo(cursorLocation: CGPoint) {
        guard surfaceId != nil else { return }
        var target = CGRect(origin: CGPoint(
            x: cursorLocation.x + 17 * metrics.unit,
            y: cursorLocation.y - frame.height - 20 * metrics.unit
        ), size: CGSize(width: max(pictureFrame.width, pill.root.frame.width), height: frame.height))
        if let screen = NSScreen.screen(containing: cursorLocation) {
            target = FloatingFrameGeometry.clamped(target, in: screen.frame)
        }
        setFrameOrigin(target.origin)
    }

    func showAt(cursorLocation: CGPoint) {
        guard surfaceId != nil else { return }
        moveTo(cursorLocation: cursorLocation)
        orderFrontRegardless()
    }

    func destroy() {
        guard let surfaceId else { return }
        updatePreview(nil)
        self.surfaceId = nil
        ownedWindowRegistry.unregister(surfaceId: surfaceId)
        orderOut(nil)
        close()
    }
}
