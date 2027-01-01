// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class BarEditOverlay: NSView {
    enum Action: Equatable {
        case add(BarPlace)
        case remove(String)
        case widget(String)
    }

    weak var owner: BarEditLayer?
    weak var island: WorkspaceBarIslandPanel?
    let axis: BarEditTrack.Axis
    let lanes: [ShellLane]
    let notch: ClosedRange<CGFloat>?
    private var press: (action: Action, start: CGPoint)?
    private var hover: NSTrackingArea?
    private var drawing: BarEditDrawing?
    private struct Tip: Equatable {
        let rect: CGRect
        let text: NSString
    }

    private var idleTips: [Tip] = []

    init(island: WorkspaceBarIslandPanel, edge: PopupAttachment.Edge, lanes: [ShellLane]) {
        self.island = island
        self.lanes = lanes
        axis = BarEditTrack.Axis(bar: island.panel.frame, edge: edge)
        notch = Self.notch(in: island)
        super.init(frame: .zero)
    }

    static func notch(in island: WorkspaceBarIslandPanel) -> ClosedRange<CGFloat>? {
        let zones = island.hostingView.rootView.model.zones
        return switch zones?.mode {
        case .splitAroundNotch,
             .leftOfNotch,
             .rightOfNotch: zones?.notch
        default: nil
        }
    }

    required init?(coder _: NSCoder) {
        nil
    }

    var screenFrame: CGRect {
        axis.rect(0, 0, axis.length, axis.thickness + BarEditTrack.band)
    }

    func track(order: BarOrder) -> BarEditTrack {
        var slots: [BarEditTrack.Slot] = []
        visitClips { clip in
            guard let place = order.place(of: clip.widgetID), let window = clip.window else { return }
            let rect = clip.visibleSlot
            guard !rect.isEmpty else { return }
            let frame = window.convertToScreen(clip.convert(rect, to: nil)).intersection(axis.bar)
            guard !frame.isEmpty else { return }
            slots.append(.init(name: clip.widgetID, frame: frame, place: place))
        }
        return BarEditTrack(axis: axis, slots: slots, lanes: lanes, order: order, notch: notch)
    }

    func visitClips(_ body: (ShellWidgetClipView) -> Void) {
        func visit(_ view: NSView) {
            for child in view.subviews where !child.isHidden {
                if let clip = child as? ShellWidgetClipView {
                    body(clip)
                } else {
                    visit(child)
                }
            }
        }
        if let island { visit(island.hostingView) }
    }

    override func draw(_: NSRect) {
        guard let owner, let window else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let transform = NSAffineTransform()
        transform.translateX(by: -window.frame.minX, yBy: -window.frame.minY)
        transform.concat()
        let editor = owner.editor
        let widget: String? = if case let .widget(name) = editor.page { name } else { nil }
        let next = BarEditDrawing(track: track(order: editor.order), selected: editor.place, widget: widget)
        drawing = next
        let idle = editor.lift == nil ? owner.idle.views : [:]
        if !idle.isEmpty || !idleTips.isEmpty {
            updateTips(idle, slots: next.track.slots, origin: window.frame.origin)
        }
        next.draw(dragging: editor.lift, targets: owner.targets(for: self), idle: idle)
    }

    private func updateTips(_ idle: [String: BarIdleWidget], slots: [BarEditTrack.Slot], origin: CGPoint) {
        var tips: [Tip] = []
        for slot in slots {
            guard let text = idle[slot.name]?.explanation else { continue }
            let rect = slot.frame.offsetBy(dx: -origin.x, dy: -origin.y)
            tips.append(Tip(rect: rect, text: text))
        }
        guard idleTips != tips else { return }
        removeAllToolTips()
        idleTips = tips
        for tip in tips { addToolTip(tip.rect, owner: tip.text, userData: nil) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hover { removeTrackingArea(hover) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        )
        addTrackingArea(area)
        hover = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard let owner, owner.editor.lift == nil else { return }
        guard let drawing else { return }
        updateCursor(drawing.action(at: event.barEditPoint))
    }

    private func updateCursor(_ action: Action?) {
        switch action {
        case .widget: NSCursor.openHand.set()
        case .add,
             .remove: NSCursor.pointingHand.set()
        case nil: NSCursor.arrow.set()
        }
    }

    override func mouseExited(with _: NSEvent) {
        if owner?.editor.lift == nil { NSCursor.arrow.set() }
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    override func rightMouseDown(with _: NSEvent) {}
    override func otherMouseDown(with _: NSEvent) {}
    override func scrollWheel(with _: NSEvent) {}

    override func mouseDown(with event: NSEvent) {
        press = nil
        guard let owner, owner.editor.lift == nil else { return }
        let point = event.barEditPoint
        let drawing = BarEditDrawing(track: track(order: owner.editor.order), selected: owner.editor.place)
        guard let action = drawing.action(at: point) else { return }
        press = (action, point)
        if case .widget = action { NSCursor.closedHand.set() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press, case let .widget(name) = press.action, let owner else { return }
        let point = event.barEditPoint
        guard hypot(point.x - press.start.x, point.y - press.start.y) >= ShellWidgetSurface.dragThreshold
        else { return }
        self.press = nil
        visitClips { clip in
            if clip.widgetID == name { owner.beginMoving(clip, at: point) }
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { press = nil }
        guard let press, let owner else { return }
        let editor = owner.editor
        let drawing = BarEditDrawing(track: track(order: editor.order), selected: editor.place)
        let action = drawing.action(at: event.barEditPoint)
        updateCursor(action)
        guard action == press.action else { return }
        switch press.action {
        case let .add(place):
            editor.place = place
            editor.show(.widgets)
        case let .remove(name): editor.remove(name)
        case let .widget(name): editor.show(.widget(name))
        }
    }
}

extension ShellWidgetClipView {
    var visibleSlot: CGRect {
        bounds.intersection(visibleRect)
    }
}

extension NSEvent {
    @MainActor var barEditPoint: CGPoint {
        window?.convertPoint(toScreen: locationInWindow) ?? locationInWindow
    }
}
