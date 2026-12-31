// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

enum OverviewFloatingDestination: Hashable {
    case workspace(WorkspaceDescriptor.ID)
    case newWorkspace(Monitor.ID)
}

struct OverviewDropResolution: Equatable {
    let target: OverviewDragTarget?
    let label: String

    static var invalid: OverviewDropResolution {
        OverviewDropResolution(target: nil, label: "Let go to put it back")
    }
}

extension OverviewLayout {
    func placementTarget(at point: CGPoint, excluding source: WindowHandle?) -> OverviewDragTarget? {
        guard viewportFrame.contains(point) else { return nil }
        guard point.y < searchBarFrame.minY else { return placementTarget(on: controls.item(at: point)?.control) }
        return placementTarget(inContentAt: contentPoint(at: pointInsideMargins(point)), excluding: source)
    }

    func placementTarget(inContentAt location: CGPoint, excluding source: WindowHandle? = nil) -> OverviewDragTarget? {
        if let newWorkspaceTarget, newWorkspaceTarget.frame.contains(location) {
            return .newWorkspace(monitorId: newWorkspaceTarget.monitorId)
        }
        let sections = workspaceSections.span
        for index in sections.indices where sections[index].sectionFrame.contains(location) {
            return placementTarget(in: index, at: location, excluding: source)
        }
        return nil
    }

    func workspaceToHoldOver(at point: CGPoint) -> WorkspaceDescriptor.ID? {
        guard viewportFrame.contains(point) else { return nil }
        if point.y >= searchBarFrame.minY {
            guard case let .workspace(workspaceId) = controls.item(at: point)?.control else { return nil }
            return workspaceId
        }
        let location = contentPoint(at: point)
        let sections = workspaceSections.span
        for index in sections.indices where sections[index].labelFrame.contains(location) {
            return sections[index].windows.isEmpty ? nil : sections[index].workspaceId
        }
        return nil
    }

    private func placementTarget(on control: OverviewControl?) -> OverviewDragTarget? {
        switch control {
        case let .workspace(workspaceId): .workspaceMove(workspaceId: workspaceId)
        case let .newWorkspace(monitorId): .newWorkspace(monitorId: monitorId)
        case .move,
             .zoom,
             nil: nil
        }
    }

    private func placementTarget(
        in sectionIndex: Int, at point: CGPoint, excluding source: WindowHandle?
    ) -> OverviewDragTarget? {
        let sections = workspaceSections.span
        let id = sections[sectionIndex].workspaceId
        let content = sections[sectionIndex].contentFrame.insetBy(dx: 1, dy: 1)
        if content.isEmpty || point.y > sections[sectionIndex].contentFrame
            .maxY { return .workspaceMove(workspaceId: id) }
        let location = CGPoint(
            x: point.x.clamped(to: content.minX ... content.maxX), y: point.y.clamped(to: content.minY ... content.maxY)
        )
        if let zones = niriColumnDropZonesByWorkspace[id] {
            let gaps = zones.span
            for index in gaps.indices where gaps[index].frame.contains(location) {
                return .niriColumnInsert(workspaceId: id, insertIndex: gaps[index].insertIndex)
            }
        }
        let windows = sections[sectionIndex].windows.span
        guard let index = Self.nearestTile(to: location, in: windows) else { return .workspaceMove(workspaceId: id) }
        guard windows[index].handle !== source, !windows[index].isNativeFullscreen else { return nil }
        let frame = windows[index].overviewFrame
        let across = (location.x - frame.midX) / max(1, frame.width)
        let along = (location.y - frame.midY) / max(1, frame.height)
        guard niriColumnsByWorkspace[id] == nil else {
            let isFirst = sections[sectionIndex].orientation == .horizontal ? along > 0 : across > 0
            return .niriWindowInsert(
                workspaceId: id, targetHandle: windows[index].handle, position: isFirst ? .before : .after
            )
        }
        let side: Direction = abs(across) >= abs(along)
            ? (across <= 0 ? .left : .right) : (along < 0 ? .down : .up)
        return .dwindleInsert(workspaceId: id, targetHandle: windows[index].handle, direction: side)
    }

    private static func nearestTile(to point: CGPoint, in windows: borrowing Span<OverviewWindowItem>) -> Int? {
        var nearest: Int?
        var shortest = CGFloat.infinity
        for index in windows.indices where windows[index].isDisplayed && windows[index].isTiled {
            let frame = windows[index].overviewFrame
            let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
            let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
            let distance = dx * dx + dy * dy
            if distance == 0 { return index }
            guard distance < shortest else { continue }
            nearest = index
            shortest = distance
        }
        return nearest
    }

    func resolveTiledDrop(
        at point: CGPoint, draggedHandle: WindowHandle, placements: borrowing OverviewPlacements
    ) -> OverviewDragTarget? {
        guard let target = placementTarget(at: point, excluding: draggedHandle), placements.contains(target)
        else { return nil }
        return target
    }

    func resolveFloatingDrop(at point: CGPoint, size: CGSize, monitor: Monitor) -> OverviewDragTarget? {
        guard viewportFrame.contains(point), point.y < searchBarFrame.minY,
              size.hasFinitePositiveDimensions() else { return nil }
        let adjustedPoint = contentPoint(at: point)
        let destination: OverviewFloatingDestination
        let visibleFrame: CGRect
        if let newWorkspaceTarget, newWorkspaceTarget.frame.contains(adjustedPoint) {
            destination = .newWorkspace(newWorkspaceTarget.monitorId)
            visibleFrame = OverviewRenderGeometry.aspectFitRect(
                contentSize: monitor.frame.size,
                in: newWorkspaceTarget.frame
            )
        } else if let section = workspaceSection(at: point),
                  section.isEmpty || section.visibleFrame.contains(adjustedPoint)
        {
            destination = .workspace(section.workspaceId)
            visibleFrame = section.visibleFrame
        } else {
            return nil
        }
        let scale = visibleFrame.width / monitor.frame.width
        guard scale.isFinite, scale > 0 else { return nil }
        let proposed = CGRect(
            x: monitor.frame.minX + (adjustedPoint.x - visibleFrame.minX) / scale - size.width / 2,
            y: monitor.frame.minY + (adjustedPoint.y - visibleFrame.minY) / scale - size.height / 2,
            width: size.width,
            height: size.height
        )
        let frame = FloatingFrameGeometry.clamped(proposed, in: monitor.visibleFrame)
        let previewFrame = CGRect(
            x: visibleFrame.minX + (frame.minX - monitor.frame.minX) * scale,
            y: visibleFrame.minY + (frame.minY - monitor.frame.minY) * scale,
            width: frame.width * scale,
            height: frame.height * scale
        ).intersection(visibleFrame)
        return .floatingPlacement(destination: destination, frame: frame, previewFrame: previewFrame)
    }
}
