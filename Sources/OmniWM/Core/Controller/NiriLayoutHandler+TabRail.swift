// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

extension NiriLayoutHandler {
    func desiredTabRailInfos() -> [TabRailInfo] {
        guard let controller, let engine = controller.niriEngine else { return [] }

        var infos: [TabRailInfo] = []
        for monitor in controller.workspaceManager.monitors {
            guard let workspace = controller.workspaceManager.activeWorkspaceOrFirst(on: monitor.id),
                  controller.workspaceManager.activeLayoutKind(for: workspace.id) == .niri
            else { continue }

            infos.append(contentsOf: niriTabRailInfos(
                engine: engine,
                workspaceId: workspace.id,
                monitor: monitor
            ))
        }
        return infos
    }

    func niriTabRailGeometryCommands(
        engine: NiriLayoutEngine,
        workspaceId: WorkspaceDescriptor.ID,
        monitor: LayoutMonitorSnapshot,
        mode: TabRailMode,
        showsSharedEdgePreviews: Bool = false
    ) -> [TabRailGeometryCommand] {
        guard mode != .hidden else { return [] }
        let columns = engine.columns(in: workspaceId)
        let columnSpan = columns.span
        var firstTabbedIndex = 0
        while firstTabbedIndex < columnSpan.count, !columnSpan[firstTabbedIndex].isTabbed {
            firstTabbedIndex += 1
        }
        guard firstTabbedIndex < columnSpan.count else { return [] }
        let tabbedColumns = columnSpan.extracting(droppingFirst: firstTabbedIndex)
        let isPortrait = monitor.orientation == .vertical
        if isPortrait || showsSharedEdgePreviews,
           let pictures = controller?.niriEdgePictures,
           isPortrait || !pictures.pictures.isEmpty
        {
            return tabRailCommands(
                columns: tabbedColumns, engine: engine, workspaceId: workspaceId,
                monitor: monitor, mode: mode, pictures: pictures
            )
        }
        return tabRailCommands(
            columns: tabbedColumns, engine: engine, workspaceId: workspaceId, monitor: monitor, mode: mode
        )
    }

    private func tabRailCommands(
        columns: borrowing Span<NiriContainer>,
        engine: NiriLayoutEngine,
        workspaceId: WorkspaceDescriptor.ID,
        monitor: LayoutMonitorSnapshot,
        mode: TabRailMode,
        pictures: borrowing NiriEdgePictures? = nil
    ) -> [TabRailGeometryCommand] {
        let usesPictures = pictures != nil
        let edge = engine.renderStyle.tabIndicatorEdge
        let overlaysWindow = mode.effective(at: edge) == .overlay
        let needsActiveWindow = overlaysWindow || usesPictures || edge == .top
        var commands: [TabRailGeometryCommand] = []
        for index in columns.indices where columns[index].isTabbed {
            let column = columns[index]
            let isDragged = engine.isLiveDraggedColumn(column)
            let activeWindow = needsActiveWindow && !isDragged
                ? engine.projectedActiveWindow(in: column, workspaceId: workspaceId) : nil
            guard !isDragged, !activeWindowIgnoresTopBarReserve(activeWindow: activeWindow, edge: edge) else {
                commands.append(TabRailGeometryCommand(
                    key: TabRailKey(workspaceId: workspaceId, owner: .niriColumn(column.id)),
                    tileFrame: .zero,
                    visibleTileFrame: .null
                ))
                continue
            }
            var picture: NiriEdgePicturePresentation?
            var tileInset = NiriRailTileInset.zero
            if let activeWindow {
                picture = pictures?.presentation(for: activeWindow.token)
                if overlaysWindow || edge == .top {
                    tileInset = railTileInset(
                        column: column, activeWindow: activeWindow, edge: edge,
                        barReserve: engine.renderStyle.tabIndicatorWidth
                    )
                }
            }
            commands.append(tabRailGeometry(
                column: column, workspaceId: workspaceId, visibleFrame: monitor.visibleFrame, picture: picture,
                tileInset: tileInset, edge: edge
            ))
        }
        return commands
    }

