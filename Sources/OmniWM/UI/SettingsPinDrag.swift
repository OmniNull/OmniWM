// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

@MainActor
@Observable
final class SettingsPinDrag {
    nonisolated static let space = "settings pins"
    private static let edge = SettingsPinnedView.rowHeight / 2
    private static let pointsPerSecond = SettingsPinnedView.rowHeight * 8

    struct Lift {
        let pin: SettingsPin
        let grab: CGSize
        let targets: SettingsGrid.DropTargets
        let others: [SettingsPin]
        let home: Int?
        let source: CGPoint
        let originalHeight: CGFloat

        var movingID: SettingsPin.ID? {
            home == nil ? nil : pin.id
        }
    }

    struct Landing: Identifiable {
        let id = UUID()
        let pin: SettingsPin.ID
        let offset: CGSize?
    }

    private(set) var held: Lift?
    private(set) var landing: Landing?
    private(set) var position = 0
    private(set) var center = CGPoint.zero
    private(set) var scrolling = false
    @ObservationIgnored private var viewport = CGSize.zero
    @ObservationIgnored private var pointer = CGPoint.zero
    @ObservationIgnored private var grid = CGRect.zero
    @ObservationIgnored private var speed: CGFloat = 0
    @ObservationIgnored private var offset: CGFloat = 0
    @ObservationIgnored private var limit: CGFloat = 0
    @ObservationIgnored private(set) var cancelled = false
    @ObservationIgnored private(set) var returnOffset: CGFloat?

    var lift: Lift? {
        landing == nil ? held : nil
    }

    func layout(_ frame: CGRect) {
        let moved = frame.origin != grid.origin
        grid = frame
        guard let lift else { return }
        if frame.width != lift.targets.width {
            withAnimation(.snappy) { held = nil }
            cancel()
        } else if moved {
            retarget(lift)
        }
    }

    func resize(_ size: CGSize) {
        viewport = size
        if lift != nil { update(pointer) }
    }

    func begin(_ pin: SettingsPin, among shown: [SettingsPin], at start: CGPoint, card: CGRect?) {
        guard !cancelled, grid.width > 0 else { return }
        let rowHeight = SettingsPinnedView.rowHeight
        var others = shown
        var home: Int?
        let frame: CGRect
        if let card {
            frame = card
            position = others.count
        } else {
            guard let index = others.firstIndex(where: { $0.id == pin.id }) else { return }
            let slots = SettingsGrid.slots(
                spans: shown.map(\.size.span), columns: SettingsGrid.columnCount(in: grid.width)
            )
            let slot = SettingsGrid.frame(of: slots[index], in: grid.width, rowHeight: rowHeight)
            home = index
            frame = slot.offsetBy(dx: grid.minX, dy: grid.minY)
            others.remove(at: index)
            position = index
        }
        let targets = SettingsGrid.DropTargets(
            for: others.count, spans: others.map(\.size.span) + [pin.size.span], in: grid.width, rowHeight: rowHeight
        )
        let grab = CGSize(width: frame.midX - start.x, height: frame.midY - start.y)
        returnOffset = offset
        landing = nil
        held = Lift(
            pin: pin, grab: grab, targets: targets, others: others, home: home,
            source: CGPoint(x: frame.midX, y: frame.midY), originalHeight: grid.height
        )
        update(start)
    }

    func update(_ location: CGPoint) {
        guard let lift else { return }
        pointer = location
        center = CGPoint(x: location.x + lift.grab.width, y: location.y + lift.grab.height)
        retarget(lift)
        let distance = max(0, min(location.y, viewport.height - location.y))
        let direction: CGFloat = location.y < viewport.height / 2 ? -1 : 1
        if inside(location), distance < Self.edge {
            speed = direction * max(SettingsPinnedView.rowHeight, Self.pointsPerSecond * (1 - distance / Self.edge))
        } else {
            speed = 0
        }
        reconcileScrolling()
    }

    private func retarget(_ lift: Lift) {
        let next = lift.targets.position(
            at: CGPoint(x: center.x - grid.minX, y: center.y - grid.minY), from: position, home: lift.home
        )
        if next != position { withAnimation(.snappy) { position = next } }
    }

