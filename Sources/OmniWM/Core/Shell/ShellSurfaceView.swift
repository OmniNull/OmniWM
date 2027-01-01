// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import OmniWMShellCore

final class ShellSurfaceView: NSView {
    weak var surface: ShellWidgetSurface?
    var cursorState = ShellCursorState()
    var barAnchor: CGPoint?
    var barOffset = CGPoint.zero
    var edgeReach: NSEdgeInsets?
    private(set) var isResizingBar = false
    private var pressOffset = CGPoint.zero

    override var isFlipped: Bool {
        true
    }

    init(container: CALayer) {
        super.init(frame: .zero)
        let host = CALayer()
        host.isGeometryFlipped = true
        host.addSublayer(container)
        layer = host
        wantsLayer = true
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if isResizingBar { endBarResize() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        let observed = [
            (NSWindow.didChangeOcclusionStateNotification, #selector(occlusionChanged)),
            (NSWindow.didMoveNotification, #selector(moved)),
            (NSWindow.didResizeNotification, #selector(moved))
        ]
        for (name, selector) in observed {
            center.removeObserver(self, name: name, object: nil)
            if let window {
                center.addObserver(self, selector: selector, name: name, object: window)
            }
        }
        occlusionChanged()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        surface?.updateColorSpace(window?.colorSpace?.cgColorSpace)
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
        if let superview {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(moved),
                name: NSView.frameDidChangeNotification,
                object: superview
            )
        }
    }

    @objc private func occlusionChanged() {
        surface?.setVisible(window?.occlusionState.contains(.visible) == true)
        if window?.occlusionState.contains(.visible) != true { surface?.setManipulationCursor(false, at: nil) }
    }

    override func layout() {
        super.layout()
        surface?.layoutTextInputs()
        surface?.realizeTextInputFocus()
    }

    @objc private func moved() {
        surface?.onMove?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let hit = super.hitTest(point), hit !== self,
           surface?.allowsNativeHit(hit, at: convert(point, from: superview)) != false { return hit }
        let raw = convert(point, from: superview)
        guard let surface, let location = barLocation(raw), surface.hasAction(at: location) else { return nil }
        return self
    }

    override var acceptsFirstResponder: Bool {
        surface?.focusAxis != nil || surface?.declaredFocus == true || surface?.onUnhandledEscape != nil
    }

    override func keyDown(with event: NSEvent) {
        traceInput(event) {
            if surface?.handleDeclaredKey(event) != true,
               surface?.handleKey(event.keyCode, shift: event.modifierFlags.contains(.shift)) != true
            {
                if event.keyCode == UInt16(kVK_Escape), surface?.hasFocusedTextInput != true,
                   let cancel = surface?.onUnhandledEscape
                {
                    cancel()
                } else {
                    super.keyDown(with: event)
                }
            }
        }
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned, surface?.hasFocusedTextInput != true { surface?.blurDeclaredFocus() }
        return resigned
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        traceInput(event) {
            guard let point = pressLocation(of: event) else { return }
            let option = event.modifierFlags.contains(.option)
            if event.modifierFlags.contains(.control),
               surface?.openContextMenu(at: point, option: option) == true
            {
                return
            }
            surface?.press(at: point, event: inputEvent(event, button: .left), timestamp: event.timestamp)
            if surface?.routeNativeInput(event, at: point) == true { return }
            surface?.prepareResourceDrag(at: point)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        traceInput(event) {
            guard let point = pressLocation(of: event) else { return }
            if surface?.openContextMenu(at: point, option: event.modifierFlags.contains(.option)) != true {
                surface?.press(
                    at: point,
                    button: .right,
                    event: inputEvent(event, button: .right),
                    timestamp: event.timestamp
                )
            }
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        traceInput(event) {
            release(event, button: .right)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        traceInput(event) { scroll(event) }
    }

    private func scroll(_ event: NSEvent) {
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? -1 : 1
        var scroll = ShellEvent(button: .none, modifiers: event.modifierFlags)
        scroll.dx = Double(event.scrollingDeltaX * sign)
        scroll.dy = Double(event.scrollingDeltaY * sign)
        scroll.precise = event.hasPreciseScrollingDeltas
        scroll.phase = Self.phase(event.phase)
        scroll.momentum = Self.momentum(event.momentumPhase)
        let lines: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
        let content = CGPoint(x: -event.scrollingDeltaX * lines, y: -event.scrollingDeltaY * lines)
        let momentum = !event.momentumPhase.isEmpty
        if surface?.scroll(
            at: pointerLocation(of: event),
            event: scroll,
            content: content,
            momentum: momentum,
            timestamp: event.timestamp
        ) != true {
            super.scrollWheel(with: event)
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2 else { return }
        traceInput(event) {
            guard let point = pressLocation(of: event) else { return }
            surface?.press(
                at: point, button: .middle, event: inputEvent(event, button: .middle), timestamp: event.timestamp
            )
        }
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else { return }
        traceInput(event) {
            release(event, button: .middle)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        traceInput(event) {
            let point = dragLocation(of: event)
            if surface?.dragResources(with: event, at: point) == true { return }
            surface?.drag(to: point, screen: screenLocation(of: event), timestamp: event.timestamp)
        }
    }

    override func rightMouseDragged(with event: NSEvent) {
        traceInput(event) { surface?.drag(
            to: dragLocation(of: event),
            screen: screenLocation(of: event),
            timestamp: event.timestamp
        ) }
    }

    override func otherMouseDragged(with event: NSEvent) {
        guard event.buttonNumber == 2 else { return }
        traceInput(event) { surface?.drag(
            to: dragLocation(of: event),
            screen: screenLocation(of: event),
            timestamp: event.timestamp
        ) }
    }

    override func mouseUp(with event: NSEvent) {
        traceInput(event) {
            surface?.resourceDragTracker?.cancel()
            if surface?.endDrag(at: screenLocation(of: event)) == true {
                return
            }
            release(event, button: .left)
        }
    }

    private func release(_ event: NSEvent, button: ShellEvent.Button) {
        guard let surface else { return }
        let raw = insideLocation(dragLocation(of: event), on: surface)
        let mapped = barLocation(raw)
        surface.releaseFromMouse(
            visiblePoint: raw, at: mapped, event: inputEvent(event, button: button), timestamp: event.timestamp
        )
    }

    private func inputEvent(_ event: NSEvent, button: ShellEvent.Button) -> ShellEvent {
        var input = ShellEvent(button: button, modifiers: event.modifierFlags)
        input.clicks = event.clickCount
        return input
    }

    static func phase(_ phase: NSEvent.Phase) -> ShellEvent.Phase? {
        if phase.contains(.cancelled) { return .cancelled }
        if phase.contains(.ended) { return .ended }
        if phase.contains(.began) || phase.contains(.mayBegin) { return .began }
        return phase.isEmpty ? nil : .changed
    }

    static func momentum(_ phase: NSEvent.Phase) -> ShellEvent.Momentum {
        if phase.contains(.ended) || phase.contains(.cancelled) { return .ended }
        if phase.contains(.began) { return .began }
        return phase.isEmpty ? .none : .changed
    }

    private func screenLocation(of event: NSEvent) -> CGPoint {
        window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        surface?.draggingResource(sender) ?? []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        surface?.draggingResource(sender) ?? []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        surface?.cancelResourceDrop()
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        surface?.cancelResourceDrop()
        surface?.onResourceDragEnd?()
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        surface?.draggingResource(sender).contains(.copy) == true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        surface?.performResourceDrop(sender) == true
    }

    override func mouseEntered(with event: NSEvent) {
        traceInput(event) { hover(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        traceInput(event) { hover(with: event) }
    }

    override func cursorUpdate(with event: NSEvent) {
        hover(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        traceInput(event) { surface?.hover(at: nil) }
    }

    private func traceInput(_ event: NSEvent, _ body: () -> Void) {
        guard var trace = ShellFrameTrace.shared.makeContext() else {
            body()
            return
        }
        trace.display = window?.screen?.displayId ?? 0
        ShellFrameTraceDisplayLink.prepare(screen: window?.screen)
        ShellFrameTrace.shared.record(.init(
            event: .input,
            context: trace,
            inputTimestamp: event.timestamp,
            detail: "type=\(event.type.rawValue)"
        ))
        ShellFrameTrace.$context.withValue(trace, operation: body)
    }

    func command(at event: NSEvent) -> String? {
        guard let point = barLocation(pointerLocation(of: event)) else { return nil }
        return surface?.command(at: point)
    }

    private func location(of event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private func hover(with event: NSEvent) {
        guard let surface else { return }
        surface.hover(at: insideLocation(location(of: event), on: surface))
    }

    private func pointerLocation(of event: NSEvent) -> CGPoint {
        let point = location(of: event)
        return surface.map { insideLocation(point, on: $0) } ?? point
    }

    private func pressLocation(of event: NSEvent) -> CGPoint? {
        let raw = location(of: event)
        let point = pointerLocation(of: event)
        pressOffset = CGPoint(x: point.x - raw.x, y: point.y - raw.y)
        return barLocation(point)
    }

    private func dragLocation(of event: NSEvent) -> CGPoint {
        let raw = location(of: event)
        return CGPoint(x: raw.x + pressOffset.x, y: raw.y + pressOffset.y)
    }

    func resizeBar(from prior: CGSize, to size: CGSize, alignment: CGPoint) {
        barOffset.x += (size.width - prior.width) * alignment.x
        barOffset.y += (size.height - prior.height) * alignment.y
        if !isResizingBar {
            isResizingBar = true
            (window?.contentView as? WorkspaceBarHostingView)?.trackResize(of: self)
        }
    }

    private func endBarResize() {
        isResizingBar = false
        (window?.contentView as? WorkspaceBarHostingView)?.endResize(of: self)
    }

    func hitsResizingWidget(at raw: CGPoint) -> Bool {
        guard let point = barLocation(raw), isResizingBar else { return false }
        return surface?.hasAction(at: point) == true
    }

    fileprivate func barLocation(_ raw: CGPoint) -> CGPoint? {
        guard isResizingBar, let surface, let top = window?.contentView,
              let stage = top.layer?.presentation(), let container = surface.scene.container.presentation(),
              let root = container.sublayers?.first else { return raw }
        if root.bounds.size == surface.size, bounds.size == surface.size, container.position == barOffset {
            endBarResize()
            return raw
        }
        let point = container.convert(top.convert(raw, from: self), from: stage)
        guard let hit = root.hitTest(point), !hit.bounds.isEmpty else { return nil }
        let local = hit.convert(point, from: container)
        let model = hit.model()
        let from = hit.bounds
        let to = model.bounds
        let mapped = CGPoint(
            x: to.minX + (local.x - from.minX) * to.width / from.width,
            y: to.minY + (local.y - from.minY) * to.height / from.height
        )
        return model.convert(mapped, to: root.model())
    }
}

extension ShellSurfaceView {
    fileprivate func insideLocation(_ point: CGPoint, on surface: ShellWidgetSurface) -> CGPoint {
        if isResizingBar, barLocation(point) != nil { return point }
        return edgeLocation(point, on: surface) ?? point
    }

    private func edgeLocation(_ point: CGPoint, on surface: ShellWidgetSurface) -> CGPoint? {
        guard let edgeReach else { return nil }
        let shown = surface.visibleBounds ?? bounds
        guard !shown.contains(point), !shown.isEmpty,
              point.x >= shown.minX - edgeReach.left, point.y >= shown.minY - edgeReach.top,
              edgeReach.right > 0 ? point.x <= shown.maxX + edgeReach.right : point.x < shown.maxX,
              edgeReach.bottom > 0 ? point.y <= shown.maxY + edgeReach.bottom : point.y < shown.maxY
        else { return nil }
        let halfPixel = 0.5 / surface.scale
        return CGPoint(
            x: min(max(point.x, shown.minX + halfPixel), shown.maxX - halfPixel),
            y: min(max(point.y, shown.minY + halfPixel), shown.maxY - halfPixel)
        )
    }

    func hitsEdge(at raw: CGPoint) -> Bool {
        guard let surface, let inside = edgeLocation(raw, on: surface), let point = barLocation(inside)
        else { return false }
        return surface.hasAction(at: point)
    }
}
