// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourWidgets: View {
    enum Menu {
        case open, onEditBar
    }

    struct Lift: Equatable {
        let name: String
        let point: CGPoint
        let place: BarPlace?
        let isHeld: Bool
        fileprivate let track: BarEditTrack
    }

    struct Undo: Equatable {
        let name: String
        let order: BarOrder
    }

    struct Content: Equatable {
        private(set) var order: BarOrder
        private(set) var undo: Undo?
        private(set) var lift: Lift?
        private var nextPlace = 0
        var menu: Menu?
        var isEditing = false

        init(_ order: BarOrder) {
            self.order = order
        }

        @MainActor mutating func drag(_ name: String, to point: CGPoint, isHeld: Bool = false) {
            let track = track, bar = track.axis.bar
            lift = Lift(name: name, point: point, place: track.destination(
                at: CGPoint(x: point.x, y: bar.maxY - point.y), removing: order.place(of: name)
            ), isHeld: isHeld, track: track)
        }

        mutating func drop() {
            guard let lift else { return }
            self.lift = nil
            if let place = lift.place { edit("Move", lift.name) { $0.put(lift.name, at: place) } }
        }

        mutating func add(_ name: String) {
            let place = BarPlace(lane: .trailing, index: nextPlace)
            edit("Add", name) { $0.put(name, at: place) }
            nextPlace += 1
        }

        mutating func remove(_ name: String) {
            edit("Remove", name) { $0.remove(name) }
        }

        mutating func takeBack() {
            undo.map { order = $0.order }
            undo = nil
        }

        @MainActor fileprivate var track: BarEditTrack {
            lift?.track ?? TourWidgets.track(of: order)
        }

        var insertion: String {
            let names = order[.trailing]
            guard !names.indices.contains(nextPlace) else {
                return "Before \(ShellBarLayout.title(of: names[nextPlace]))"
            }
            return names.last.map { "After \(ShellBarLayout.title(of: $0))" }
                ?? ShellBarLayout.side(.trailing, vertical: false)
        }

        private mutating func edit(_ verb: String, _ name: String, _ change: (inout BarOrder) -> Void) {
            let before = order
            change(&order)
            if order != before { undo = Undo(name: "\(verb) \(ShellBarLayout.title(of: name))", order: before) }
        }
    }

    struct Slot: Identifiable {
        let id: String
        let frame: CGRect
    }

    static let names = ["apple-menu", "workspaces", "weather", "notifications", "volume", "clock"]
    static let unit: CGFloat = 1.25
    static let bar = CGRect(x: 0, y: 0, width: TourScene.size.width, height: 32 * unit)
    static let empty = CGPoint(x: 312, y: bar.midY)
    private static let band = BarEditTrack.band * unit
    private static let edge = 8 * unit
    private static let spacing = 6 * unit
    private static let minus = 14 * unit
    private static let corner = 7 * unit
    private static let menuWidth = 176 * unit
    private static let menuRow = 23 * unit
    private static let menuPadding = 5 * unit
    private static let menuItems = WorkspaceBarManager.barMenuItems(place: BarPlace(lane: .center, index: 0))

    private static func width(of name: String) -> CGFloat {
        TourWidget.width(of: name) * unit
    }

    static func slots(of content: Content) -> [Slot] {
        let lanes = ShellLane.allCases.map { lane in
            var names = content.order[lane]
            if let lift = content.lift {
                names.removeAll { $0 == lift.name }
                if let place = lift.place, place.lane == lane {
                    names.insert(BarEditGap.slot, at: min(place.index, names.count))
                }
            }
            return names.map { ($0, width(of: $0 == BarEditGap.slot ? content.lift?.name ?? "" : $0)) }
        }
        let lengths = lanes.map { $0.reduce(-spacing) { $0 + $1.1 + spacing } }
        let end = bar.maxX - edge - lengths[2]
        let middle = min(max(bar.midX - lengths[1] / 2, edge + lengths[0] + spacing), end - spacing - lengths[1])
        return zip(lanes, [edge, middle, end]).flatMap { widgets, start in
            var x = start
            return widgets.map { name, width in
                defer { x += width + spacing }
                let height = TourWidget.height * unit
                return Slot(id: name, frame: CGRect(x: x, y: bar.midY - height / 2, width: width, height: height))
            }
        }
    }

    private static func track(of order: BarOrder) -> BarEditTrack {
        BarEditTrack(
            axis: .init(bar: bar, edge: .below),
            slots: slots(of: Content(order)).compactMap { slot in
                order.place(of: slot.id).map { .init(name: slot.id, frame: slot.frame, place: $0) }
            },
            lanes: ShellLane.allCases, order: order, notch: nil
        )
    }

    static func minus(of slot: Slot) -> CGRect {
        CGRect(
            x: slot.frame.minX + unit, y: bar.height + (ShellConfig.showsIndicators(slot.id) ? 5 : -11) * unit,
            width: minus, height: minus
        )
    }

    private static func isEditBar(_ item: WorkspaceBarMenuItem) -> Bool {
        if case .action(_, .editBar(.widgets, nil), _, _, _) = item { true } else { false }
    }

    private static func height(of item: WorkspaceBarMenuItem) -> CGFloat {
        item == .separator ? menuRow / 2 : menuRow
    }

    static let editBar = CGPoint(
        x: empty.x + menuWidth / 2,
        y: empty.y + menuPadding + menuItems.prefix { !isEditBar($0) }.reduce(menuRow / 2) { $0 + height(of: $1) }
    )

    static func middle(of name: String, in content: Content) -> CGPoint {
        slots(of: content).first { $0.id == name }?.frame.center ?? empty
    }

    let content: Content
    var change: ((Content) -> Void)?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if content.isEditing {
                TourWidgetsPanel(content: content, change: change)
                    .transition(.opacity.combined(with: .offset(y: -8)))
            }
            strip.frame(width: Self.bar.width, height: Self.bar.height, alignment: .topLeading)
        }
        .allowsHitTesting(change != nil)
    }

    private var strip: some View {
        let slots = Self.slots(of: content)
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.36).placed(at: Self.bar)
            if content.isEditing { zones.transition(.opacity) }
            ForEach(slots.filter { $0.id == BarEditGap.slot }) { slot in
                BarEditGapView(size: slot.frame.size).placed(at: slot.frame).transition(.opacity)
            }
            ForEach(slots.filter { $0.id != BarEditGap.slot }) { slot in
                TourWidget(name: slot.id, unit: Self.unit).background { if content.isEditing { box } }.geometryGroup()
                    .placed(at: slot.frame).transition(.opacity)
            }
            if content.isEditing {
                TourGrip().placed(at: Self.bar)
                    .pointerStyle(content.lift?.isHeld == true ? .grabActive : .grabIdle)
                    .gesture(move)
            }
            if content.isEditing, content.lift == nil {
                ForEach(slots) { slot in
                    Button { edit { $0.remove(slot.id) } } label: { minus }.buttonStyle(.plain)
                        .placed(at: Self.minus(of: slot))
                }
                .transition(.opacity)
            }
            if let lift = content.lift { card(lift) }
            if let menu = content.menu { rows(of: menu).transition(.opacity) }
        }
    }

    private var box: some View {
        let shape = RoundedRectangle(cornerRadius: Self.corner)
        return shape.fill(.white.opacity(0.08)).overlay { shape.strokeBorder(.white.opacity(0.46)) }
    }

    private var zones: some View {
        ForEach(content.track.zones, id: \.lane) { zone in
            let isActive = content.lift?.place?.lane == zone.lane
            let range = zone.range
            RoundedRectangle(cornerRadius: Self.corner)
                .strokeBorder(isActive ? .blue : .white.opacity(0.46), lineWidth: isActive ? 2 : 1)
                .overlay(alignment: .bottom) {
                    if content.lift != nil {
                        Text(ShellBarLayout.side(zone.lane, vertical: false))
                            .font(.system(size: 11 * Self.unit, weight: .semibold))
                            .padding(.horizontal, 8 * Self.unit).frame(height: 18 * Self.unit)
                            .background(isActive ? Color.blue : .black.opacity(0.8), in: .capsule)
                            .offset(y: Self.band - 2)
                    }
                }
                .placed(at: CGRect(
                    x: range.lowerBound, y: 0, width: range.upperBound - range.lowerBound, height: Self.bar.height
                ))
        }
    }

    private var minus: some View {
        Image(systemName: "minus").font(.system(size: Self.minus * 0.6, weight: .heavy)).foregroundStyle(.black)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white, in: .circle)
            .overlay { Circle().strokeBorder(.black.opacity(0.32)) }
            .contentShape(.circle)
    }

    private func card(_ lift: Lift) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9 * Self.unit), dot = 2.2 * Self.unit
        let size = CGSize(
            width: Self.width(of: lift.name) + 34 * Self.unit, height: (TourWidget.height + 12) * Self.unit
        )
        return HStack(spacing: 4 * Self.unit) {
            VStack(spacing: dot) {
                ForEach(0 ..< 3, id: \.self) { _ in
                    HStack(spacing: dot) { ForEach(0 ..< 2, id: \.self) { _ in
                        Circle().frame(width: dot, height: dot)
                    } }
                }
            }
            .opacity(0.6).frame(width: 14 * Self.unit)
            TourWidget(name: lift.name, unit: Self.unit)
        }
        .frame(width: size.width, height: size.height)
        .background(Color(red: 0.2, green: 0.2, blue: 0.24), in: shape)
        .overlay { shape.strokeBorder(.white.opacity(0.35)) }
        .shadow(color: .black.opacity(0.4), radius: 9, y: 5)
        .rotationEffect(.radians(0.045))
        .offset(
            x: lift.point.x - size.width / 2,
            y: max(Self.bar.height + Self.band, lift.point.y - size.height / 2)
        )
        .transaction { if lift.isHeld { $0.animation = nil } }
        .transition(.offset(y: -Self.bar.height).combined(with: .opacity))
    }

    private func rows(of menu: Menu) -> some View {
        VStack(spacing: 0) {
            ForEach(Self.menuItems.indices, id: \.self) { index in
                let item = Self.menuItems[index]
                Group {
                    if case let .action(title, _, _, _, icon) = item {
                        Label(title, systemImage: icon ?? "").labelStyle(.titleAndIcon)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 9 * Self.unit)
                            .frame(maxHeight: .infinity)
                            .background(
                                menu == .onEditBar && Self.isEditBar(item) ? Color.blue : .clear,
                                in: .rect(cornerRadius: 6)
                            )
                    } else {
                        Divider().padding(.horizontal, 9 * Self.unit)
                    }
                }
                .frame(height: Self.height(of: item))
            }
        }
        .font(.system(size: 13 * Self.unit))
        .padding(Self.menuPadding)
        .frame(width: Self.menuWidth)
        .tourPanel(cornerRadius: 11 * Self.unit)
        .offset(x: Self.empty.x, y: Self.empty.y)
    }

    private var move: some Gesture {
        DragGesture(minimumDistance: ShellWidgetSurface.dragThreshold).onChanged { drag in
            let held = content.lift.flatMap { $0.isHeld ? $0.name : nil }
            let name = held ?? Self.slots(of: content).first { $0.frame.contains(drag.startLocation) }?.id
            guard let name, name != BarEditGap.slot else { return }
            edit { $0.drag(name, to: drag.location, isHeld: true) }
        }.onEnded { _ in
            if content.lift?.isHeld == true { edit { $0.drop() } }
        }
    }

    private func edit(_ action: (inout Content) -> Void) {
        var next = content
        action(&next)
        change?(next)
    }
}

struct TourGrip: NSViewRepresentable {
    final class Still: NSView {
        override var mouseDownCanMoveWindow: Bool {
            false
        }
    }

    func makeNSView(context _: Context) -> Still {
        Still()
    }

    func updateNSView(_: Still, context _: Context) {}
}
