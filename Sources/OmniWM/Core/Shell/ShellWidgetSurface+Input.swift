// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import OmniWMScriptHost
import OmniWMShellCore
import QuartzCore

@MainActor
struct ShellCursorState {
    var manipulating = false
    private(set) var current: NSCursor?

    mutating func update(_ hovered: ElementCursor) -> Bool {
        let next: NSCursor?
        if manipulating {
            next = .closedHand
        } else {
            switch hovered {
            case .none: next = nil
            case .grab: next = .openHand
            case .pointer: next = .pointingHand
            }
        }
        guard current !== next else { return false }
        current = next
        (next ?? .arrow).set()
        return true
    }
}

extension ShellWidgetSurface {
    @discardableResult
    func setManipulationCursor(_ active: Bool, at point: CGPoint?) -> Bool {
        pointer = point
        view.cursorState.manipulating = active
        return updateCursor()
    }

    @discardableResult
    func updateCursor() -> Bool {
        let target = view.cursorState.manipulating ? .none : element(at: pointer) { $0.cursor != .none }
        let hovered = target.slot >= 0 ? layout.core.content(of: target).cursor : .none
        return view.cursorState.update(hovered)
    }

    func command(at point: CGPoint) -> String? {
        let target = element(at: point) { $0.action != 0 }
        guard target.slot >= 0, let text else { return nil }
        let action = layout.core.content(of: target).action
        guard action & OMNI_ACTION_HANDLER == 0, action != OMNI_ACTION_POPOUT else { return nil }
        return text.string(action)
    }

    func hasAction(at point: CGPoint) -> Bool {
        element(at: point) { $0.acceptsPointer }.slot >= 0
    }

    func drag(to point: CGPoint, screen: CGPoint, timestamp: TimeInterval = CACurrentMediaTime()) {
        if sliding.slot >= 0 {
            slide(sliding, to: point, phase: .changed)
            return
        }
        gesturePointer = point
        if updateGesture(at: point, timestamp: timestamp, event: pressCapture?.event ?? ShellEvent()) { return }
        if let capture = pressCapture, capture.content.hasPressEffect, layout.core.contains(capture.handle) {
            let inside = visibleBounds?.contains(point) != false && pressContains(capture.handle, point)
            if inside != pressInside { setPressed(capture.handle, inside: inside) }
        }
        guard let start = dragStart, layout.core.contains(start.handle) else { return }
        guard dragging else {
            guard hypot(point.x - start.point.x, point.y - start.point.y) >= Self.dragThreshold
            else {
                return
            }
            dragging = true
            pointer = nil
            updatePreview()
            pointerGesture = nil
            finishPress(at: point, event: pressCapture?.event ?? ShellEvent(), cancelled: true)
            onDrag?(.began(target: layout.core.content(of: start.handle).target, at: screen))
            return
        }
        onDrag?(.moved(screen))
    }

    func endDrag(at screen: CGPoint) -> Bool {
        defer {
            dragStart = nil
            dragging = false
        }
        guard dragging else { return false }
        pressed = .none
        onDrag?(.ended(screen))
        return true
    }

    func targetFrames() -> [ShellTargetFrame] {
        layout.core.elements { ($0.drag || $0.drop) && $0.target != 0 }.compactMap { handle in
            if let visibleBounds, !CGRect(presentedFrame(of: handle)).intersects(visibleBounds) { return nil }
            let content = layout.core.content(of: handle)
            return ShellTargetFrame(target: content.target, frame: anchor(of: handle).frame, drop: content.drop)
        }
    }

    var visibleScreenFrame: CGRect? {
        visibleBounds.map(screenFrame)
    }

    func openContextMenu(at point: CGPoint, option: Bool) -> Bool {
        if option, openLayoutMenu() {
            return true
        }
        if openMenu(at: point) {
            return true
        }
        guard element(at: point, matching: { $0.secondaryAction != 0 }).slot < 0 else { return false }
        return openLayoutMenu()
    }

    private func openLayoutMenu() -> Bool {
        guard let onLayoutMenu else { return false }
        cancelInput()
        hideTooltip()
        onLayoutMenu(screenAnchor ?? ShellAnchor(frame: view.frame, level: .normal))
        return true
    }

    func openMenu(at point: CGPoint) -> Bool {
        let target = element(at: point) { $0.menu && $0.target != 0 }
        guard target.slot >= 0 else { return false }
        cancelInput()
        hideTooltip()
        let content = layout.core.content(of: target)
        let label = layout.core.firstDescendant(of: target) { $0.target == content.target }
        onMenu?(ShellMenuEvent(
            target: content.target,
            anchor: anchor(of: target),
            label: label.slot >= 0 ? shownFrame(of: label).map(screenFrame) : nil
        ))
        return true
    }

