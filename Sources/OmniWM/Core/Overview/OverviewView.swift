// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

@MainActor
final class OverviewView: NSView {
    private(set) var layout: OverviewLayout = .init()
    private(set) var searchQuery: String = ""
    private var isSearchTextSelected = false
    private(set) var palette: OverviewRenderPalette
    private(set) var selection: OverviewSelection?
    var takenHandle: WindowHandle?
    var moving: OverviewMoveState?
    var selectedWindowHandle: WindowHandle? {
        selection?.windowHandle
    }

    private(set) var presentationProgress: Double = 0

    private let displayId: CGDirectDisplayID

    var onWindowSelected: ((WindowHandle) -> Void)?
    var onWindowClosed: ((WindowHandle) -> Void)?
    var onNewWorkspace: (() -> Void)?
    var onTabSelected: ((WindowHandle) -> Void)?
    var onClearSearch: (() -> Void)?
    var onPan: ((CGVector) -> Void)?
    var onControl: ((OverviewControl) -> Void)?
    var onNoticeButton: ((OverviewNotice.Button) -> Void)?
    var onPlacePointed: ((CGPoint) -> Void)?
    var onPlacePressed: ((CGPoint) -> Void)?
    var onWorkspaceNamed: ((WorkspaceDescriptor.ID) -> Void)?
    var onWorkspaceSelected: ((WorkspaceDescriptor.ID) -> Void)?
    var onMagnify: ((OverviewPinch, CGPoint) -> Void)?
    var onDismiss: (() -> Void)?
    var onScrollEvent: ((OverviewScrollInput.Event) -> Void)?
    var onDragBegin: ((WindowHandle, CGPoint) -> Void)?
    var onDragUpdate: ((CGPoint) -> Void)?
    var onDragEnd: ((CGPoint) -> Void)?

    private var trackingArea: NSTrackingArea?
    private var pointer: CGPoint?
    private var panPoint: CGPoint?
    private var panned = false
    private var pinchPoint: CGPoint?
    private var hoveredControl: OverviewControl?
    private var hoveredName: WorkspaceDescriptor.ID?
    private var dragCandidateHandle: WindowHandle?
    private var dragStartPoint: CGPoint = .zero
    private var isDragging: Bool = false
    private var hoveredWindowHandle: WindowHandle?
    private var closeButtonHovered = false
    private var tabPicker: OverviewTabPicker?
    var isTabPickerOpen: Bool {
        tabPicker != nil
    }

    let layerRenderer = OverviewLayerRenderer()
    private let dragThreshold: CGFloat = 6.0

    init(
        frame: NSRect,
        displayId: CGDirectDisplayID = CGMainDisplayID(),
        palette: OverviewRenderPalette = .default
    ) {
        self.displayId = displayId
        self.palette = palette
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.addSublayer(layerRenderer.root)
    }

    required init?(coder _: NSCoder) {
        nil
    }

    func updateLayout(
        _ layout: OverviewLayout,
        state: OverviewState,
        searchQuery: String,
        isSearchTextSelected: Bool = false,
        selectedWindowHandle: WindowHandle?,
        animationsEnabled: Bool = true,
        selection: OverviewSelection? = nil,
        update: OverviewLayoutUpdate = .preserve
    ) {
        self.layout = layout
        self.searchQuery = searchQuery
        self.isSearchTextSelected = isSearchTextSelected
        self.selection = selection ?? selectedWindowHandle.map(OverviewSelection.window)
        if let tabPicker,
           !state.isOpen || state.isAnimating || layout.window(for: tabPicker.handle)?.isDisplayed != true
        {
            closeTabPicker()
        }
        if let hoveredWindowHandle,
           layout.window(for: hoveredWindowHandle)?.matchesSearch != true
        {
            self.hoveredWindowHandle = nil
            closeButtonHovered = false
        }
        switch state {
        case .closed:
            pinchPoint = nil
            cancelAnimation()
            presentationProgress = 0
        case .open:
            if layerRenderer.activeTransition != nil { cancelAnimation() }
            presentationProgress = 1
        case .opening,
             .closing:
            pinchPoint = nil
        }
        layerRenderer.updateLayout(
            layout,
            state: renderState,
            caretAnimated: !state.isAnimating && state.isOpen && animationsEnabled,
            update: update,
            animationsEnabled: animationsEnabled
        )
        needsDisplay = true
    }

    @discardableResult
    func installAnimation(_ transition: OverviewNativeTransition, completion: OverviewAnimationCompletion) -> Bool {
        if layerRenderer.root.bounds.isEmpty { updateLayer() }
        presentationProgress = transition.target
        needsDisplay = false
        guard window != nil, transition.duration > 0 else {
            cancelAnimation()
            updateLayer()
            return false
        }
        layerRenderer.installAnimation(transition, layout: layout, state: renderState, completion: completion)
        return true
    }

    func cancelAnimation() {
        layout = layerRenderer.freezingReflow(in: layout)
        layerRenderer.cancelAnimation()
    }

