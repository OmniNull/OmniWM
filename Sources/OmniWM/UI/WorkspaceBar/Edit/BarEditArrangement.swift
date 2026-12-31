// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Observation

@MainActor
struct BarEditMarks: Equatable {
    let page: BarEditor.Page
    let place: BarPlace?
    let order: BarOrder

    static func read(_ editor: BarEditor, changed: @escaping @MainActor @Sendable () -> Void) -> Self {
        withObservationTracking {
            Self(page: editor.page, place: editor.place, order: editor.order)
        } onChange: {
            Task { @MainActor in changed() }
        }
    }
}

@MainActor
struct BarEditArrangement {
    private(set) var order: BarOrder
    private(set) var pending = false
    private var removed = Set<String>()
    private var arrivals: [String: NSImageView] = [:]

    init(_ order: BarOrder) {
        self.order = order
    }

    mutating func change(
        to next: BarOrder, editor: BarEditor, split: Bool = false, lifted: String? = nil, picture: NSImage? = nil
    ) {
        guard next != order else { return }
        for lane in ShellLane.allCases {
            for name in order[lane] where next.place(of: name) == nil {
                removed.insert(name)
                arrivals.removeValue(forKey: name)
            }
            for name in next[lane] {
                let previous = order.place(of: name)?.lane
                guard previous != lane else { continue }
                removed.remove(name)
                guard previous == nil || (split && (previous == .trailing) != (lane == .trailing)) else { continue }
                if let image = (name == lifted ? picture : nil)
                    ?? NSImage(systemSymbolName: editor.icon(of: name), accessibilityDescription: nil)
                {
                    arrivals[name] = NSImageView(image: image)
                }
            }
        }
        order = next
        pending = true
    }

    mutating func settled() {
        pending = false
        removed.removeAll()
        arrivals.removeAll()
    }

    func projection(
        slots: [WorkspaceBarShellWidget], slice: WorkspaceBarIslandSlice, monitor: Monitor.ID,
        host: ShellWidgetHost?, joinsTrailing: Bool = false
    ) -> BarEditGap? {
        guard pending else { return nil }
        let current = slots.filter { $0.island == slice }
        let region: WorkspaceBarIslandSlice = joinsTrailing ? .all : slice
        var pictures: [String: NSImageView] = [:]
        var projected: [WorkspaceBarShellWidget] = []
        projected.reserveCapacity(current.count + arrivals.count)
        for lane in ShellLane.allCases {
            let start = projected.count
            let belongsHere = ShellWidgetHost.shows(lane, on: region)
            for name in order[lane] {
                guard belongsHere || host?.widgets[name]?.declaration.spansIslands == true else { continue }
                if let slot = current.first(where: { $0.id == name }) {
                    projected.append(WorkspaceBarShellWidget(
                        id: name, size: slot.size, lane: lane, island: slice,
                        priority: slot.priority, stops: slot.stops
                    ))
                } else if belongsHere, let view = arrivals[name], let image = view.image,
                          waiting(for: name, on: ShellBarKey(monitor: monitor, island: slice), host: host)
                {
                    pictures[name] = view
                    projected.append(WorkspaceBarShellWidget(
                        id: name, size: image.size, lane: lane, island: slice, priority: Int.min + 1
                    ))
                }
            }
            var index = start
            for slot in current where slot.lane == lane {
                defer { index += 1 }
                if keep(slot.id, on: region, host: host) {
                    projected.insert(slot, at: min(index, projected.count))
                }
            }
        }
        guard projected != current else { return nil }
        return BarEditGap(order: order, projected: projected, pictures: pictures)
    }

    private func keep(_ name: String, on region: WorkspaceBarIslandSlice, host: ShellWidgetHost?) -> Bool {
        guard let destination = order.place(of: name) else {
            return !removed.contains(name) || ShellConfig.showsIndicators(name)
        }
        guard region != .all, ShellConfig.showsIndicators(name) else { return false }
        let spans = host?.widgets[name]?.declaration.spansIslands == true
        return !ShellWidgetHost.shows(destination.lane, on: region, spansIslands: spans)
    }

    private func waiting(for name: String, on key: ShellBarKey, host: ShellWidgetHost?) -> Bool {
        guard let host, BarOrder(host.config) == order else { return true }
        if host.missingWidgets.contains(name) { return false }
        guard let state = host.widgets[name] else { return true }
        if state.lastFailure != nil { return false }
        guard let instance = state.instances[key] else { return true }
        return instance.sequences[ShellWidgetView.bar.rawValue] == 0 || instance.size != .zero
    }
}
