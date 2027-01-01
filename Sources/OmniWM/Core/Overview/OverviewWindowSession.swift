// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import Foundation
import QuartzCore

@MainActor
final class OverviewWindowSession {
    private let projection: OverviewViewportProjection
    private let ownedWindowRegistry: OwnedWindowRegistry
    private let motionPolicy: MotionPolicy
    var onLayoutsUpdated: (() -> Void)?
    var previewForHandle: ((WindowHandle) -> OverviewPreviewFrame?)?
    private var dragPreview: (handle: WindowHandle, ghost: OverviewDragGhost)?
    private var palette = OverviewRenderPalette.default

    var dragPreviewRequest: OverviewPreviewRequest? {
        guard let dragPreview else { return nil }
        let scale = dragPreview.ghost.backingScaleFactor
        return OverviewPreviewRequest(
            handle: dragPreview.handle,
            pixelWidth: Int(ceil(dragPreview.ghost.pictureFrame.width * scale)),
            pixelHeight: Int(ceil(dragPreview.ghost.pictureFrame.height * scale))
        )
    }

    func beginDragPreview(for handle: WindowHandle, data: OverviewWindowLayoutData, cursorLocation: CGPoint) {
        endDragPreview()
        guard !windows.isEmpty else { return }
        let ghost = OverviewDragGhost(
            originalFrame: data.frame, ownedWindowRegistry: ownedWindowRegistry, appIcon: data.appIcon,
            palette: palette,
            metrics: projection.canonicalLayout()?.metrics ?? OverviewMetrics()
        )
        dragPreview = (handle, ghost)
        for window in windows { window.outline(handle) }
        ghost.updatePreview(previewForHandle?(handle))
        ghost.showAt(cursorLocation: cursorLocation)
        onLayoutsUpdated?()
    }

    func updateDragPreviewPosition(cursorLocation: CGPoint) {
        dragPreview?.ghost.moveTo(cursorLocation: cursorLocation)
    }

    func updateDragPreviewFeedback(_ text: String, isValid: Bool) {
        guard let dragPreview else { return }
        dragPreview.ghost.updateFeedback(text, isValid: isValid)
        (isValid ? NSCursor.closedHand : NSCursor.operationNotAllowed).set()
    }

    func endDragPreview() {
        guard let dragPreview else { return }
        self.dragPreview = nil
        for window in windows { window.outline(nil) }
        dragPreview.ghost.destroy()
        NSCursor.arrow.set()
        onLayoutsUpdated?()
    }

    private var windows: [OverviewWindow] = []
    private var windowsByDisplayId: [CGDirectDisplayID: OverviewWindow] = [:]
    private var magnificationWindow: OverviewWindow?
    var isTabPickerOpen: Bool {
        windows.contains(where: \.isTabPickerOpen)
    }

    init(
        projection: OverviewViewportProjection,
        ownedWindowRegistry: OwnedWindowRegistry,
        motionPolicy: MotionPolicy
    ) {
        self.projection = projection
        self.ownedWindowRegistry = ownedWindowRegistry
        self.motionPolicy = motionPolicy
    }

    var displayIds: [CGDirectDisplayID] {
        windows.map(\.displayId)
    }

    func contentsScale(on displayId: CGDirectDisplayID) -> CGFloat? {
        windowsByDisplayId[displayId]?.contentsScale
    }

    func updatePalette(_ palette: OverviewRenderPalette) {
        self.palette = palette
        for window in windows { window.updatePalette(palette) }
    }

    func createWindows(controller: OverviewController, monitors: [Monitor], palette: OverviewRenderPalette) {
        closeWindows()
        self.palette = palette

        for monitor in monitors {
            let window = OverviewWindow(monitor: monitor, palette: palette)
            window.previewForHandle = previewForHandle

            window.onWindowSelected = { [weak controller, weak self] monitorId, handle in
                self?.projection.activeInteractionMonitorId = monitorId
                controller?.input.selectAndActivateWindow(handle)
            }
            window.onWindowClosed = { [weak controller, weak self] monitorId, handle in
                self?.projection.activeInteractionMonitorId = monitorId
                controller?.closeWindow(handle)
            }
            bindMapEvents(window, controller: controller)
            window.onWorkspaceSelected = { [weak controller, weak self] monitorId, workspaceId in
                self?.projection.activeInteractionMonitorId = monitorId
                controller?.activateWorkspace(workspaceId)
            }
            window.onDismiss = { [weak controller, weak self] monitorId in
                self?.projection.activeInteractionMonitorId = monitorId
                controller?.input.dismissToSelection(animated: true)
            }
            window.onScrollEvent = { [weak controller] monitorId, event in
                controller?.input.handleScroll(event, on: monitorId)
            }
            window.onDragBegin = { [weak controller] monitorId, handle, start in
                controller?.drag.beginDrag(on: monitorId, handle: handle, startPoint: start)
            }
            window.onDragUpdate = { [weak controller] monitorId, point in
                controller?.drag.updateDrag(on: monitorId, at: point)
            }
            window.onDragEnd = { [weak controller] monitorId, point in
                controller?.drag.endDrag(on: monitorId, at: point)
            }

            windows.append(window)
            windowsByDisplayId[monitor.displayId] = window
        }
    }

