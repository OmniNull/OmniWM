// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
struct BarEditDrawing {
    let track: BarEditTrack
    let selected: BarPlace?
    var widget: String?

    private var axis: BarEditTrack.Axis {
        track.axis
    }

    func action(at point: CGPoint) -> BarEditOverlay.Action? {
        let along = axis.position(point)
        for zone in track.zones where zone.range.contains(along) {
            let place = addPlace(in: zone)
            if plus(place, zone).insetBy(dx: -2, dy: -2).contains(point) { return .add(place) }
        }
        for slot in track.slots where minus(slot).contains(point) { return .remove(slot.name) }
        guard axis.bar.contains(point) else { return nil }
        for slot in track.slots where along >= axis.start(of: slot.frame) && along < axis.end(of: slot.frame) {
            return .widget(slot.name)
        }
        return track.destination(at: point, removing: nil).map { .add($0) }
    }

    func draw(dragging: BarEditor.Lift?, targets: BarEditTrack?, idle: [String: BarIdleWidget] = [:]) {
        let mask = NSBezierPath(rect: track.frame)
        mask.windingRule = .evenOdd
        for slot in track.slots where ShellConfig.showsIndicators(slot.name) {
            mask.appendRect(slot.frame)
        }
        mask.addClip()
        let zones = targets?.zones ?? track.zones
        for zone in zones {
            let active = dragging?.place?.lane == zone.lane
            let range = zone.range
            let rect = axis.rect(range.lowerBound, 0, range.upperBound - range.lowerBound, axis.thickness)
            outline(rect, active: active)
            if dragging != nil {
                label(zone, active: active)
            } else {
                let place = addPlace(in: zone)
                let current = selected == place || (selected == nil && zone.lane == .trailing)
                if current { mark(place, zone) }
                badge(plus(place, zone), add: true, current: current)
            }
        }
        if dragging == nil {
            for slot in track.slots {
                if idle.isEmpty || idle[slot.name] == nil || slot.name == widget { box(
                    slot.frame,
                    active: slot.name == widget
                ) }
                badge(minus(slot), add: false)
            }
        }
    }

    private func addPlace(in zone: BarEditTrack.Zone) -> BarPlace {
        if let selected, selected.lane == zone.lane { return selected }
        return zone.add
    }

    private func plus(_ place: BarPlace, _ zone: BarEditTrack.Zone) -> CGRect {
        let radius = min(BarEditTrack.band / 2, (zone.range.upperBound - zone.range.lowerBound) / 2)
        let mark = track.marker(for: place, in: zone)
        let middle = min(zone.range.upperBound - radius, max(zone.range.lowerBound + radius, mark))
        let side = min(18, radius * 2 - 1)
        return axis.rect(middle - side / 2, axis.thickness + (BarEditTrack.band - side) / 2, side, side)
    }

    private func minus(_ slot: BarEditTrack.Slot) -> CGRect {
        let start = axis.start(of: slot.frame)
        var middle = min(axis.length - 8, start + 8)
        let protected = ShellConfig.showsIndicators(slot.name)
        if protected, let zone = track.zones.first(where: { $0.lane == slot.place.lane }) {
            let point = axis.position(plus(addPlace(in: zone), zone).center)
            if abs(point - middle) < 19 {
                middle = point + 19 < axis.length - 8 ? point + 19 : point - 19
            }
        }
        return axis.rect(middle - 7, axis.thickness + (protected ? 5 : -11), 14, 14)
    }

    private func mark(_ place: BarPlace, _ zone: BarEditTrack.Zone) {
        let along = track.marker(for: place, in: zone)
        NSColor.systemBlue.setFill()
        NSBezierPath(roundedRect: axis.rect(along - 1.5, 1, 3, axis.thickness), xRadius: 1.5, yRadius: 1.5).fill()
    }

    private func outline(_ frame: CGRect, active: Bool) {
        guard frame.width > 3, frame.height > 3 else { return }
        let shape = NSBezierPath(roundedRect: frame.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7)
        (active ? NSColor.systemBlue : .white.withAlphaComponent(0.46)).setStroke()
        shape.lineWidth = active ? 2 : 1
        shape.stroke()
    }

    private func box(_ frame: CGRect, active: Bool) {
        (active ? NSColor.systemBlue.withAlphaComponent(0.22) : .white.withAlphaComponent(0.08)).setFill()
        NSBezierPath(roundedRect: frame.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7).fill()
        outline(frame, active: active)
    }

    private func badge(_ frame: CGRect, add: Bool, current: Bool = false) {
        let shape = NSBezierPath(ovalIn: frame)
        let blue = current ? NSColor.systemBlue : NSColor.darkGray
        (add ? blue : .white).setFill()
        shape.fill()
        NSColor.black.withAlphaComponent(0.32).setStroke()
        shape.stroke()
        let ink = current ? NSColor.white : NSColor.cyan
        (add ? ink : .black).setStroke()
        let sign = NSBezierPath()
        sign.lineWidth = 2
        sign.lineCapStyle = .round
        sign.move(to: CGPoint(x: frame.midX - 3, y: frame.midY))
        sign.line(to: CGPoint(x: frame.midX + 3, y: frame.midY))
        if add {
            sign.move(to: CGPoint(x: frame.midX, y: frame.midY - 3))
            sign.line(to: CGPoint(x: frame.midX, y: frame.midY + 3))
        }
        sign.stroke()
    }

    private func label(_ zone: BarEditTrack.Zone, active: Bool) {
        let text = ShellBarLayout.side(zone.lane, vertical: axis.vertical) as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white
        ]
        let size = text.size(withAttributes: attributes)
        let compact = axis.length < CGFloat(track.zones.count) * BarEditTrack.labelLength
        guard !compact || active else { return }
        let middle = compact ? axis.length / 2 : (zone.range.lowerBound + zone.range.upperBound) / 2
        let center = axis.rect(middle, axis.thickness + BarEditTrack.band / 2, 0, 0).origin
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let transform = NSAffineTransform()
        transform.translateX(by: center.x, yBy: center.y)
        if axis.vertical { transform.rotate(byDegrees: axis.edge == .right ? 90 : -90) }
        transform.concat()
        let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        (active ? NSColor.systemBlue : .black.withAlphaComponent(0.8)).setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: -7, dy: -2), xRadius: 9, yRadius: 9).fill()
        text.draw(in: rect, withAttributes: attributes)
    }
}