    func presentProgress(_ progress: Double) {
        presentationProgress = progress
        needsDisplay = true
    }

    override var wantsUpdateLayer: Bool {
        true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layerRenderer.updateContentsScale(window?.backingScaleFactor ?? 1)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        layerRenderer.updateContentsScale(window?.backingScaleFactor ?? 1)
    }

    func updatePalette(_ palette: OverviewRenderPalette) {
        self.palette = palette
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea!)
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    override var acceptsFirstResponder: Bool {
        true
    }

    override func becomeFirstResponder() -> Bool {
        true
    }

    override func mouseExited(with _: NSEvent) {
        pointer = nil
        updateHoverState(at: nil)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pointer = point
        updateHoverState(at: point)
        if moving != nil { onPlacePointed?(point) }
    }

    override func mouseDown(with event: NSEvent) {
        guard pinchPoint == nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let button = layerRenderer.notice.button(at: point) {
            onNoticeButton?(button)
            return
        }
        if !searchQuery.isEmpty, layout.searchClearFrame.contains(point) {
            onClearSearch?()
            return
        }
        if let control = layout.controls.item(at: point)?.control, moving == nil || !control.isPlace {
            onControl?(control)
            return
        }
        if moving != nil {
            onPlacePressed?(point)
            return
        }
        if let control = layerRenderer.tabControl(at: point, layout: layout) {
            pressTabControl(control, at: point)
            return
        }
        guard !layout.searchBarFrame.contains(point) else { return }
        dragStartPoint = point
        if let hit = layerRenderer.windowHit(at: point, layout: layout) {
            if hit.isCloseButton, layerRenderer.windowLayers[hit.window.handle]?.showsCloseButton == true {
                onWindowClosed?(hit.window.handle)
            } else {
                dragCandidateHandle = hit.window.handle
                isDragging = false
            }
            return
        }
        beginPan(at: point)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pointer = point
        guard let handle = dragCandidateHandle else {
            continuePan(to: point)
            return
        }
        let distance = hypot(point.x - dragStartPoint.x, point.y - dragStartPoint.y)

        if !isDragging {
            guard distance >= dragThreshold else { return }
            closeTabPicker()
            layerRenderer.cancelReflow()
            isDragging = true
            onDragBegin?(handle, dragStartPoint)
        }

        onDragUpdate?(point)
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let handle = dragCandidateHandle else {
            if endPan() { press(at: point) }
            return
        }
        let dragged = isDragging
        cancelDragState()
        if dragged {
            onDragEnd?(point)
        } else {
            onWindowSelected?(handle)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        beginPan(at: convert(event.locationInWindow, from: nil))
    }

    override func rightMouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pointer = point
        continuePan(to: point)
    }

    override func rightMouseUp(with event: NSEvent) {
        _ = endPan()
    }

    override func scrollWheel(with event: NSEvent) {
        guard pinchPoint == nil else { return }
        onScrollEvent?(OverviewScrollInput.Event(
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY,
            modifiers: event.modifierFlags,
            isPrecise: event.hasPreciseScrollingDeltas,
            location: convert(event.locationInWindow, from: nil),
            phase: event.phase,
            momentumPhase: event.momentumPhase
        ))
    }

    override func updateLayer() {
        let traceActive = OverviewFrameTrace.shared.isActive
        let start = traceActive ? CACurrentMediaTime() : 0
        layerRenderer.updatePresentation(layout, state: renderState)
        refreshHover()
        if traceActive {
            let end = CACurrentMediaTime()
            OverviewFrameTrace.shared.record(OverviewFrameTrace.Record(
                event: .layerApply,
                mediaTime: end,
                displayId: displayId,
                generation: layerRenderer.activeTransition?.generation ?? 0,
                sequence: 0,
                progress: presentationProgress,
                durationMs: (end - start) * 1000,
                waitMs: 0,
                targetLeadMs: 0,
                pendingInvalidations: 0,
                endpointScheduled: false,
                sessionCompleted: false
            ))
        }
    }
}

extension OverviewView {
    func updateDropTarget(_ target: OverviewDragTarget?) {
        guard layout.dragTarget != target else { return }
        let state = renderState
        layerRenderer.setDropTarget(target, in: &layout, state: state)
    }

    func scroll(to layout: OverviewLayout) -> OverviewScrollOutcome {
        let outcome = layerRenderer.scroll(to: layout, state: renderState)
        guard outcome != .refused else { return outcome }
        self.layout = layout
        refreshHover()
        return outcome
    }

    private func pressTabControl(_ control: OverviewTabControl, at point: CGPoint) {
        if let handle = control.steppedHandle(at: point) {
            onTabSelected?(handle)
        } else if control.frame(for: .picker).contains(point) {
            showTabPicker(control)
        }
    }

