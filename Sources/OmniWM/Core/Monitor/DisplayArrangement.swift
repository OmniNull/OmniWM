// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct DisplayArrangement: Equatable {
    let desk: [DisplayPosition]
    let arranged: [DisplayPosition]
    var ours: [[String: CGPoint]] = []
    var saved: [String: CGPoint]?
    var kept = CGConfigureOption.forAppOnly

    func carriedDesk(to positions: [DisplayPosition]) -> (desk: [DisplayPosition], isUntouched: Bool)? {
        let steps = ours.contains(positions.origins)
            ? positions : DisplayStaircase.settled(arranged, among: positions)
        let main = positions.first { $0.origin == .zero }?.displayUUID
        guard let anchor = steps.first(where: { $0.displayUUID == main }) ?? steps.first,
              let start = positions.first(where: { $0.displayUUID == anchor.displayUUID })?.origin
        else { return nil }
        let before = Self.places(of: steps, around: anchor.displayUUID)
        let now = Self.places(of: positions, around: anchor.displayUUID)
        let home = Self.places(of: desk, around: anchor.displayUUID)
        let stayed = steps.lazy.map(\.displayUUID).filter { before[$0] == now[$0] }
        guard stayed.count > 1 else { return nil }
        let carried = positions.map { display in
            guard stayed.contains(display.displayUUID), let place = home[display.displayUUID] else { return display }
            return DisplayPosition(
                displayUUID: display.displayUUID, origin: CGPoint(x: start.x + place.x, y: start.y + place.y),
                size: display.size
            )
        }
        return carried == positions ? nil : (carried, stayed.count == steps.count)
    }

    private static func places(of positions: [DisplayPosition], around anchor: String) -> [String: CGPoint] {
        guard let start = positions.first(where: { $0.displayUUID == anchor })?.origin else { return [:] }
        return Dictionary(uniqueKeysWithValues: positions.map {
            ($0.displayUUID, CGPoint(x: $0.origin.x - start.x, y: $0.origin.y - start.y))
        })
    }
}

extension [DisplayPosition] {
    init?(_ displays: [ConnectedDisplay]) {
        guard !displays.isEmpty else { return nil }
        var positions: [DisplayPosition] = []
        for display in displays {
            guard let uuid = display.uuid, !positions.contains(where: { $0.displayUUID == uuid }) else { return nil }
            positions.append(DisplayPosition(displayUUID: uuid, origin: display.frame.origin, size: display.frame.size))
        }
        self = positions.inOrder
    }

    var inOrder: [DisplayPosition] {
        sorted { $0.displayUUID < $1.displayUUID }
    }

    var signature: String {
        map { display in
            let (origin, size) = (display.origin, display.size)
            return "\(display.displayUUID) \(Int(origin.x)),\(Int(origin.y)) \(Int(size.width))x\(Int(size.height))"
        }.joined(separator: " ")
    }

    var origins: [String: CGPoint] {
        Dictionary(uniqueKeysWithValues: map { ($0.displayUUID, $0.origin) })
    }

    func isSameSet(as other: [DisplayPosition]) -> Bool {
        elementsEqual(other) { $0.displayUUID == $1.displayUUID }
    }

    func isSameDisplays(as other: [DisplayPosition]) -> Bool {
        elementsEqual(other) { $0.displayUUID == $1.displayUUID && $0.size == $1.size }
    }

    func origins(on displays: [ConnectedDisplay]) -> [CGDirectDisplayID: CGPoint] {
        var origins: [CGDirectDisplayID: CGPoint] = [:]
        for display in displays {
            origins[display.id] = first { $0.displayUUID == display.uuid }?.origin
        }
        return origins
    }
}
