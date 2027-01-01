// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
struct ShellWidgetSlot: View {
    let widget: WorkspaceBarShellWidget
    let view: NSView?
    var cuttable = false
    var resizeAnchor: CGPoint?

    var body: some View {
        ShellWidgetSlotHost(widget: widget, view: view, cuttable: cuttable, resizeAnchor: resizeAnchor)
            .id(view.map(ObjectIdentifier.init))
    }
}

@MainActor
private struct ShellWidgetSlotHost: NSViewRepresentable {
    let widget: WorkspaceBarShellWidget
    let view: NSView?
    let cuttable: Bool
    let resizeAnchor: CGPoint?

    func makeNSView(context _: Context) -> ShellWidgetClipView {
        ShellWidgetClipView(content: view, widgetID: widget.id)
    }

    func updateNSView(_ clip: ShellWidgetClipView, context _: Context) {
        update(clip)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView clip: ShellWidgetClipView, context _: Context) -> CGSize? {
        update(clip)
        guard cuttable else { return widget.size }
        return CGSize(
            width: min(proposal.width ?? widget.size.width, widget.size.width),
            height: min(proposal.height ?? widget.size.height, widget.size.height)
        )
    }

    private func update(_ clip: ShellWidgetClipView) {
        (view as? ShellSurfaceView)?.barAnchor = resizeAnchor
        clip.update(surface: widget.size, keepsEnd: widget.lane == .trailing)
    }
}

final class ShellWidgetClipView: NSView {
    let content: NSView?
    let widgetID: String
    private var surface = CGSize.zero
    private var keepsEnd = false

    init(content: NSView?, widgetID: String) {
        self.widgetID = widgetID
        self.content = content
        super.init(frame: .zero)
        if let content { addSubview(content) }
    }

    required init?(coder _: NSCoder) {
        nil
    }

    override var isFlipped: Bool {
        true
    }

    var isCut: Bool {
        bounds.width < surface.width || bounds.height < surface.height
    }

    fileprivate func update(surface: CGSize, keepsEnd: Bool) {
        guard surface != self.surface || keepsEnd != self.keepsEnd else { return }
        self.surface = surface
        self.keepsEnd = keepsEnd
        applyCut()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        applyCut()
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        applyCut()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyCut()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyCut()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
        if let superview {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(superviewMoved),
                name: NSView.frameDidChangeNotification,
                object: superview
            )
        }
    }

    @objc private func superviewMoved() {
        applyCut()
        NotificationCenter.default.post(name: NSView.frameDidChangeNotification, object: self)
    }

    private var shell: ShellWidgetSurface? {
        (content as? ShellSurfaceView)?.surface
    }

    private func applyCut() {
        if let content, content.superview !== self { return }
        clipsToBounds = isCut
        let scrolls = shell?.layout.scrolls(cutTo: bounds.size) == true
        let origin = keepsEnd && !scrolls
            ? CGPoint(x: min(0, bounds.width - surface.width), y: min(0, bounds.height - surface.height))
            : .zero
        content?.frame = CGRect(origin: pixelAligned(origin), size: surface)
        if let content, let shell {
            shell.placeBarContent()
            let shown = content.bounds.intersection(content.convert(bounds, from: self))
            shell.setRootLimit(isCut && shell.layout.limit(showing: shown) != nil ? shown.size : nil)
            shell.setVisibleBounds(isCut ? shown : nil)
            shell.onScroll = { [weak self] in self?.applyFade() }
        }
        applyEdgeReach()
        applyFade()
    }

    func applyEdgeReach() {
        guard let view = content as? ShellSurfaceView else { return }
        let bar = window?.contentView as? WorkspaceBarHostingView
        view.edgeReach = bar?.edgeReach(of: convert(view.frame.intersection(bounds), to: bar))
    }

    private func applyFade() {
        guard isCut, let shell, let scroll = shell.rootScroll, scroll.limit > 0 else {
            layer?.mask = nil
            return
        }
        let vertical = shell.layout.rootScroll == .column
        let length = vertical ? bounds.height : bounds.width
        guard length > 0 else { return }
        wantsLayer = true
        let mask = layer?.mask as? CAGradientLayer ?? CAGradientLayer()
        let fade = min(ShellWidgetSurface.scrollFade, length / 2)
        let start = min(fade, scroll.offset) / length
        let end = min(fade, scroll.limit - scroll.offset) / length
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = bounds
        mask.startPoint = vertical ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 0, y: 0.5)
        mask.endPoint = vertical ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 1, y: 0.5)
        mask.colors = [CGColor.clear, CGColor.black, CGColor.black, CGColor.clear]
        mask.locations = [0, start, 1 - end, 1].map { NSNumber(value: Double($0)) }
        CATransaction.commit()
        layer?.mask = mask
    }

    private func pixelAligned(_ origin: CGPoint) -> CGPoint {
        guard let window, window.backingScaleFactor < 2 else { return origin }
        return backingAlignedRect(CGRect(origin: origin, size: .zero), options: .alignAllEdgesNearest).origin
    }
}
