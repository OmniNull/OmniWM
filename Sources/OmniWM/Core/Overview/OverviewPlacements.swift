// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct OverviewPlace {
    let target: OverviewDragTarget
    var frame: CGRect
    let label: String
    var isStop = true
}

struct OverviewPlacements: ~Copyable {
    init() {}

    private(set) var places: [OverviewPlace] = []
    private var indices: [OverviewDragTarget: Int] = [:]

    subscript(target: OverviewDragTarget) -> OverviewPlace? {
        guard let index = indices[target] else { return nil }
        return places[index]
    }

    mutating func reproject(_ range: Range<Int>, in layout: borrowing OverviewLayout) {
        for index in range {
            if let frame = layout.placeFrame(for: places[index].target) { places[index].frame = frame }
        }
    }

    func contains(_ target: OverviewDragTarget) -> Bool {
        indices[target] != nil
    }

    func resolution(for target: OverviewDragTarget?) -> OverviewDropResolution {
        guard let target else { return .invalid }
        if case let .floatingPlacement(destination, _, _) = target {
            let label = switch destination {
            case .newWorkspace: "To a new workspace"
            case .workspace: "Place floating window"
            }
            return OverviewDropResolution(target: target, label: label)
        }
        guard let index = indices[target] else { return .invalid }
        return OverviewDropResolution(target: target, label: places.span[index].label)
    }

    private mutating func add(_ target: OverviewDragTarget, frame: CGRect, label: String, isStop: Bool = true) {
        indices[target] = places.count
        places.append(OverviewPlace(target: target, frame: frame, label: label, isStop: isStop))
    }

    @MainActor
    init(
        layout: borrowing OverviewLayout,
        draggedHandle: WindowHandle,
        sourceWorkspaceId: WorkspaceDescriptor.ID,
        actions: OverviewStructuralActions? = nil
    ) {
        append(layout: layout, draggedHandle: draggedHandle, sourceWorkspaceId: sourceWorkspaceId, actions: actions)
    }

    @MainActor
    mutating func append(
        layout: borrowing OverviewLayout, draggedHandle: WindowHandle,
        sourceWorkspaceId: WorkspaceDescriptor.ID, actions: OverviewStructuralActions?
    ) {
        if let actions, !actions.movableTile(draggedHandle, in: sourceWorkspaceId) { return }
        for section in layout.workspaceSections {
            let id = section.workspaceId
            let dwindle = if let controller = actions?.wmController {
                controller.workspaceManager.activeLayoutKind(for: id) == .dwindle
            } else {
                layout.niriColumnsByWorkspace[id] == nil
            }
            if dwindle {
                guard addDwindle(
                    section, in: layout, session: .init(handle: draggedHandle, workspaceId: sourceWorkspaceId),
                    actions: actions
                )
                else { continue }
            } else {
                addNiri(
                    section, in: layout, session: .init(handle: draggedHandle, workspaceId: sourceWorkspaceId),
                    actions: actions
                )
            }
            if id != sourceWorkspaceId {
                let frame = section.isEmpty || section.labelFrame.isEmpty ? section.sectionFrame : section.labelFrame
                add(
                    .workspaceMove(workspaceId: id),
                    frame: frame,
                    label: "To \(section.title)",
                    isStop: section.isEmpty
                )
            }
        }
        if let destination = layout.newWorkspaceTarget {
            add(.newWorkspace(monitorId: destination.monitorId), frame: destination.frame, label: "To a new workspace")
        }
    }

    @MainActor
    private mutating func addDwindle(
        _ section: borrowing OverviewWorkspaceSection, in layout: borrowing OverviewLayout,
        session: OverviewStructuralActions.DragSession, actions: OverviewStructuralActions?
    ) -> Bool {
        let id = section.workspaceId
        let dragged = session.handle
        var fit: OverviewDwindleFit?
        if let controller = actions?.wmController {
            fit = OverviewDwindleFit(
                controller: controller, handle: dragged, source: session.workspaceId, destination: id
            )
            guard fit != nil else { return false }
        }
        let start = places.count
        for window in section.windows where Self.canTarget(window, excluding: dragged, actions: actions) {
            let axes = fit?.axes(beside: window.handle.id) ?? (true, true)
            let same = fit?.unchangedSide(of: dragged.id, beside: window.handle.id)
            for side in [Direction.left, .right, .up, .down] where side != same {
                guard side == .left || side == .right ? axes.0 : axes.1 else { continue }
                addSplit(side, beside: window, in: layout, name: section.title)
            }
        }
        return places.count != start || fit?.engine.windowCount(in: id) ?? 0 == 0
    }