    func press(
        at point: CGPoint,
        button: ShellEvent.Button = .left,
        event: ShellEvent? = nil,
        timestamp: TimeInterval = CACurrentMediaTime()
    ) {
        resourceDragTracker?.cancel()
        hideTooltip()
        let event = event ?? ShellEvent(button: button)
        if manipulation?.holding == true { cancelManipulation(reason: "superseded") }
        selectManipulation(at: point)
        finishPress(at: point, event: event, cancelled: true)
        _ = finishGesture(at: gesturePosition, timestamp: timestamp, cancelled: true)
        let target = element(at: point) {
            event.acts(on: $0) || $0.pressAction != 0 || $0.focusable || $0.gestureAction != 0 || $0
                .hasPressEffect || $0.dragItemsRef != 0
        }
        pressedButton = event.button
        if target.slot >= 0 {
            let capture = capture(target, event: event)
            pressCapture = capture
            setPressed(target)
            var down = event
            down.kind = .press
            down.phase = .down
            emit(capture.content.pressAction, capture: capture, point: point, event: down)
        }
        let focus = element(at: point) { $0.focusable }
        if focus.slot >= 0 { focusDeclared(focus) }
        guard event.button == .left else { return }
        if target.slot >= 0, layout.core.kind(of: target) == .slider {
            sliding = target
            slide(sliding, to: point, phase: .began)
            return
        }
        let draggable = element(at: point) { $0.drag && $0.target != 0 }
        dragStart = draggable.slot >= 0 ? (draggable, point) : nil
        dragging = false
        if draggable.slot < 0 { beginGesture(at: point, source: .pointer, timestamp: timestamp) }
    }

    func scroll(
        at point: CGPoint,
        event: ShellEvent,
        content delta: CGPoint = .zero,
        momentum: Bool = false,
        timestamp: TimeInterval = CACurrentMediaTime()
    ) -> Bool {
        let momentum = momentum || event.momentum != .none
        if event.phase == .began { scrollOwner = nil }
        defer { if event.phase == .cancelled || event.momentum == .ended { scrollOwner = nil } }
        if !momentum, scrollGesture(at: point, event: event, timestamp: timestamp) { return true }
        if momentum || event.phase != nil, let scrollOwner {
            scroll(scrollOwner, at: point, event: event, content: delta, momentum: momentum)
            return true
        }
        let target = element(at: point) { $0.scrollAction != 0 }
        if target.slot < 0 {
            if !momentum, event.phase == nil, !event.hasModifiers, abs(event.dy) > abs(event.dx),
               onWorkspaceScroll?(-event.dy, event.precise) == true
            {
                return true
            }
            if momentum,
               element(
                   at: point,
                   matching: { ($0.gestureAction != 0 || $0.gestureTrack != 0) && $0.gesture.source != .pointer }
               ).slot >= 0
            {
                return true
            }
            let list = element(at: point) { $0.scrolls }
            guard list.slot >= 0 else { return false }
            scroll((list, true), at: point, event: event, content: delta, momentum: momentum)
            return true
        }
        scroll((target, false), at: point, event: event, content: delta, momentum: momentum)
        return true
    }

    func slide(_ handle: ElementHandle, to point: CGPoint, phase: ShellEvent.Phase) {
        guard layout.core.contains(handle) else {
            sliding = .none
            return
        }
        let presentation = presentation
        let frame = presentedFrame(of: handle, in: presentation)
        let local = layoutPoint(point, in: handle, presentation: presentation)
        let knob = CGFloat(frame.height)
        let track = max(CGFloat(frame.width) - knob, 1)
        var event = ShellEvent(button: .left)
        event.kind = .slider
        event.x = Double(local.x)
        event.y = Double(local.y)
        event.value = Double(min(max((point.x - CGFloat(frame.x) - knob / 2) / track, 0), 1))
        event.phase = phase
        pressCapture?.event = event
        onAction?(ShellClick(
            action: layout.core.content(of: handle).action,
            opensPopout: false,
            anchor: anchor(of: handle),
            event: event,
            source: handle
        ))
    }

    func scrollContent(_ container: ElementHandle, by delta: CGPoint) {
        guard !layout.core.content(of: container).marquee else { return }
        let vertical = layout.core.layoutStyle(of: container).axis == .column
        guard let offset = layout.scroll(container, by: Float(vertical ? delta.y : delta.x)) else { return }
        submitScroll(container, offset: offset, vertical: vertical)
    }

    func reveal(key: String, within containerKey: String) {
        guard let container = layout.handle(forKey: containerKey),
              layout.core.content(of: container).scrolls,
              let item = layout.handle(forKey: key)
        else { return }
        reveal(item, within: container)
    }

