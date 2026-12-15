// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

extension NiriLayoutHandler {
    func readySharedEdgeTokens(in workspaceId: WorkspaceDescriptor.ID) -> Set<WindowToken>? {
        guard let controller, controller.settings.niri.showSharedEdgePreviewsUntracked,
              let monitor = controller.niriEngine?.monitorForWorkspace(workspaceId), monitor.orientation == .horizontal
        else { return nil }
        let ready = controller.niriEdgePictures.readyTokens(in: workspaceId, on: monitor)
        return ready.isEmpty ? nil : ready
    }

    func edgePictureState(for input: WorkspaceRefreshInput, controller: WMController) -> NiriEdgePictureState {
        guard input.isActiveWorkspace else { return .none }
        let isPortrait = input.monitor.orientation == .vertical
        if !isPortrait {
            guard controller.settings.niri.showSharedEdgePreviewsUntracked,
                  controller.niriEngine?.edgePicturesAvailable == true,
                  controller.workspaceManager.monitors.contains(where: {
                      NiriMonitorPlaneGeometry.sharedHorizontalEdge(of: input.monitor.frame, with: $0.frame) != nil
                  }) else { return .none }
        }
        let available = !isPortrait
            || (controller.niriEngine?.edgePicturesAvailable ?? ScreenCapturePermissionMonitor.shared.isGranted)
        let presenter = isPortrait && available ? controller.niriEdgePictures : nil
        var ready: Set<WindowToken> = []
        var parkedAbove: Set<WindowToken> = []
        var parkedBelow: Set<WindowToken> = []
        for window in input.windows where !window.isNativeFullscreenSuspended
            && !input.excludedTokens.contains(window.token)
            && controller.workspaceManager.entry(for: window.token)?.axRef != nil
        {
            if presenter?.hasReadyStill(window.token, in: input.workspaceId, on: input.monitor) == true {
                ready.insert(window.token)
            }
            if window.hiddenState?.offscreenSide == AxisHideEdge.maximum.encodedHideSide {
                parkedAbove.insert(window.token)
            } else if window.hiddenState?.offscreenSide == AxisHideEdge.minimum.encodedHideSide {
                parkedBelow.insert(window.token)
            }
        }
        return NiriEdgePictureState(
            isAvailable: available, readyTokens: ready, parkedAboveTokens: parkedAbove, parkedBelowTokens: parkedBelow
        )
    }

    func picturePreferredFocus(
        in workspaceId: WorkspaceDescriptor.ID,
        state: ViewportState,
        pictures: NiriEdgePictureState,
        isRelayout: Bool
    ) -> WindowToken? {
        guard isRelayout, let controller else { return nil }
        if let selectedId = state.selectedNodeId,
           let selected = controller.niriEngine?.findNode(by: selectedId, in: workspaceId) as? NiriWindow,
           pictures.parkedAboveTokens.contains(selected.token) || pictures.parkedBelowTokens.contains(selected.token)
        {
            return selected.token
        }
        return controller.workspaceManager.preferredFocusToken(in: workspaceId)
    }

    func shouldPreparePictures(snapshot: NiriWorkspaceSnapshot, animationTime: TimeInterval?) -> Bool {
        guard snapshot.isActiveWorkspace,
              snapshot.edgePictures.isAvailable else { return false }
        guard animationTime != nil else { return true }
        guard let controller else { return false }
        return controller.workspaceManager.animationDriver.hasGesture(in: snapshot.workspaceId)
            || controller.niriEdgePictures.needsMotionPreparation(in: snapshot.workspaceId)
    }

