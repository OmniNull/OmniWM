// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Synchronization

final class PicturedWindows: Sendable {
    struct Panel: Equatable, Sendable {
        let id: UInt32
        let area: CGRect
    }

    struct Place: Equatable, Sendable {
        let windowId: UInt32
        let frame: CGRect
        let height: CGFloat
        let panel: UInt32

        fileprivate func route(at location: CGPoint) -> Route {
            .window(windowId, at: CGPoint(x: location.x - frame.minX, y: location.y - frame.minY))
        }
    }

    enum Route: Equatable, Sendable {
        case unchanged, nowhere
        case window(UInt32, at: CGPoint)

        var windowId: Int? {
            if case let .window(windowId, _) = self { return Int(windowId) }
            return nil
        }

        func address(_ event: CGEvent) {
            guard case let .window(windowId, point) = self, let field = PicturedWindows.windowNumber else { return }
            event.setIntegerValueField(field, value: Int64(windowId))
            CGEventSetWindowLocation(event, point)
        }
    }

    struct Shown: Equatable, Sendable {
        var panels: [Panel] = []
        var places: [Place] = []

        mutating func removeAll() {
            panels.removeAll(keepingCapacity: true)
            places.removeAll(keepingCapacity: true)
        }

        fileprivate func route(at location: CGPoint, on panel: UInt32) -> Route {
            places.reversed().filter { $0.panel == panel && $0.frame.contains(location) }
                .max { $0.height < $1.height }?
                .route(at: location) ?? .nowhere
        }
    }

    private struct Press {
        let button: Int64
        let route: Route
        let location: CGPoint
        var isDrag = false
    }

    private struct State {
        var shown = Shown()
        var presses: [Press] = []

        mutating func move(_ button: Int64, to location: CGPoint) -> Route {
            guard let index = presses.firstIndex(where: { $0.button == button }) else { return .unchanged }
            let start = presses[index]
            let travel = hypot(location.x - start.location.x, location.y - start.location.y)
            presses[index].isDrag = start.isDrag || travel > PicturedWindows.clickTravel
            guard presses[index].isDrag, case let .window(windowId, _) = start.route else { return start.route }
            return shown.places.first { $0.windowId == windowId }?.route(at: location) ?? .unchanged
        }
    }

    static func windowId(namedBy event: CGEvent) -> Int? {
        windowNumber.flatMap { MouseEventHandler.normalizedEventWindowId(event.getIntegerValueField($0)) }
    }

    static let clickTravel: CGFloat = 4
    private static let windowNumber = CGEventField(rawValue: 51)

    private let state = Mutex(State())
    private let takesClicks: @Sendable (_ panel: UInt32, _ location: CGPoint) -> Bool

    init(takesClicks: @escaping @Sendable (_ panel: UInt32, _ location: CGPoint) -> Bool = {
        SkyLightWindowRouting.live?.sendsClicksBelow($0, at: $1) == true
    }) {
        self.takesClicks = takesClicks
    }

    var shown: Shown {
        state.withLock { $0.shown }
    }

    func windowId(at location: CGPoint) -> Int? {
        let shown = shown
        return shown.panels.first { $0.area.contains(location) }
            .flatMap { shown.route(at: location, on: $0.id).windowId }
    }

    func exchange(_ next: inout Shown) {
        state.withLock { swap(&$0.shown, &next) }
    }

    func route(_ type: CGEventType, of event: CGEvent) -> Route {
        guard type != .scrollWheel, type != .mouseMoved else { return .unchanged }
        return route(type, button: event.getIntegerValueField(.mouseEventButtonNumber), at: event.location)
    }

    func route(_ type: CGEventType, button: Int64, at location: CGPoint) -> Route {
        switch type {
        case .leftMouseDown,
             .rightMouseDown,
             .otherMouseDown:
            press(button, at: location)
        case .leftMouseDragged,
             .rightMouseDragged,
             .otherMouseDragged:
            state.withLock { $0.move(button, to: location) }
        case .leftMouseUp,
             .rightMouseUp,
             .otherMouseUp:
            state.withLock { state in
                defer { state.presses.removeAll { $0.button == button } }
                return state.move(button, to: location)
            }
        default:
            .unchanged
        }
    }

    private func press(_ button: Int64, at location: CGPoint) -> Route {
        let shown = shown
        let panel = shown.panels.first { $0.area.contains(location) && takesClicks($0.id, location) }
        let route = panel.map { shown.route(at: location, on: $0.id) } ?? .unchanged
        state.withLock { state in
            state.presses.removeAll { $0.button == button }
            if route != .unchanged { state.presses.append(Press(button: button, route: route, location: location)) }
        }
        return route
    }
}

extension CGEventType {
    var isOtherMouseButton: Bool {
        self == .otherMouseDown || self == .otherMouseDragged || self == .otherMouseUp
    }
}