    private func niriTabRailInfos(
        engine: NiriLayoutEngine,
        workspaceId: WorkspaceDescriptor.ID,
        monitor: Monitor
    ) -> [TabRailInfo] {
        guard let controller else { return [] }
        let edge = engine.renderStyle.tabIndicatorEdge
        let overlaysWindow = controller.settings.tabRailModeUntracked.effective(at: edge) == .overlay
        var infos: [TabRailInfo] = []
        for column in engine.columns(in: workspaceId) where column.isTabbed && !engine.isLiveDraggedColumn(column) {
            let windows = engine.projectedWindows(in: column, workspaceId: workspaceId)
            guard windows.count > 1 else { continue }

            guard let activeWindow = engine.projectedActiveWindow(in: column, workspaceId: workspaceId),
                  !activeWindowIgnoresTopBarReserve(activeWindow: activeWindow, edge: edge)
            else { continue }
            let activeWindowId = controller.workspaceManager.entry(for: activeWindow.token)?.windowId
            guard let activeStorageIndex = windows.firstIndex(where: { $0 === activeWindow }) else { continue }
            let activeVisualIndex = windows.count - 1 - activeStorageIndex
            let tabs = tabbedColumnTabs(
                windows: windows,
                activeVisualIndex: activeVisualIndex,
                controller: controller
            ).map { tab in
                tab.token.map { engine.isLiveDraggedWindow($0, in: workspaceId) } == true ? Self.blankTab(tab) : tab
            }
            let isPortrait = engine.monitor(for: monitor.id)?.orientation == .vertical
            let usesPictures = isPortrait || controller.settings.niri.showSharedEdgePreviewsUntracked
            let picture = usesPictures ? controller.niriEdgePictures.presentation(for: activeWindow.token) : nil
            let tileInset = overlaysWindow || edge == .top
                ? railTileInset(
                    column: column, activeWindow: activeWindow, edge: edge,
                    barReserve: engine.renderStyle.tabIndicatorWidth
                )
                : .zero
            let geometry = tabRailGeometry(
                column: column, workspaceId: workspaceId, visibleFrame: monitor.visibleFrame, picture: picture,
                nativeFrame: column.renderedFrame ?? column.frame, tileInset: tileInset, edge: edge
            )

            infos.append(
                TabRailInfo(
                    workspaceId: workspaceId,
                    owner: .niriColumn(column.id),
                    plannedSeq: controller.workspaceManager.worldSeq,
                    tileFrame: geometry.tileFrame,
                    visibleTileFrame: geometry.visibleTileFrame,
                    tabCount: windows.count,
                    activeVisualIndex: activeVisualIndex,
                    activeWindowId: activeWindowId,
                    tabs: tabs,
                    orderingWindowId: geometry.orderingWindowId,
                    displayFrame: geometry.displayFrame
                )
            )
        }
        return infos
    }

    private func tabRailGeometry(
        column: NiriContainer,
        workspaceId: WorkspaceDescriptor.ID,
        visibleFrame: CGRect,
        picture: NiriEdgePicturePresentation?,
        nativeFrame: CGRect? = nil,
        tileInset: NiriRailTileInset = .zero,
        edge: TabRailPosition = .left
    ) -> TabRailGeometryCommand {
        var frame = column.edgeHiddenFrame.map { picture == nil ? CGRect.zero : $0 }
            ?? nativeFrame ?? column.renderedFrame ?? .zero
        if tileInset != .zero {
            switch edge {
            case .left where frame.width > tileInset.leading:
                frame = CGRect(
                    x: frame.minX + tileInset.leading, y: frame.minY,
                    width: frame.width - tileInset.leading, height: frame.height
                )
            case .top where frame.width > tileInset.leading + tileInset.trailing && frame.height > tileInset.top:
                frame = CGRect(
                    x: frame.minX + tileInset.leading, y: frame.minY,
                    width: frame.width - tileInset.leading - tileInset.trailing,
                    height: frame.height - tileInset.top
                )
            default:
                break
            }
        }
        let isValid = !frame.isNull && !frame.isInfinite && frame.width > 0 && frame.height > 0
        return TabRailGeometryCommand(
            key: TabRailKey(workspaceId: workspaceId, owner: .niriColumn(column.id)),
            tileFrame: isValid ? frame : .zero,
            visibleTileFrame: isValid ? frame.intersection(visibleFrame) : .null,
            orderingWindowId: picture.map { Int($0.windowId) },
            displayFrame: picture?.displayFrame
        )
    }