    @MainActor
    private mutating func addNiri(
        _ section: borrowing OverviewWorkspaceSection, in layout: borrowing OverviewLayout,
        session: OverviewStructuralActions.DragSession, actions: OverviewStructuralActions?
    ) {
        let id = section.workspaceId
        guard let columns = layout.niriColumnsByWorkspace[id] else { return }
        addColumns(layout: layout, section: section, columns: columns, draggedHandle: session.handle)
        let fit = actions?.wmController.flatMap {
            OverviewNiriFit(controller: $0, handle: session.handle, source: session.workspaceId, destination: id)
        }
        for column in columns {
            var isBelowAnother = false
            for handle in column.windowHandles {
                guard let window = layout.window(for: handle),
                      Self.canTarget(window, excluding: session.handle, actions: actions), fit?.accepts(handle) != false
                else {
                    isBelowAnother = false
                    continue
                }
                let same = fit?.unchangedPosition(of: session.handle, beside: handle)
                addStack(window, in: layout, section: section, skipping: same, repeatsFirst: isBelowAnother)
                isBelowAnother = same != .after
            }
        }
    }

    @MainActor
    private static func canTarget(
        _ window: borrowing OverviewWindowItem, excluding dragged: WindowHandle, actions: OverviewStructuralActions?
    ) -> Bool {
        guard window.isDisplayed, window.handle !== dragged, !window.isNativeFullscreen,
              !window.overviewFrame.isEmpty else { return false }
        return actions?.movableTile(window.handle, in: window.workspaceId) != false
    }

    private mutating func addSplit(
        _ direction: Direction, beside window: OverviewWindowItem, in layout: borrowing OverviewLayout, name: String
    ) {
        let side = switch direction {
        case .left: "left of"
        case .right: "right of"
        case .up: "above"
        case .down: "below"
        }
        add(
            .dwindleInsert(workspaceId: window.workspaceId, targetHandle: window.handle, direction: direction),
            in: layout, label: "To \(name), \(side) \(window.title)"
        )
    }

    private mutating func addStack(
        _ window: OverviewWindowItem, in layout: borrowing OverviewLayout,
        section: borrowing OverviewWorkspaceSection, skipping: InsertPosition?, repeatsFirst: Bool
    ) {
        let vertical = section.orientation == .vertical
        for first in [true, false] {
            let position: InsertPosition = first ? .before : .after
            if skipping == position { continue }
            let side = vertical ? (first ? "right of" : "left of") : (first ? "above" : "below")
            add(
                .niriWindowInsert(
                    workspaceId: window.workspaceId, targetHandle: window.handle, position: position
                ),
                in: layout, label: "To \(section.title), \(side) \(window.title)", isStop: !first || !repeatsFirst
            )
        }
    }

    private func visibleHandle(_ column: OverviewNiriColumn?, in layout: borrowing OverviewLayout) -> WindowHandle? {
        guard let column else { return nil }
        for handle in column.windowHandles where layout.window(for: handle)?.isDisplayed == true {
            return handle
        }
        return nil
    }

    private mutating func addColumns(
        layout: borrowing OverviewLayout,
        section: borrowing OverviewWorkspaceSection,
        columns: borrowing [OverviewNiriColumn],
        draggedHandle: WindowHandle
    ) {
        let id = section.workspaceId
        guard let zones = layout.niriColumnDropZonesByWorkspace[id] else { return }
        let vertical = section.orientation == .vertical
        var index = 0
        for zone in zones {
            while index < columns.count && columns[index].columnIndex < zone.insertIndex { index += 1 }
            let before = index > 0 ? columns[index - 1] : nil
            let after = index < columns.count ? columns[index] : nil
            if before?.windowHandles.count == 1 && before?.windowHandles.first === draggedHandle ||
                after?.windowHandles.count == 1 && after?.windowHandles.first === draggedHandle { continue }
            let left = visibleHandle(before, in: layout)
            let right = visibleHandle(after, in: layout)
            guard let handle = left ?? right, let window = layout.window(for: handle) else { continue }
            let side = vertical ? (left == nil ? "below" : "above") : (left == nil ? "left of" : "right of")
            add(
                .niriColumnInsert(workspaceId: id, insertIndex: zone.insertIndex),
                in: layout, label: "To \(section.title), new column \(side) \(window.title)"
            )
        }
    }

    private mutating func add(
        _ target: OverviewDragTarget, in layout: borrowing OverviewLayout, label: String, isStop: Bool = true
    ) {
        guard let mark = layout.dropMark(for: target) else { return }
        add(target, frame: mark.frame, label: label, isStop: isStop)
    }
}
