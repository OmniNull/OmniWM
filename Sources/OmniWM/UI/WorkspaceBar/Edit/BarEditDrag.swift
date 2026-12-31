// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon

@MainActor
struct BarEditDrag {
    let card: BarEditCard
    let targets: BarEditTargets
    let arranged: BarOrder
    let room: CGRect
    let events: Any
    let home: CGPoint
    let picture: NSImage?

    var lastOrigin: CGPoint?

    mutating func updateImage(at point: CGPoint) -> CGPoint? {
        let size = card.size
        let frame = CGRect(
            x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height
        )
        let origin = FloatingFrameGeometry.clamped(frame, in: room).origin
        guard origin != lastOrigin else { return nil }
        lastOrigin = origin
        return origin
    }

    static func room(in screen: CGRect, beside axis: BarEditTrack.Axis) -> CGRect {
        let inset = axis.thickness + BarEditTrack.band
        switch axis.edge {
        case .below: return screen.divided(atDistance: screen.maxY - axis.bar.maxY + inset, from: .maxYEdge).remainder
        case .above: return screen.divided(atDistance: axis.bar.minY - screen.minY + inset, from: .minYEdge).remainder
        case .left: return screen.divided(atDistance: screen.maxX - axis.bar.maxX + inset, from: .maxXEdge).remainder
        case .right: return screen.divided(atDistance: axis.bar.minX - screen.minX + inset, from: .minXEdge).remainder
        }
    }
}

extension BarEditLayer {
    func beginMoving(_ clip: ShellWidgetClipView, at point: CGPoint) {
        let name = clip.widgetID
        let rect = clip.visibleSlot
        guard let source = editor.order.place(of: name), !rect.isEmpty else { return }
        guard let image = clip.editImage(in: rect)
            ?? NSImage(systemSymbolName: editor.icon(of: name), accessibilityDescription: nil)
        else { return }
        let lift = BarEditor.Lift(name: name, size: rect.size, isNew: false)
        let home = clip.window?.convertToScreen(clip.convert(rect, to: nil)).center ?? point
        begin(lift, from: (source, home), picture: image, isDark: clip.effectiveAppearance.isDark, at: point)
    }

    func beginAdding(_ name: String, image: NSImage, size: CGSize, at point: CGPoint) {
        guard editor.order.place(of: name) == nil else { return }
        let lift = BarEditor.Lift(name: name, size: size, isNew: true)
        begin(
            lift, from: (nil, point), picture: image, isDark: NSApplication.shared.effectiveAppearance.isDark, at: point
        )
    }

    private func begin(
        _ lift: BarEditor.Lift, from source: (place: BarPlace?, home: CGPoint), picture: NSImage, isDark: Bool,
        at point: CGPoint
    ) {
        guard drag == nil, editor.monitor == monitor, let first = covers.first,
              let events = NSEvent.addLocalMonitorForEvents(
                  matching: [.leftMouseDragged, .leftMouseUp, .leftMouseDown, .rightMouseDown, .keyDown],
                  handler: { [weak self] event in self?.consume(event) == true ? nil : event }
              )
        else { return }
        landing?.destroy()
        landing = nil
        let order = editor.order
        let tracks = covers.map { $0.view.track(order: order) }
        let room = BarEditDrag.room(in: display, beside: first.view.axis)
        let targets = BarEditTargets(tracks: tracks, order: order, source: source.place)
        let theme = editor.desktop.configuration.config.theme
        let card = BarEditCard(
            picture,
            look: .init(
                fill: theme.resolvedColor(.elevatedSurface, dark: isDark).withAlphaComponent(0.96),
                ink: theme.resolvedColor(.foreground, dark: isDark)
            ),
            scale: first.panel.backingScaleFactor, registry: registry
        )
        editor.lift = lift
        drag = BarEditDrag(
            card: card, targets: targets, arranged: editor.arranged, room: room, events: events, home: source.home,
            picture: picture
        )
        move(to: point)
        card.lift(from: first.view.axis.edge, animated: animates)
        NSCursor.closedHand.set()
        redraw()
    }