    func reveal(_ item: ElementHandle, within container: ElementHandle, margin: Float = 0) {
        let vertical = layout.core.layoutStyle(of: container).axis == .column
        let viewport = layout.core.absoluteFrame(of: container)
        let target = layout.core.absoluteFrame(of: item)
        let start = vertical ? viewport.y : viewport.x
        let length = vertical ? viewport.height : viewport.width
        let itemStart = (vertical ? target.y : target.x) - margin
        let itemEnd = itemStart + (vertical ? target.height : target.width) + margin * 2
        let delta = itemStart < start ? itemStart - start : max(itemEnd - (start + length), 0)
        guard delta != 0, let offset = layout.scroll(container, by: delta) else { return }
        submitScroll(container, offset: offset, vertical: vertical)
    }

    func keep(_ anchor: ShellScrollAnchor) -> ShellLayerCommand? {
        guard let container = layout.core.firstHandle(withKey: anchor.container),
              layout.core.content(of: container).scrolls
        else { return nil }
        let vertical = layout.core.layoutStyle(of: container).axis == .column
        var target = anchor.offset
        if let key = anchor.item, let item = layout.core.firstHandle(withKey: key),
           layout.core.parent(of: item) == container
        {
            let frame = layout.core.layoutFrame(of: item)
            target = (vertical ? frame.y : frame.x) - anchor.top
        }
        guard let offset = layout.scroll(container, by: target - layout.core.scrollOffset(of: container)) else {
            return nil
        }
        return .scroll(slot: container.slot, origin: Self.scrollOrigin(offset, vertical: vertical))
    }

    private func submitScroll(_ container: ElementHandle, offset: Float, vertical: Bool) {
        var commands: [ShellLayerCommand] = [
            .scroll(slot: container.slot, origin: Self.scrollOrigin(offset, vertical: vertical))
        ]
        updateHover(into: &commands, reapply: false)
        scene.submit(commands, animated: false)
        layoutTextInputs()
        onMove?()
        onScroll?()
    }

    func releaseFromMouse(visiblePoint: CGPoint, at point: CGPoint?, event: ShellEvent, timestamp: TimeInterval) {
        release(
            at: point ?? visiblePoint, event: event, timestamp: timestamp, nativeMouse: true,
            visible: point != nil && visibleBounds?.contains(visiblePoint) != false
        )
    }

    func release(at point: CGPoint, event: ShellEvent = ShellEvent(), timestamp: TimeInterval = CACurrentMediaTime()) {
        release(
            at: point,
            event: event,
            timestamp: timestamp,
            nativeMouse: false,
            visible: visibleBounds?.contains(point) != false
        )
    }

    private func release(
        at point: CGPoint, event: ShellEvent, timestamp: TimeInterval, nativeMouse: Bool, visible: Bool
    ) {
        if pointerGesture?.source == .pointer,
           finishGesture(at: point, timestamp: timestamp, event: event) { return }
        if sliding.slot >= 0, event.button == .left {
            slide(sliding, to: point, phase: .ended)
            sliding = .none
            finishPress(at: point, event: event, cancelled: false)
            return
        }
        let target = visible ? element(at: point) { event.acts(on: $0) } : .none
        let capture = pressCapture
        let inside = visible &&
            (capture.map { layout.core.contains($0.handle) && pressContains($0.handle, point) } ?? false)
        let wasPressed = pressed
        finishPress(at: point, event: event, cancelled: !inside || pressedButton != event.button)
        guard target.slot >= 0, target == wasPressed, pressedButton == event.button else { return }
        let content = layout.core.content(of: target)
        let local = layoutPoint(point, in: target, presentation: presentation)
        var event = event
        event.grantsFlexCommand = nativeMouse && allowsFlexCommands
        event.mouseClick = nativeMouse
        event.x = Double(local.x)
        event.y = Double(local.y)
        onAction?(ShellClick(
            action: event.action(of: content),
            opensPopout: event.button == .left && content.opensPopout,
            anchor: anchor(of: target),
            event: event,
            target: content.target,
            source: target
        ))
    }

    private func pressContains(_ handle: ElementHandle, _ point: CGPoint) -> Bool {
        let presentation = presentation
        let local = layoutPoint(point, in: handle, presentation: presentation)
        return CGRect(presentedFrame(of: handle, in: presentation)).contains(point)
            && clips(handle, Float(local.x), Float(local.y))
    }

    var screenAnchor: ShellAnchor? {
        guard let window = view.window, window.isVisible else { return nil }
        return ShellAnchor(
            frame: window.convertToScreen(view.convert(shownBounds, to: nil)),
            level: window.level,
            container: window.frame
        )
    }