    private func activeWindowIgnoresTopBarReserve(activeWindow: NiriWindow?, edge: TabRailPosition) -> Bool {
        guard edge == .top, let activeWindow else { return false }
        return activeWindow.sizingMode == .fullscreen || activeWindow.sizingMode == .maximized
    }

    private func railTileInset(
        column: NiriContainer,
        activeWindow: NiriWindow,
        edge: TabRailPosition,
        barReserve: CGFloat
    ) -> NiriRailTileInset {
        guard let windowFrame = activeWindow.renderedFrame ?? activeWindow.frame,
              let columnFrame = column.renderedFrame ?? column.frame
        else { return .zero }
        switch edge {
        case .left:
            return NiriRailTileInset(leading: windowFrame.minX - columnFrame.minX)
        case .top:
            guard let settledWindow = activeWindow.frame, let settledColumn = column.frame else { return .zero }
            return NiriRailTileInset(
                leading: settledWindow.minX - settledColumn.minX,
                trailing: settledColumn.maxX - settledWindow.maxX,
                top: max(0, settledColumn.maxY - settledWindow.maxY - barReserve)
            )
        }
    }

    private static func blankTab(_ tab: TabRailTabInfo) -> TabRailTabInfo {
        TabRailTabInfo(
            visualIndex: tab.visualIndex,
            token: nil,
            windowId: nil,
            appName: nil,
            title: nil,
            isActive: tab.isActive
        )
    }

    private func tabbedColumnTabs(
        windows: [NiriWindow],
        activeVisualIndex: Int,
        controller: WMController
    ) -> [TabRailTabInfo] {
        guard !windows.isEmpty else { return [] }
        let clampedActiveVisualIndex = min(max(0, activeVisualIndex), windows.count - 1)
        var tabs: [TabRailTabInfo] = []
        tabs.reserveCapacity(windows.count)
        for visualIndex in 0 ..< windows.count {
            let storageIndex = windows.count - 1 - visualIndex
            let window = windows[storageIndex]
            let entry = controller.workspaceManager.entry(for: window.token)
            let presentation = entry.map { entry in
                controller.appInfoCache.presentation(
                    for: entry,
                    title: entry.managedReplacementMetadata?.title ?? UInt32(exactly: entry.windowId).flatMap {
                        AXWindowService.titlePreferFast(windowId: $0)
                    },
                    cachedProcessOnly: true
                )
            }
            tabs.append(
                TabRailTabInfo(
                    visualIndex: visualIndex,
                    token: window.token,
                    windowId: entry?.windowId,
                    appName: presentation?.name,
                    title: presentation?.title,
                    isActive: visualIndex == clampedActiveVisualIndex,
                    icon: presentation?.icon
                )
            )
        }
        return tabs
    }