    private func press(at point: CGPoint) {
        let layoutPoint = layerRenderer.layoutPoint(at: point, layout: layout)
        let contentPoint = layout.contentPoint(at: layoutPoint)
        if layout.newWorkspaceTarget?.frame.contains(contentPoint) == true {
            onNewWorkspace?()
        } else if let name = layerRenderer.name(at: contentPoint, layout: layout) {
            onWorkspaceNamed?(name)
        } else if let section = layout.workspaceSection(at: layoutPoint) {
            onWorkspaceSelected?(section.workspaceId)
        } else {
            onDismiss?()
        }
    }

    private func beginPan(at point: CGPoint) {
        guard pinchPoint == nil else { return }
        dragStartPoint = point
        panPoint = point
        panned = false
    }

    private func continuePan(to point: CGPoint) {
        guard let previous = panPoint else { return }
        if !panned {
            guard hypot(point.x - dragStartPoint.x, point.y - dragStartPoint.y) >= dragThreshold else { return }
            panned = true
        }
        onPan?(CGVector(dx: previous.x - point.x, dy: previous.y - point.y))
        panPoint = point
    }

    private func endPan() -> Bool {
        guard panPoint != nil else { return false }
        panPoint = nil
        return !panned
    }

    func updatePreview(_ frame: OverviewPreviewFrame?, for handle: WindowHandle, animated: Bool = true) {
        layerRenderer.updatePreview(frame, for: handle, animated: animated)
    }

    func show(_ notice: OverviewNotice) {
        layerRenderer.notice.show(
            notice, layout: layout, palette: palette, contentsScale: layerRenderer.contentsScale
        )
    }

    func clearPreviews() {
        layerRenderer.clearPreviews()
    }

    func closeTabPicker() {
        tabPicker?.cancel()
        tabPicker = nil
    }

    private func cancelDragState() {
        dragCandidateHandle = nil
        isDragging = false
    }

    private func refreshHover() {
        guard let pointer, presentationProgress == 1, layerRenderer.activeTransition == nil else { return }
        updateHoverState(at: pointer)
    }

    private func updateHoverState(at point: CGPoint?) {
        let control = point.flatMap { layout.controls.item(at: $0)?.control }
        let free = control == nil ? point.flatMap { layout.searchBarFrame.contains($0) ? nil : $0 } : nil
        let hit = free.flatMap { layerRenderer.windowHit(at: $0, layout: layout) }
        let nextHoveredHandle = hit?.window.handle
        let nextCloseButtonHovered = hit?.isCloseButton ?? false
        let name = hit == nil ? free.flatMap {
            layerRenderer.name(
                at: layout.contentPoint(at: layerRenderer.layoutPoint(at: $0, layout: layout)), layout: layout
            )
        } : nil
        guard nextHoveredHandle != hoveredWindowHandle || nextCloseButtonHovered != closeButtonHovered
            || control != hoveredControl || name != hoveredName
        else { return }
        let previous = hoveredWindowHandle
        hoveredWindowHandle = nextHoveredHandle
        closeButtonHovered = nextCloseButtonHovered
        hoveredControl = control
        hoveredName = name
        layerRenderer.updateHover(from: previous, layout: layout, state: renderState)
    }

    func magnify(_ pinch: OverviewPinch) {
        guard dragCandidateHandle == nil, panPoint == nil, !isTabPickerOpen else { return }
        switch pinch {
        case let .began(point, _):
            guard bounds.contains(point) else { return }
            pinchPoint = point
            onMagnify?(pinch, point)
        case .changed:
            guard let pinchPoint else { return }
            onMagnify?(pinch, pinchPoint)
        case let .ended(released, _):
            guard let point = pinchPoint else { return }
            pinchPoint = nil
            onMagnify?(bounds.contains(released) ? pinch : .cancelled, point)
        case .cancelled:
            guard let point = pinchPoint else { return }
            pinchPoint = nil
            onMagnify?(pinch, point)
        }
    }

    private func showTabPicker(_ control: OverviewTabControl) {
        let members = layout.tabMembers(for: control.handle)
        guard members.count > 1 else { return }
        let picker = OverviewTabPicker(handle: control.handle, members: members) { [weak self] handle in
            guard let self,
                  self.layout.tabMembers(for: control.handle).contains(where: { $0.handle == handle }) else { return }
            self.onTabSelected?(handle)
        }
        tabPicker = picker
        defer { if tabPicker === picker { tabPicker = nil } }
        picker.menu.popUp(
            positioning: nil,
            at: CGPoint(x: control.frame.minX, y: control.frame.minY),
            in: self
        )
    }

    private var renderState: OverviewRenderState {
        var state = OverviewRenderState(
            searchQuery: searchQuery,
            isSearchTextSelected: isSearchTextSelected,
            selectedWindowHandle: selectedWindowHandle,
            hoveredWindowHandle: hoveredWindowHandle,
            closeButtonHovered: closeButtonHovered,
            progress: presentationProgress,
            bounds: bounds,
            palette: palette,
            selection: selection
        )
        state.hoveredControl = hoveredControl
        state.takenHandle = moving?.handle ?? takenHandle
        state.moving = moving
        state.hoveredName = hoveredName
        return state
    }
}