    func liveAnchor(of handle: ElementHandle) -> ShellAnchor? {
        guard handle != .none else { return screenAnchor }
        return layout.core.contains(handle) ? anchor(of: handle) : nil
    }

    var shownBounds: CGRect {
        visibleBounds ?? view.bounds
    }

    func shownFrame(of handle: ElementHandle) -> CGRect? {
        let presented = CGRect(presentedFrame(of: handle))
        guard let visibleBounds else { return presented }
        let shown = presented.intersection(visibleBounds)
        return shown.isEmpty ? nil : shown
    }

    func anchor(of handle: ElementHandle) -> ShellAnchor {
        let frame = screenFrame(shownFrame(of: handle) ?? CGRect(presentedFrame(of: handle)))
        guard let window = view.window else { return ShellAnchor(frame: frame, level: .popUpMenu) }
        return ShellAnchor(frame: frame, level: window.level, container: window.frame)
    }

    private func screenFrame(_ rect: CGRect) -> CGRect {
        let frame = view.convert(rect, to: nil)
        return view.window?.convertToScreen(frame) ?? frame
    }

    func deferHover(at screenLocation: CGPoint) {
        restingPointer = screenLocation
        if pointer != nil || !hovered.isEmpty { hover(at: nil) }
    }

    func clearPointerOnHide() {
        pointer = nil
        updatePreview()
        hideTooltip()
    }

    func hover(at point: CGPoint?, screenLocation: @autoclosure () -> CGPoint = NSEvent.mouseLocation) {
        if point != nil, let restingPointer {
            guard screenLocation() != restingPointer else { return }
            self.restingPointer = nil
        }
        pointer = point
        updateHoverIntent(at: point)
        updatePreview()
        var commands: [ShellLayerCommand] = []
        updateHover(into: &commands, reapply: false)
        scene.submit(commands, animated: animates && motionPolicy.animationsEnabled)
        updateTooltip(at: point)
    }

    func updatePreview() {
        let visible = pointer.map { visibleBounds?.contains($0) ?? true } == true
        let target = visible ? element(at: pointer) { $0.preview && $0.target != 0 } : .none
        let frame = target.slot >= 0 ? shownFrame(of: target) : nil
        guard target != previewed || frame != previewFrame else { return }
        let entered = target.slot >= 0 && target != previewed
        previewed = target
        previewFrame = frame
        onPreview?(
            target.slot >= 0
                ? ShellPreviewEvent(target: layout.core.content(of: target).target, anchor: anchor(of: target))
                : ShellPreviewEvent(target: 0, anchor: nil)
        )
        if entered, isPreviewing?() == true { tooltipWithheld = true }
    }

    static func scrollOrigin(_ offset: Float, vertical: Bool) -> CGPoint {
        vertical ? CGPoint(x: 0, y: CGFloat(offset)) : CGPoint(x: CGFloat(offset), y: 0)
    }

    static let dragThreshold: CGFloat = 6

    func element(at point: CGPoint?, matching predicate: (Content) -> Bool) -> ElementHandle {
        guard let point else { return .none }
        return layout.core.hitTest(
            x: Float(point.x),
            y: Float(point.y),
            presentation: presentation,
            matching: predicate,
            clip: clips
        )
    }

    func updateHover(into commands: inout [ShellLayerCommand], reapply: Bool) {
        updateCursor()
        var targets = hoverScratch
        hoverScratch = []
        targets.removeAll(keepingCapacity: true)
        if let pointer {
            layout.core.hitPath(
                x: Float(pointer.x),
                y: Float(pointer.y),
                presentation: presentation,
                matching: { $0.hasHoverEffect },
                clip: clips,
                into: &targets
            )
        }
        let focus = focusPath()
        targets += focus.filter { !targets.contains($0) }
        let ring = focusRingTarget(in: focus)
        for handle in hovered where !targets.contains(handle) && handle != ring && layout.core.contains(handle) {
            commands.append(paintCommand(handle, layout.core.paint(of: handle), hover: true))
        }
        if ringed != ring, !targets.contains(ringed), !hovered.contains(ringed), layout.core.contains(ringed) {
            commands.append(paintCommand(ringed, layout.core.paint(of: ringed), hover: true))
        }
        for handle in targets where reapply || !hovered.contains(handle) || (handle == ring) != (handle == ringed) {
            let paint = hoverPaint(handle)
            commands.append(paintCommand(handle, handle == ring ? Self.ringed(paint) : paint, hover: true))
        }
        if ring.slot >= 0, !targets.contains(ring), reapply || ring != ringed {
            commands.append(paintCommand(ring, Self.ringed(layout.core.paint(of: ring)), hover: true))
        }
        hoverScratch = hovered
        hovered = targets
        ringed = ring
    }
}
