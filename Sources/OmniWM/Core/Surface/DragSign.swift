// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class DragSign {
    private static let fillShare: CGFloat = 0.13
    private static let homeShare: CGFloat = 0.5
    private static let narrowestArea: CGFloat = 24
    private static let widestWords: CGFloat = 420
    private static let margin: CGFloat = 8
    private static let moveDuration: TimeInterval = 0.14
    private static let defaultCornerRadius: CGFloat = 16

    struct Look {
        let icon: CGImage?
        let palette: OverviewRenderPalette
        var cornerRadius: CGFloat?
    }

    let root = CALayer()
    private let mark = CALayer()
    private let pill = OverviewPillLayer()
    private var panel: DragSignPanel?
    private var accent = OverviewRenderPalette.default.selectedLabel
    private var metrics = OverviewMetrics()
    private var cornerRadius = DragSign.defaultCornerRadius
    private(set) var pointer = CGPoint.zero
    private(set) var display = CGRect.zero

    var isPrepared: Bool {
        panel != nil
    }

    private(set) var landing: DragLanding?
    private(set) var words = ""

    init() {
        mark.cornerCurve = .continuous
        pill.root.anchorPoint = .zero
        pill.root.shadowOpacity = 0.35
        pill.root.shadowRadius = 9
        pill.root.shadowOffset = CGSize(width: 0, height: -3)
        for layer in [mark, pill.root] { root.addSublayer(layer) }
    }

    func dress(_ look: Look, on display: CGRect, contentsScale: CGFloat) {
        self.display = display
        metrics = OverviewMetrics(displaySize: display.size)
        cornerRadius = look.cornerRadius ?? Self.defaultCornerRadius
        accent = look.palette.selectedLabel
        root.frame = CGRect(origin: .zero, size: display.size)
        pill.dress(icon: look.icon, palette: look.palette, metrics: metrics, contentsScale: contentsScale)
    }

    func show(_ next: DragLanding, words: String, animated: Bool) {
        let isNew = landing == nil
        landing = next
        self.words = words
        draw(next, animated: animated && !isNew)
        if isNew { panel?.reveal() }
    }

    func follow(_ location: CGPoint) {
        guard location != pointer else { return }
        pointer = location
        guard landing != nil, !words.isEmpty else { return }
        OverviewRenderer.withoutAnimation { pill.root.position = wordsPosition }
    }

    func hide() {
        guard landing != nil else { return }
        landing = nil
        words = ""
        panel?.conceal()
    }

    func openPanel(on display: CGRect, in registry: OwnedWindowRegistry) -> CGFloat {
        if let panel {
            panel.setFrame(display, display: false)
            return panel.backingScaleFactor
        }
        let panel = DragSignPanel(frame: display, layer: root)
        self.panel = panel
        registry.register(
            panel, surfaceId: "drag-sign-\(ObjectIdentifier(panel).hashValue)",
            policy: SurfacePolicy(
                kind: .dragGhost, hitTestPolicy: .passthrough, capturePolicy: .excluded,
                suppressesManagedFocusRecovery: false
            ),
            visibilityProvider: { [weak self] in self?.landing != nil }
        )
        return panel.backingScaleFactor
    }

    func destroy(in registry: OwnedWindowRegistry?) {
        hide()
        guard let panel else { return }
        registry?.unregister(panel)
        panel.close()
        self.panel = nil
    }

    private func draw(_ landing: DragLanding, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(Self.moveDuration)
        let isHome = landing.place == .home
        let frame = landing.frame.isNull ? .zero : landing.frame.offsetBy(dx: -display.minX, dy: -display.minY)
        let isLine = min(frame.width, frame.height) < Self.narrowestArea
        mark.isHidden = frame.isEmpty
        mark.frame = frame
        mark.cornerRadius = isLine ? min(frame.width, frame.height) / 2 : cornerRadius
        mark.borderWidth = isLine ? 0 : (isHome ? 2 : 3)
        mark.borderColor = isHome ? accent.copy(alpha: Self.homeShare) : accent
        mark.backgroundColor = isLine ? accent : isHome ? nil : accent.copy(alpha: Self.fillShare)
        CATransaction.commit()
        OverviewRenderer.withoutAnimation {
            pill.show(
                .init(text: words, isValid: !isHome && landing.refusal == nil), widest: Self.widestWords * metrics.unit
            )
            let bounds = pill.root.bounds
            pill.root.shadowPath = CGPath(
                roundedRect: bounds, cornerWidth: bounds.height / 2, cornerHeight: bounds.height / 2, transform: nil
            )
            pill.root.position = wordsPosition
        }
    }

    private var wordsPosition: CGPoint {
        let size = pill.root.bounds.size
        let area = CGRect(origin: .zero, size: display.size).insetBy(dx: Self.margin, dy: Self.margin)
        return CGPoint(
            x: max(area.minX, min(pointer.x - display.minX + 17 * metrics.unit, area.maxX - size.width)),
            y: max(area.minY, min(pointer.y - display.minY - 24 * metrics.unit - size.height, area.maxY - size.height))
        )
    }
}

@MainActor
final class DragSignPanel: NSPanel {
    init(frame: CGRect, layer: CALayer) {
        super.init(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.draggingWindow)))
        ignoresMouseEvents = true
        hasShadow = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.layer = layer
        view.wantsLayer = true
        contentView = view
    }

    func reveal() {
        if !isVisible || !SkyLight.shared.transactionOrder(UInt32(windowNumber), .above) {
            orderFrontRegardless()
        }
    }

    func conceal() {
        if !SkyLight.shared.transactionOrder(UInt32(windowNumber), .out) {
            orderOut(nil)
        }
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }
}