    private func bindMapEvents(_ window: OverviewWindow, controller: OverviewController) {
        window.onClearSearch = { [weak controller, weak self] monitorId in
            self?.projection.activeInteractionMonitorId = monitorId
            controller?.input.updateSearchQuery("")
        }
        window.onNewWorkspace = { [weak controller] monitorId in
            controller?.createWorkspace(on: monitorId)
        }
        window.onTabSelected = { [weak controller] monitorId, handle in
            controller?.input.selectTab(handle, on: monitorId)
        }
        window.onPan = { [weak controller] monitorId, delta in
            controller?.input.adjustScrollOffset(by: delta, on: monitorId)
        }
        window.onPlacePointed = { [weak controller] monitorId, point in
            controller?.move.point(at: point, on: monitorId)
        }
        window.onPlacePressed = { [weak controller] monitorId, point in
            controller?.move.press(at: point, on: monitorId)
        }
        window.onControl = { [weak controller] monitorId, control in
            controller?.input.press(control, on: monitorId)
        }
        window.onNoticeButton = { [weak controller, weak self] monitorId, button in
            self?.projection.activeInteractionMonitorId = monitorId
            controller?.press(button)
        }
        window.onWorkspaceNamed = { [weak controller] monitorId, workspaceId in
            controller?.input.visit(workspaceId, on: monitorId)
        }
        window.onMagnify = { [weak controller] monitorId, pinch, point in
            controller?.input.magnify(pinch, at: point, on: monitorId)
        }
    }

    func showWindows() {
        let primaryWindow = primaryOverviewWindow()

        if let primaryWindow {
            primaryWindow.show(asKeyWindow: true)
            ownedWindowRegistry.register(
                primaryWindow,
                surfaceId: "overview-\(String(describing: primaryWindow.monitorId))",
                policy: SurfacePolicy(
                    kind: .overview,
                    hitTestPolicy: .interactive,
                    capturePolicy: .included,
                    suppressesManagedFocusRecovery: true
                )
            )
        }

        for window in windows where primaryWindow == nil || window !== primaryWindow {
            window.show(asKeyWindow: false)
            ownedWindowRegistry.register(
                window,
                surfaceId: "overview-\(String(describing: window.monitorId))",
                policy: SurfacePolicy(
                    kind: .overview,
                    hitTestPolicy: .interactive,
                    capturePolicy: .included,
                    suppressesManagedFocusRecovery: true
                )
            )
        }
    }

    func show(_ notice: OverviewNotice) {
        primaryOverviewWindow()?.show(notice)
    }

    func hideNotice() {
        primaryOverviewWindow()?.hideNotice()
    }

    func primaryOverviewWindow() -> OverviewWindow? {
        guard let primaryMonitorId = projection.activeInteractionMonitorId ?? windows.first?.monitorId
        else { return nil }
        return windows.first(where: { $0.monitorId == primaryMonitorId })
    }

    func magnify(_ pinch: OverviewPinch) -> Bool {
        if case let .began(screenPoint, _) = pinch {
            magnificationWindow = windows.first { $0.isVisible && $0.frame.contains(screenPoint) }
        }
        guard let magnificationWindow else { return false }
        switch pinch {
        case .ended,
             .cancelled:
            self.magnificationWindow = nil
        case .began,
             .changed:
            break
        }
        magnificationWindow.magnify(pinch)
        return true
    }

    func closeWindows() {
        endDragPreview()
        magnificationWindow = nil
        for window in windows {
            ownedWindowRegistry.unregister(surfaceId: "overview-\(String(describing: window.monitorId))")
            window.hide()
            window.close()
        }
        windows.removeAll()
        windowsByDisplayId.removeAll(keepingCapacity: true)
    }

    func updateDropTargets() {
        for window in windows {
            window.show(projection.moving)
            window.updateDropTarget(projection.layoutsByMonitor[window.monitorId]?.dragTarget)
        }
    }

    func updateWindowDisplays(
        state: OverviewState,
        update: OverviewLayoutUpdate = .preserve,
        on monitorId: Monitor.ID? = nil
    ) {
        for window in windows {
            let layout = projection.layoutsByMonitor[window.monitorId] ?? .init()
            window.show(projection.moving)
            window.updateLayout(
                layout,
                state: state,
                searchQuery: projection.searchQuery,
                isSearchTextSelected: projection.isSearchTextSelected,
                selectedWindowHandle: projection.selectedWindowHandle,
                animationsEnabled: motionPolicy.animationsEnabled,
                selection: projection.selection,
                update: monitorId == nil || monitorId == window.monitorId ? update : .preserve
            )
        }
        onLayoutsUpdated?()
    }

    func scroll(on monitorId: Monitor.ID) -> Bool {
        guard let layout = projection.layoutsByMonitor[monitorId],
              let window = windows.first(where: { $0.monitorId == monitorId })
        else { return false }
        switch window.scroll(to: layout) {
        case .refused:
            return false
        case .moved:
            return true
        case .changedVisibleWindows:
            onLayoutsUpdated?()
            return true
        }
    }

    func updatePreview(_ frame: OverviewPreviewFrame?, for handle: WindowHandle) {
        if dragPreview?.handle === handle { dragPreview?.ghost.updatePreview(frame) }
        for window in windows where projection.layoutsByMonitor[window.monitorId]?.window(for: handle) != nil {
            window.updatePreview(frame, for: handle, animated: motionPolicy.animationsEnabled)
        }
    }

    func installAnimation(
        _ transition: OverviewNativeTransition,
        on displayId: CGDirectDisplayID,
        completion: OverviewAnimationCompletion
    ) -> Bool {
        windowsByDisplayId[displayId]?.installAnimation(transition, completion: completion) ?? false
    }

    func cancelAnimations() {
        for window in windows { window.cancelAnimation() }
    }

    func presentProgress(_ progress: Double) {
        for window in windows { window.presentProgress(progress) }
    }
}