    func selectTabInNiri(
        info: TabRailInfo,
        visualIndex: Int,
        expectedToken: WindowToken?
    ) {
        guard let controller, let engine = controller.niriEngine else { return }
        guard let selection = tabSelection(
            info: info,
            visualIndex: visualIndex,
            expectedToken: expectedToken,
            controller: controller,
            engine: engine
        ) else { return }
        let workspaceId = info.workspaceId
        let column = selection.column
        let target = selection.target
        let storageIndex = selection.storageIndex

        let activeTileChanged = column.activeTileIdx != storageIndex
        controller.surfaceReconciler.noteTabSelection(target.token)
        controller.workspaceManager.withEngineMutationScope {
            column.setActiveTileIdx(storageIndex)
            engine.updateTabbedColumnVisibility(column: column)
        }
        if activeTileChanged {
            recordLayoutOperation(.tabActivated(token: target.token), in: workspaceId, source: .mouse)
        }

        var state = controller.workspaceManager.niriViewportState(for: workspaceId)
        revealSelectedTab(target, workspaceId: workspaceId, engine: engine, controller: controller, state: &state)
        activateNode(
            target, in: workspaceId, state: &state,
            options: .init(
                activateWindow: false,
                ensureVisible: false,
                focusOrigin: .pointerSelection,
                startAnimation: false
            )
        )
        _ = controller.workspaceManager.applySessionPatch(
            .init(
                workspaceId: workspaceId,
                viewportState: state,
                rememberedFocusToken: nil,
                plannedSeq: controller.workspaceManager.worldSeq
            )
        )
        if controller.workspaceManager.animationDriver.hasMotion(in: workspaceId)
            || engine.hasAnyWindowAnimationsRunning(in: workspaceId)
        {
            controller.layoutRefreshController.startScrollAnimation(for: workspaceId)
        }
    }

    private struct TabSelection {
        let column: NiriContainer
        let target: NiriWindow
        let storageIndex: Int
    }

    private func tabSelection(
        info: TabRailInfo,
        visualIndex: Int,
        expectedToken: WindowToken?,
        controller: WMController,
        engine: NiriLayoutEngine
    ) -> TabSelection? {
        guard case let .niriColumn(columnId) = info.owner else { return nil }
        let workspaceId = info.workspaceId
        guard controller.workspaceManager.activeLayoutKind(for: workspaceId) == .niri else { return nil }
        guard controller.workspaceManager.isSeqCurrent(
            info.plannedSeq,
            for: workspaceId,
            domains: .layoutCommit
        ) else {
            return nil
        }
        guard let column = engine.columns(in: workspaceId).first(where: { $0.id == columnId }) else { return nil }

        let windows = engine.projectedWindows(in: column, workspaceId: workspaceId)
        let target: NiriWindow
        if let expectedToken {
            guard let expectedWindow = windows.first(where: { $0.token == expectedToken }) else { return nil }
            target = expectedWindow
        } else {
            let storageIndex = windows.count - 1 - visualIndex
            guard windows.indices.contains(storageIndex) else { return nil }
            target = windows[storageIndex]
        }
        guard let storageIndex = column.windowNodes.firstIndex(where: { $0 === target }) else { return nil }

        return TabSelection(column: column, target: target, storageIndex: storageIndex)
    }

    private func revealSelectedTab(
        _ target: NiriWindow,
        workspaceId: WorkspaceDescriptor.ID,
        engine: NiriLayoutEngine,
        controller: WMController,
        state: inout ViewportState
    ) {
        controller.workspaceManager.withEngineMutationScope {
            if let monitor = controller.workspaceManager.monitor(for: workspaceId) {
                let gap = controller.innerGap(for: monitor)
                let workingFrame = controller.niriWorkingFrame(for: monitor)
                engine.ensureSelectionVisible(
                    node: target,
                    context: .init(
                        workspaceId: workspaceId,
                        motion: controller.motionPolicy.snapshot(),
                        workingFrame: workingFrame,
                        gaps: gap,
                        orientation: resolvedOrientation(
                            for: workspaceId,
                            monitor: monitor,
                            engine: engine
                        )
                    ),
                    state: &state
                )
            }
        }
    }
}

struct NiriRailTileInset: Equatable {
    static let zero = NiriRailTileInset()

    var leading: CGFloat = 0
    var trailing: CGFloat = 0
    var top: CGFloat = 0
}