    func arranged(_ shown: [SettingsPin]) -> [SettingsPin] {
        guard let lift else { return shown }
        var result = lift.others
        result.insert(lift.pin, at: position)
        return result
    }

    func finish(at location: CGPoint, in pins: SettingsPins) {
        defer { reset() }
        guard let lift, inside(location) else { return }
        update(location)
        returnOffset = nil
        let next = position < lift.others.count ? lift.others[position].id : nil
        land(at: lift.targets.center(of: position)) {
            if lift.home == nil { pins.insert(lift.pin, before: next) }
            else { pins.move(lift.pin.id, before: next) }
        }
    }

    private func land(at slot: CGPoint, scrolled: CGFloat = 0, _ change: () -> Void) {
        land(CGSize(width: center.x - grid.minX - slot.x, height: center.y - grid.minY - slot.y - scrolled), change)
    }

    private func land(_ offset: CGSize?, _ change: () -> Void) {
        guard let lift else { return }
        let landing = Landing(pin: lift.pin.id, offset: offset)
        withAnimation(.snappy) {
            self.landing = landing
            change()
        } completion: {
            guard self.landing?.id == landing.id else { return }
            self.held = nil
            self.landing = nil
        }
    }

    private func goBack() {
        guard let lift else { return }
        guard let home = lift.home else { return land(nil) { center = lift.source } }
        land(at: lift.targets.center(of: home), scrolled: returnOffset.map { offset - $0 } ?? 0) {}
    }

    private func inside(_ location: CGPoint) -> Bool {
        CGRect(origin: .zero, size: viewport).contains(location)
    }

    func cancel() {
        reset()
        cancelled = true
    }

    func reset() {
        goBack()
        cancelled = false
        speed = 0
        scrolling = false
    }

    func scrolled(to offset: CGFloat, limit: CGFloat) {
        self.offset = offset
        self.limit = max(0, limit)
        reconcileScrolling()
    }

    private func reconcileScrolling() {
        let next = (speed < 0 && offset > 0) || (speed > 0 && offset < limit)
        if next != scrolling { scrolling = next }
    }

    func scrollTarget(after duration: TimeInterval) -> CGFloat {
        let next = offset + speed * duration
        return speed < 0 ? max(0, next) : min(limit, next)
    }
}

struct SettingsPinLift: Gesture {
    let pin: SettingsPin
    let source: GeometryProxy?
    let drag: SettingsPinDrag
    let tracking: GestureState<Bool>
    let pins: SettingsPins
    let settings: SettingsStore

    var body: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(SettingsPinDrag.space))
            .updating(tracking) { _, active, _ in if !active { active = true } }
            .onChanged { value in
                guard !drag.cancelled else { return }
                if drag.lift == nil {
                    let card = source
                        .map { SettingsCardWithBadge.card(in: $0.frame(in: .named(SettingsPinDrag.space))) }
                    withAnimation(.snappy) {
                        drag.begin(pin, among: pins.shown(in: settings), at: value.startLocation, card: card)
                    }
                }
                drag.update(value.location)
            }
            .onEnded { value in
                drag.finish(at: value.location, in: pins)
            }
    }
}

struct SettingsPinScrolling: ViewModifier {
    let drag: SettingsPinDrag
    @State private var scroll = ScrollPosition()

    func body(content: Content) -> some View {
        content
            .scrollPosition($scroll)
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, geometry in
                drag.scrolled(
                    to: geometry.contentOffset.y + geometry.contentInsets.top,
                    limit: geometry.contentSize.height - geometry.containerSize.height - geometry.contentInsets.bottom
                )
            }
            .onChange(of: drag.lift != nil) { _, active in
                if !active, let offset = drag.returnOffset { scroll.scrollTo(y: offset) }
            }
            .background {
                if drag.scrolling {
                    TimelineView(.animation) { tick in
                        Color.clear.onChange(of: tick.date) { last, now in
                            guard drag.scrolling else { return }
                            scroll.scrollTo(y: drag.scrollTarget(after: now.timeIntervalSince(last)))
                        }
                    }
                }
            }
    }
}