    func picturePreparation(
        engine: NiriLayoutEngine,
        snapshot: NiriWorkspaceSnapshot,
        state: ViewportState,
        isSettled: Bool,
        time: TimeInterval = CACurrentMediaTime()
    ) -> NiriPicturePreparation? {
        guard snapshot.isActiveWorkspace,
              snapshot.edgePictures.isAvailable,
              engine.interactiveResize?.workspaceId != snapshot.workspaceId
        else { return nil }
        let columns = engine.projectedColumns(in: snapshot.workspaceId)
        guard !columns.isEmpty else { return nil }
        if snapshot.monitor.orientation == .horizontal {
            return sharedEdgePreparation(columns: columns, engine: engine, snapshot: snapshot, isSettled: isSettled)
        }
        let activeIndex = engine.projectedActiveColumnIndex(state: state, columns: columns, in: snapshot.workspaceId)
        let geometry = pictureColumnGeometry(
            columns: columns, activeIndex: activeIndex, state: state, snapshot: snapshot, time: time,
            isSettled: isSettled
        )
        let edgeIndex = geometry.lastIndex { $0.live.minY < snapshot.monitor.frame.maxY } ?? columns.startIndex
        let bottomIndex = geometry.firstIndex {
            $0.live.maxY > snapshot.niriWorkingFrame.minY && $0.live.minY < snapshot.monitor.frame.maxY
        }
        let gesture = controller?.workspaceManager.animationDriver.hasGesture(in: snapshot.workspaceId) == true
        var warm: [WindowToken: CGSize] = [:]
        var motion: [WindowToken: CGSize] = [:]
        for index in columns.indices {
            let isWarm = index == edgeIndex || index == edgeIndex + 1 || index == bottomIndex
            let isMotion = !isSettled && pictureMotionCandidate(
                columns[index], geometry: geometry[index], snapshot: snapshot,
                isActive: index == activeIndex, isGesture: gesture
            )
            guard isWarm || isMotion else { continue }
            let sizes = pictureWindowSizes(in: columns[index], engine: engine, snapshot: snapshot)
            if isWarm { warm.merge(sizes) { _, current in current } }
            if isMotion { motion.merge(sizes) { _, current in current } }
        }
        return NiriPicturePreparation(isSettled: isSettled, warmCandidates: warm, motionCandidates: motion)
    }

    private func sharedEdgePreparation(
        columns: [NiriProjectedColumn], engine: NiriLayoutEngine, snapshot: NiriWorkspaceSnapshot, isSettled: Bool
    ) -> NiriPicturePreparation {
        let display = snapshot.monitor.frame
        let edges = controller?.workspaceManager.monitors.compactMap {
            NiriMonitorPlaneGeometry.sharedHorizontalEdge(of: display, with: $0.frame)
        } ?? []
        let visible = columns.indices.filter { index in
            let column = columns[index].column
            guard let frame = column.isParked ? column.edgeHiddenFrame : column.renderedFrame else { return false }
            return NiriMonitorPlaneGeometry.overlaps(display, frame)
        }
        var candidates: Set<Int> = []
        for edge in edges {
            guard let index = edge == .minimum ? visible.first : visible.last else { continue }
            candidates.insert(index)
            let next = index + (edge == .minimum ? -1 : 1)
            if columns.indices.contains(next) { candidates.insert(next) }
        }
        var sizes: [WindowToken: CGSize] = [:]
        for index in candidates {
            sizes.merge(pictureWindowSizes(in: columns[index], engine: engine, snapshot: snapshot)) { _, size in size }
        }
        return NiriPicturePreparation(
            isSettled: isSettled, warmCandidates: isSettled ? sizes : [:], motionCandidates: isSettled ? [:] : sizes
        )
    }

    private func pictureMotionCandidate(
        _ column: NiriProjectedColumn,
        geometry: (live: CGRect, target: CGRect),
        snapshot: NiriWorkspaceSnapshot,
        isActive: Bool,
        isGesture: Bool
    ) -> Bool {
        if isActive, column.windows.allSatisfy({ snapshot.edgePictures.parkedAboveTokens.contains($0.token) }) {
            return true
        }
        if bottomPictureMotionCandidate(geometry: geometry, snapshot: snapshot, isGesture: isGesture) {
            return true
        }
        guard geometry.live.intersects(snapshot.monitor.frame),
              isGesture || geometry.target.maxY > snapshot.monitor.frame.maxY
        else { return false }
        let activeTab = column.column.isTabbed ? controller?.niriEngine?.projectedActiveWindow(in: column) : nil
        let displayed = activeTab.map { [$0] } ?? column.windows
        return displayed.allSatisfy { window in
            snapshot.windows.contains { $0.token == window.token && $0.hiddenState == nil }
        }
    }

