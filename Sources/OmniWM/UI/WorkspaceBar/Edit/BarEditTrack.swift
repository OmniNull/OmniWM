// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

struct BarEditTrack: Equatable {
    struct Slot: Equatable {
        let name: String
        let frame: CGRect
        let place: BarPlace
    }

    struct Zone: Equatable {
        let lane: ShellLane
        let range: ClosedRange<CGFloat>
        let add: BarPlace
    }

    struct Axis: Equatable {
        let bar: CGRect
        let edge: PopupAttachment.Edge

        var vertical: Bool {
            edge == .left || edge == .right
        }

        var length: CGFloat {
            vertical ? bar.height : bar.width
        }

        var thickness: CGFloat {
            vertical ? bar.width : bar.height
        }

        func position(_ point: CGPoint) -> CGFloat {
            vertical ? bar.maxY - point.y : point.x - bar.minX
        }

        func rect(_ along: CGFloat, _ across: CGFloat, _ length: CGFloat, _ depth: CGFloat) -> CGRect {
            switch edge {
            case .below:
                CGRect(x: bar.minX + along, y: bar.maxY - across - depth, width: length, height: depth)
            case .above:
                CGRect(x: bar.minX + along, y: bar.minY + across, width: length, height: depth)
            case .right:
                CGRect(x: bar.minX + across, y: bar.maxY - along - length, width: depth, height: length)
            case .left:
                CGRect(x: bar.maxX - across - depth, y: bar.maxY - along - length, width: depth, height: length)
            }
        }

        func start(of rect: CGRect) -> CGFloat {
            vertical ? bar.maxY - rect.maxY : rect.minX - bar.minX
        }

        func end(of rect: CGRect) -> CGFloat {
            vertical ? bar.maxY - rect.minY : rect.maxX - bar.minX
        }
    }

    static let band: CGFloat = 24
    static let labelLength: CGFloat = 56
    let axis: Axis
    let slots: [Slot]
    let zones: [Zone]
    let notch: ClosedRange<CGFloat>?

    var frame: CGRect {
        axis.rect(0, 0, axis.length, axis.thickness + Self.band)
    }

    init(axis: Axis, slots: [Slot], lanes: [ShellLane], order: BarOrder, notch: ClosedRange<CGFloat>?) {
        self.axis = axis
        self.slots = slots.sorted { axis.start(of: $0.frame) < axis.start(of: $1.frame) }
        self.notch = notch
        zones = Self.zones(axis: axis, slots: self.slots, lanes: lanes, order: order)
    }

    private static func zones(axis: Axis, slots: [Slot], lanes: [ShellLane], order: BarOrder) -> [Zone] {
        let unit = axis.length / CGFloat(lanes.count)
        let minimum = min(unit, labelLength)
        var lower: CGFloat = 0
        return lanes.enumerated().map { index, lane in
            let end = slots.last { $0.place.lane == lane }.map { axis.end(of: $0.frame) }
            let next = slots.first { lanes.dropFirst(index + 1).contains($0.place.lane) }
                .map { axis.start(of: $0.frame) }
            let ideal = unit * CGFloat(index + 1)
            let boundary: CGFloat
            if index == lanes.count - 1 {
                boundary = axis.length
            } else if let end, let next, slots.contains(where: { $0.place.lane == lanes[index + 1] }) {
                boundary = (end + next) / 2
            } else {
                boundary = max(end ?? 0, min(next ?? axis.length, ideal))
            }
            let limit = axis.length - minimum * CGFloat(lanes.count - index - 1)
            let upper = max(lower, min(limit, max(lower + minimum, boundary)))
            let add = BarPlace(lane: lane, index: lane == .trailing ? 0 : order[lane].count)
            defer { lower = upper }
            return Zone(lane: lane, range: lower ... upper, add: add)
        }
    }

    func destination(at point: CGPoint, removing source: BarPlace?) -> BarPlace? {
        let along = axis.position(point)
        guard frame.contains(point), !axis.bar.contains(point) || notch?.contains(along) != true else { return nil }
        guard let zone = zones.first(where: { $0.range.contains(along) }) else { return nil }
        var place = zone.add
        for index in slots.indices {
            let other = slots[index].place
            if other == source {
                if slots[index].frame.contains(point) { return source }
                continue
            }
            guard other.lane == zone.lane else { continue }
            place = other
            if along < axis.position(slots[index].frame.center) { break }
            place.index += 1
        }
        if let source, source.lane == place.lane, source.index < place.index { place.index -= 1 }
        return place
    }

    func marker(for place: BarPlace, in zone: Zone) -> CGFloat {
        var mark = (zone.range.lowerBound + zone.range.upperBound) / 2
        for slot in slots where slot.place.lane == zone.lane {
            if slot.place.index >= place.index {
                mark = axis.start(of: slot.frame) - WorkspaceBarZoneLayout.tightSpacing / 2
                break
            }
            mark = axis.end(of: slot.frame) + WorkspaceBarZoneLayout.tightSpacing / 2
        }
        if let notch, notch.contains(mark) {
            mark = mark > (notch.lowerBound + notch.upperBound) / 2 ? notch.upperBound : notch.lowerBound
        }
        return min(axis.length, max(0, mark))
    }
}

struct BarEditTargets {
    let tracks: [BarEditTrack]
    let order: BarOrder
    let source: BarPlace?

    func destination(at point: CGPoint) -> BarPlace? {
        for index in tracks.indices {
            if let place = tracks[index].destination(at: point, removing: source) { return place }
        }
        return nil
    }

    func drop(at point: CGPoint?, current: BarOrder) -> BarPlace? {
        guard let point, order == current, let place = destination(at: point), place != source else { return nil }
        return place
    }
}
