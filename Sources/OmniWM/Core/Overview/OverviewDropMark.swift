// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

enum OverviewDropMark: Equatable {
    case line(CGRect)
    case area(CGRect)

    var frame: CGRect {
        switch self {
        case let .line(frame),
             let .area(frame): frame
        }
    }
}

extension OverviewLayout {
    private var markThickness: CGFloat {
        6 * metrics.unit
    }

    var targetWorkspaceId: WorkspaceDescriptor.ID? {
        dragTarget.flatMap(workspaceId)
    }

    func workspaceId(of target: OverviewDragTarget) -> WorkspaceDescriptor.ID? {
        switch target {
        case let .floatingPlacement(.workspace(workspaceId), _, _),
             let .dwindleInsert(workspaceId, _, _),
             let .niriWindowInsert(workspaceId, _, _),
             let .niriColumnInsert(workspaceId, _),
             let .workspaceMove(workspaceId):
            workspaceId
        case .floatingPlacement(.newWorkspace, _, _),
             .newWorkspace:
            nil
        }
    }

    var isTargetingNewWorkspace: Bool {
        switch dragTarget {
        case .newWorkspace,
             .floatingPlacement(.newWorkspace, _, _): true
        default: false
        }
    }

    var dragTargetControl: OverviewControl? {
        if isTargetingNewWorkspace { return newWorkspaceTarget.map { .newWorkspace($0.monitorId) } }
        return targetWorkspaceId.map(OverviewControl.workspace)
    }

    var dropMark: OverviewDropMark? {
        dragTarget.flatMap(dropMark)
    }

    func placeFrame(for target: OverviewDragTarget) -> CGRect? {
        switch target {
        case let .workspaceMove(id):
            guard let section = workspaceSections.first(where: { $0.workspaceId == id }) else { return nil }
            return section.isEmpty || section.labelFrame.isEmpty ? section.sectionFrame : section.labelFrame
        case .newWorkspace: return newWorkspaceTarget?.frame
        default: return dropMark(for: target)?.frame
        }
    }

    func dropMark(for target: OverviewDragTarget) -> OverviewDropMark? {
        switch target {
        case let .floatingPlacement(_, _, previewFrame):
            return .area(previewFrame)
        case let .dwindleInsert(_, handle, direction):
            return window(for: handle).map {
                .area(WindowMoveGeometry.targetFrame(in: $0.pictureFrame(metrics), direction: direction))
            }
        case let .niriWindowInsert(workspaceId, handle, position):
            guard let window = window(for: handle),
                  let section = workspaceSections.first(where: { $0.workspaceId == workspaceId }) else { return nil }
            let frame = window.pictureFrame(metrics)
            let half = markThickness / 2
            return .line(
                section.orientation == .horizontal
                    ? CGRect(
                        x: frame.minX, y: (position == .before ? frame.maxY : frame.minY) - half,
                        width: frame.width, height: markThickness
                    )
                    : CGRect(
                        x: (position == .before ? frame.maxX : frame.minX) - half, y: frame.minY,
                        width: markThickness, height: frame.height
                    )
            )
        case let .niriColumnInsert(workspaceId, insertIndex):
            guard let zone = niriColumnDropZonesByWorkspace[workspaceId]?
                .first(where: { $0.insertIndex == insertIndex }),
                let section = workspaceSections.first(where: { $0.workspaceId == workspaceId }) else { return nil }
            return .line(OverviewAxis(section.orientation).frame(
                start: zone.line - markThickness / 2, span: markThickness, across: section.contentFrame
            ))
        case .newWorkspace,
             .workspaceMove:
            return nil
        }
    }
}