    private func bottomPictureMotionCandidate(
        geometry: (live: CGRect, target: CGRect),
        snapshot: NiriWorkspaceSnapshot,
        isGesture: Bool
    ) -> Bool {
        let bottom = snapshot.monitor.visibleFrame.minY
        let floor = bottom + NiriLayoutViewport.minimumNativeBottomVisibility
        let live = geometry.live.maxY
        let target = isGesture ? live : geometry.target.maxY
        return min(live, target) < floor && max(live, target) > bottom
    }

    private func pictureColumnGeometry(
        columns: [NiriProjectedColumn],
        activeIndex: Int,
        state: ViewportState,
        snapshot: NiriWorkspaceSnapshot,
        time: TimeInterval,
        isSettled: Bool = false
    ) -> [(live: CGRect, target: CGRect)] {
        let containers = columns.map(\.column)
        let active = columns[activeIndex].column
        let liveOffset = isSettled ? state.viewOffset : controller.map {
            $0.workspaceManager.animationDriver.plannedRenderOffset(
                in: snapshot.workspaceId, localState: state,
                storeOffset: $0.workspaceManager.niriViewportState(for: snapshot.workspaceId).viewOffset,
                at: time
            )
        } ?? state.viewOffset
        let livePosition = (active.frame?.minY ?? snapshot.niriWorkingFrame.minY) - snapshot.niriWorkingFrame.minY
            + liveOffset
        let targetPosition = state.containerPosition(
            at: activeIndex, containers: containers, gap: snapshot.gap, sizeKeyPath: \.settledHeight
        ) + state.viewOffset
        var position: CGFloat = 0
        return columns.map { projected in
            let column = projected.column
            let height = column.settledHeight.roundedToPhysicalPixel(scale: snapshot.monitor.scale)
            let target = CGRect(
                x: snapshot.niriWorkingFrame.minX, y: snapshot.niriWorkingFrame.minY + position - targetPosition,
                width: snapshot.niriWorkingFrame.width, height: height
            )
            position += column.settledHeight + snapshot.gap
            let offset = column.renderOffset(at: time)
            let canonical = column.frame ?? target.offsetBy(dx: 0, dy: targetPosition)
            let live = canonical.offsetBy(dx: offset.x, dy: offset.y - livePosition)
            return (live.roundedToPhysicalPixels(scale: snapshot.monitor.scale), target)
        }
    }

    private func pictureWindowSizes(
        in column: NiriProjectedColumn,
        engine: NiriLayoutEngine,
        snapshot: NiriWorkspaceSnapshot
    ) -> [WindowToken: CGSize] {
        guard column.windows.allSatisfy({ $0.sizingMode == .normal }), let controller else { return [:] }
        let activeTab = column.column.isTabbed ? engine.projectedActiveWindow(in: column) : nil
        var sizes: [WindowToken: CGSize] = [:]
        for window in column.windows where activeTab == nil || window === activeTab {
            guard controller.workspaceManager.entry(for: window.token)?.axRef != nil,
                  !snapshot.excludedTokens.contains(window.token), let frame = window.frame
            else { continue }
            let size = CGSize(
                width: frame.width,
                height: snapshot.monitor.orientation == .horizontal ? frame.height
                    : column.column.settledHeight.roundedToPhysicalPixel(scale: snapshot.monitor.scale)
            )
            if size.hasFinitePositiveDimensions() { sizes[window.token] = size }
        }
        return sizes
    }
}
