// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class TabRailManager {
    typealias SelectionHandler = (TabRailInfo, Int, WindowToken?) -> Void

    var onSelect: SelectionHandler?
    var ringOrderedAbove: (@MainActor (UInt32) -> UInt32?)?
    var onDrag: ((TabRailDrag) -> Void)?
    var acceptsDrags: (TabRailInfo) -> Bool = { _ in false }

    private var railWindows: [TabRailKey: TabRailWindow] = [:]
    private var railInfos: [TabRailKey: TabRailInfo] = [:]
    private let motionPolicy: MotionPolicy
    private let appInfoCache: AppInfoCache
    private var style: TabRailStyle = .compact

    init(motionPolicy: MotionPolicy = MotionPolicy(), appInfoCache: AppInfoCache = AppInfoCache()) {
        self.motionPolicy = motionPolicy
        self.appInfoCache = appInfoCache
    }

    func updateRails(_ infos: [TabRailInfo], forceOrdering: Bool = false, style: TabRailStyle = .compact) {
        self.style = style
        var desiredKeys = Set<TabRailKey>()
        desiredKeys.reserveCapacity(infos.count)
        for info in infos where info.tabCount > 0 {
            desiredKeys.insert(info.key)
            railInfos[info.key] = info
            if railWindows[info.key] != nil || Self.isRenderable(visibleTileFrame: info.visibleTileFrame) {
                updateRail(info, forceOrdering: forceOrdering)
            }
        }

        let staleWindowKeys = railWindows.keys.filter { !desiredKeys.contains($0) }
        for key in staleWindowKeys {
            railWindows.removeValue(forKey: key)?.close()
        }
        let staleInfoKeys = railInfos.keys.filter { !desiredKeys.contains($0) }
        for key in staleInfoKeys {
            railInfos.removeValue(forKey: key)
        }
    }

    func applyAnimationGeometry(
        _ commands: [TabRailGeometryCommand],
        in workspaceId: WorkspaceDescriptor.ID? = nil
    ) {
        for command in commands {
            if let workspaceId, command.key.workspaceId != workspaceId {
                continue
            }
            if let window = railWindows[command.key] {
                window.updateAnimationGeometry(command)
                continue
            }
            guard Self.isRenderable(visibleTileFrame: command.visibleTileFrame),
                  let info = railInfos[command.key]
            else {
                continue
            }
            let presentedInfo = TabRailInfo(
                workspaceId: info.workspaceId,
                owner: info.owner,
                plannedSeq: info.plannedSeq,
                tileFrame: command.tileFrame,
                visibleTileFrame: command.visibleTileFrame,
                tabCount: info.tabCount,
                activeVisualIndex: info.activeVisualIndex,
                activeWindowId: info.activeWindowId,
                tabs: info.tabs,
                orderingWindowId: command.orderingWindowId,
                displayFrame: command.displayFrame
            )
            railInfos[command.key] = presentedInfo
            updateRail(presentedInfo, forceOrdering: false)
        }
    }

    func existingWindow(for key: TabRailKey) -> NSWindow? {
        railWindows[key]
    }

    func rail(orderedAbove target: Int, at location: CGPoint?) -> TabRailWindow? {
        railWindows.values.first { $0.isOrderedAbove(target, at: location) }
    }

    func dragTarget(at point: CGPoint) -> TabRailDropTarget? {
        for index in railWindows.indices {
            guard let hit = railWindows[index].value.dragTarget(at: point) else { continue }
            let key = railWindows[index].key
            return TabRailDropTarget(
                workspaceId: key.workspaceId, owner: key.owner, token: hit.token, visualIndex: hit.visualIndex
            )
        }
        return nil
    }

    func isPoint(_ point: CGPoint, overRailFor key: TabRailKey) -> Bool {
        railWindows[key]?.covers(point) == true
    }

    func isPoint(
        _ point: CGPoint, levelWithRailAtTopOf frame: CGRect, in workspaceId: WorkspaceDescriptor.ID
    ) -> Bool {
        railWindows.contains { $0.key.workspaceId == workspaceId && $0.value.isLevel(with: point, atTopOf: frame) }
    }

    private func updateRail(_ info: TabRailInfo, forceOrdering: Bool) {
        let key = info.key
        let window = railWindows[key] ?? {
            let window = TabRailWindow(
                owner: info.owner, workspaceId: info.workspaceId, motionPolicy: motionPolicy,
                appInfoCache: appInfoCache, style: style
            )
            window.onSelect = { [weak self] info, visualIndex, token in
                self?.onSelect?(info, visualIndex, token)
            }
            window.ringOrderedAbove = { [weak self] in self?.ringOrderedAbove?($0) }
            window.onDrag = { [weak self] drag in
                self?.onDrag?(drag)
            }
            window.acceptsDrags = { [weak self] in self?.acceptsDrags($0) ?? false }
            railWindows[key] = window
            return window
        }()
        window.update(info: info, forceOrdering: forceOrdering, style: style)
    }

    func removeAll() {
        for (_, window) in railWindows {
            window.close()
        }
        railWindows.removeAll()
        railInfos.removeAll()
    }

    static func isRenderable(visibleTileFrame: CGRect) -> Bool {
        !visibleTileFrame.isNull
            && visibleTileFrame.width >= TabRailMetrics.minVisibleIntersection
            && visibleTileFrame.height >= TabRailMetrics.minVisibleIntersection
    }
}