    private func consume(_ event: NSEvent) -> Bool {
        guard drag != nil else { return false }
        let leavesGallery = editor.lift?.isNew == true
        switch event.type {
        case .leftMouseDragged:
            move(to: event.barEditPoint)
            return !leavesGallery
        case .leftMouseUp:
            finish(at: event.barEditPoint)
            return !leavesGallery
        case .leftMouseDown,
             .rightMouseDown: finish(at: nil)
        case .keyDown where event.keyCode == UInt16(kVK_Escape): finish(at: nil)
        default: return false
        }
        return true
    }

    func targets(for view: BarEditOverlay) -> BarEditTrack? {
        guard let drag, let index = covers.firstIndex(where: { $0.view === view }) else { return nil }
        return drag.targets.tracks[index]
    }

    private func move(to point: CGPoint) {
        guard editor.lift != nil else {
            finish(at: nil)
            return
        }
        if let origin = drag?.updateImage(at: point) { drag?.card.place(at: origin) }
        NSCursor.closedHand.set()
        let place = drag?.targets.destination(at: point)
        guard editor.lift?.place != place else { return }
        editor.lift?.place = place
        guard let lift = editor.lift, let order = drag?.arranged else { return }
        for cover in covers {
            let target = place.flatMap { cover.view.lanes.contains($0.lane) ? $0 : nil }
            guard let host = cover.view.island?.hostingView else { continue }
            let previous = host.rootView.editGap
            let gap = BarEditGap(
                name: lift.name, size: lift.size, place: target, order: order,
                projected: previous?.projected, pictures: previous?.pictures ?? [:]
            )
            if previous != gap { host.rootView.editGap = gap }
            cover.view.needsDisplay = true
        }
    }

    func finish(at point: CGPoint?) {
        guard let drag else { return }
        self.drag = nil
        NSEvent.removeMonitor(drag.events)
        let lift = editor.lift
        let place = drag.targets.drop(at: point, current: editor.order)
        let animates = animates
        var target = drag.home
        if let lift, editor.monitor == monitor, let place {
            if animates { target = destination(for: place, drag: drag, lift: lift) ?? target }
            if lift.isNew { editor.add(lift.name, at: place) }
            else { editor.move(lift.name, to: place) }
        }
        editor.lift = nil
        resume(lifted: lift?.name, picture: drag.picture)
        if animates, editor.monitor == monitor { land(drag.card, at: target) } else { drag.card.destroy() }
        NSCursor.arrow.set()
    }

    private var animates: Bool {
        covers.first?.view.island?.hostingView.rootView.motionPolicy.animationsEnabled == true
    }

    private func destination(for place: BarPlace, drag: BarEditDrag, lift: BarEditor.Lift) -> CGPoint? {
        for (index, cover) in covers.enumerated() where cover.view.lanes.contains(place.lane) {
            var center: CGPoint?
            if lift.place == place {
                cover.view.visitClips { clip in
                    guard clip.widgetID == BarEditGap.slot, !clip.visibleSlot.isEmpty else { return }
                    center = clip.window?.convertToScreen(clip.convert(clip.visibleSlot, to: nil)).center
                }
            }
            if let center { return center }
            let track = drag.targets.tracks[index]
            guard let zone = track.zones.first(where: { $0.lane == place.lane }) else { continue }
            let along = track.marker(for: place, in: zone)
            return track.axis.rect(along, 0, 0, track.axis.thickness).center
        }
        return nil
    }

    private func land(_ card: BarEditCard, at target: CGPoint) {
        landing = card
        let bar = covers.first { $0.view.axis.bar.contains(target) }?.view.island?.panel
        card.land(at: target, beneath: bar) { [weak self, weak card] in
            if self?.landing === card { self?.landing = nil }
        }
    }
}

extension NSAppearance {
    fileprivate var isDark: Bool {
        bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

extension ShellWidgetClipView {
    fileprivate func editImage(in rect: CGRect) -> NSImage? {
        guard let content, let layer = content.layer, let scale = window?.backingScaleFactor,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = ShellPictureStore.bitmap(
                  width: Int(ceil(rect.width * scale)), height: Int(ceil(rect.height * scale)), space: space
              )
        else { return nil }
        let crop = content.convert(rect, from: self)
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -crop.minX, y: -crop.minY)
        layer.render(in: context)
        guard let image = context.makeImage() else { return nil }
        return NSImage(cgImage: image, size: rect.size)
    }
}
