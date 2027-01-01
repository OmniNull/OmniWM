// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMLayerCorners

@MainActor
class TabRailWindow: NSPanel {
    private var railView: any TabRailContentView
    private let motionPolicy: MotionPolicy
    private let appInfoCache: AppInfoCache
    let hoverCard: TabRailHoverCardWindow
    private let surfaceID: String
    private let surfaceCoordinator = SurfaceCoordinator.shared
    private var lastFrame: CGRect?
    private var windowServerPlacement: (appKitFrame: CGRect, frame: CGRect)?
    private var isOrderedOutInWindowServer = false
    private var lastOrderingWindowId: Int?
    private var visibleTileFrame = CGRect.null
    private(set) var barFrame = CGRect.zero
    private(set) var barClipOrigin = CGPoint.zero
    private var currentInfo: TabRailInfo?
    private var style: TabRailStyle = .compact
    private var animationGeometryNeedsAccessibilityRefresh = false
    private var registeredSurfaceWindowNumber: Int?
    private var accessibilityDisplayObserver: NSObjectProtocol?

    var onSelect: ((TabRailInfo, Int, WindowToken?) -> Void)?
    var ringOrderedAbove: (@MainActor (UInt32) -> UInt32?)?
    var onDrag: ((TabRailDrag) -> Void)?
    var acceptsDrags: (TabRailInfo) -> Bool = { _ in false }

    init(
        owner: TabRailOwner, workspaceId: WorkspaceDescriptor.ID, motionPolicy: MotionPolicy,
        appInfoCache: AppInfoCache = AppInfoCache(), style: TabRailStyle = .compact
    ) {
        surfaceID = Self.surfaceID(workspaceId: workspaceId, owner: owner)
        self.motionPolicy = motionPolicy
        self.appInfoCache = appInfoCache
        self.style = style
        railView = Self.makeContentView(
            for: style, frame: .zero, motionPolicy: motionPolicy, appInfoCache: appInfoCache
        )
        hoverCard = TabRailHoverCardWindow()

        omniwm_window_manager_begin_coordinator_capture()
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = false
        isOpaque = false
        backgroundColor = .clear
        level = .normal
        ignoresMouseEvents = false
        hasShadow = false
        hidesOnDeactivate = false
        collectionBehavior = [.managed, .fullScreenAuxiliary]
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        omniwm_window_manager_end_coordinator_capture()

        connect(railView)
        contentView = railView

        accessibilityDisplayObserver = NotificationCenter.default.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.railView.refreshAppearance()
                self?.hoverCard.refreshAppearance()
            }
        }
    }

    override func close() {
        dismissHover()
        if let accessibilityDisplayObserver {
            NotificationCenter.default.removeObserver(accessibilityDisplayObserver)
            self.accessibilityDisplayObserver = nil
        }
        surfaceCoordinator.unregister(id: surfaceID)
        registeredSurfaceWindowNumber = nil
        super.close()
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }

    override func sendEvent(_ event: NSEvent) {
        guard !event.isWindowServerMove else { return }
        super.sendEvent(event)
    }

    var appliedFrame: CGRect {
        guard let windowServerPlacement, windowServerPlacement.appKitFrame == frame else { return frame }
        return windowServerPlacement.frame
    }

    override func convertToScreen(_ rect: NSRect) -> NSRect {
        let origin = appliedFrame.origin
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func forwardDrag(_ event: TabRailDragGesture.Event, at location: CGPoint) {
        guard let currentInfo, let tab = event.pressedTab(in: currentInfo.tabs) else { return }
        onDrag?(TabRailDrag(
            info: currentInfo,
            visualIndex: tab.visualIndex,
            token: tab.token,
            location: location,
            pressLocation: event.pressPoint
        ))
    }

    func update(info: TabRailInfo, forceOrdering: Bool, style: TabRailStyle = .compact) {
        let placement = TabRailPlacement.placement(
            tileFrame: info.tileFrame, visibleTileFrame: info.visibleTileFrame,
            tabCount: info.tabCount, style: style, displayFrame: info.displayFrame
        )
        let frame = placement.windowFrame
        if style.edge != self.style.edge {
            replaceContentView(for: style)
        }
        let barGeometryChanged = setBarGeometry(placement, style: style)
        let placedFrame = appliedFrame
        let settledFrame = Self.appKitPlacement(of: frame)
        let needsPlacement = lastFrame != settledFrame || placedFrame != settledFrame
        if self.style != style || needsPlacement || !isOrderedIn {
            dismissHover()
        }
        self.style = style
        currentInfo = info
        visibleTileFrame = info.visibleTileFrame
        let clampedActiveVisualIndex = min(max(0, info.activeVisualIndex), max(0, info.tabCount - 1))
        guard frame.width > 1, frame.height > 1 else {
            railView.update(tabs: info.normalizedTabs, activeVisualIndex: clampedActiveVisualIndex, style: style)
            dismissHover()
            orderOutOfWindowServer()
            lastFrame = nil
            surfaceCoordinator.unregister(id: surfaceID)
            registeredSurfaceWindowNumber = nil
            return
        }

        if needsPlacement {
            if !canKeepWindowServerPlacement(at: settledFrame) || !placeInWindowServer(settledFrame) {
                setFrameReconcilingWindowServer(frame)
            }
            lastFrame = settledFrame
        }
        railView.update(tabs: info.normalizedTabs, activeVisualIndex: clampedActiveVisualIndex, style: style)

        if animationGeometryNeedsAccessibilityRefresh || placedFrame != settledFrame || barGeometryChanged {
            railView.refreshAccessibilityFrames()
        }
        animationGeometryNeedsAccessibilityRefresh = false

        let orderingWindowId = info.orderingWindowId ?? info.activeWindowId
        if TabRailOrderingPolicy.shouldReorder(
            forceOrdering: forceOrdering,
            wasOrderedIn: isOrderedIn,
            lastActiveWindowId: lastOrderingWindowId,
            activeWindowId: orderingWindowId
        ) {
            orderAbove(orderingWindowId)
        }
        syncSurfaceRegistration()
        lastOrderingWindowId = orderingWindowId
    }

    func updateAnimationGeometry(_ command: TabRailGeometryCommand) {
        guard let currentInfo, currentInfo.key == command.key else { return }
        visibleTileFrame = command.visibleTileFrame
        let placementVisibleFrame = style.edge == .top
            ? command.visibleTileFrame : Self.appKitPlacement(of: command.visibleTileFrame)
        let placement = TabRailPlacement.placement(
            tileFrame: command.tileFrame, visibleTileFrame: placementVisibleFrame,
            tabCount: currentInfo.tabCount, style: style, displayFrame: command.displayFrame
        )
        if setBarGeometry(placement, style: style) {
            animationGeometryNeedsAccessibilityRefresh = true
        }
        let frame = Self.appKitPlacement(of: placement.windowFrame)
        guard frame.width > 1, frame.height > 1 else {
            dismissHover()
            orderOutOfWindowServer()
            if registeredSurfaceWindowNumber != nil {
                surfaceCoordinator.unregister(id: surfaceID)
                registeredSurfaceWindowNumber = nil
            }
            lastFrame = nil
            return
        }
        let orderingWindowId = command.orderingWindowId ?? currentInfo.activeWindowId
        let needsOrdering = !isOrderedIn || lastOrderingWindowId != orderingWindowId
        if frame != lastFrame || frame != appliedFrame {
            dismissHover()
            animationGeometryNeedsAccessibilityRefresh = true
            if frame.size != self.frame.size || !placeInWindowServer(frame) {
                railView.performWithoutAccessibilityGeometryUpdates {
                    setFrameReconcilingWindowServer(frame)
                    railView.needsDisplay = true
                }
            }
            lastFrame = frame
        }

        guard needsOrdering else { return }
        orderAbove(orderingWindowId)
        syncSurfaceRegistration()
        lastOrderingWindowId = orderingWindowId
    }

    private func orderAbove(_ target: Int?) {
        let target = target.flatMap(UInt32.init(exactly:))
        if !isVisible || target == nil { orderFront(nil) }
        if isOrderedOutInWindowServer {
            orderInWindowServer(above: target)
            isOrderedOutInWindowServer = false
        }
        if let target { orderDirectly(above: ringOrderedAbove?(target) ?? target) }
    }

    private func orderOutOfWindowServer() {
        guard isOrderedIn else { return }
        hideInWindowServer()
        isOrderedOutInWindowServer = true
    }

    func hideInWindowServer() {
        SkyLight.shared.transactionHide(UInt32(windowNumber))
    }

    func orderInWindowServer(above target: UInt32?) {
        SkyLight.shared.orderWindow(UInt32(windowNumber), relativeTo: target ?? 0)
    }

    func orderDirectly(above target: UInt32) {
        order(.above, directlyRelativeTo: target)
    }

    private func canKeepWindowServerPlacement(at target: CGRect) -> Bool {
        windowServerPlacement?.appKitFrame == frame
            && target.size == frame.size
            && staysOnItsDisplay(at: target)
    }

    func moveInWindowServer(to target: CGRect) -> Bool {
        SkyLight.shared.transactionMove(
            UInt32(windowNumber),
            origin: ScreenCoordinateSpace.toWindowServer(rect: target).origin
        )
    }

    private func placeInWindowServer(_ target: CGRect) -> Bool {
        guard moveInWindowServer(to: target) else { return false }
        windowServerPlacement = (frame, target)
        return true
    }

    private func setFrameReconcilingWindowServer(_ target: CGRect) {
        let previousAppliedFrame = appliedFrame
        let windowServerOriginDiverged = previousAppliedFrame != frame
        setFrame(target, display: false)
        railView.frame = CGRect(origin: .zero, size: target.size)
        if windowServerOriginDiverged, !moveInWindowServer(to: Self.appKitPlacement(of: target)) {
            setFrame(previousAppliedFrame, display: false)
            setFrame(target, display: false)
            railView.frame = CGRect(origin: .zero, size: target.size)
        }
        windowServerPlacement = nil
    }

    private static func appKitPlacement(of frame: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: frame.minX.rounded(.down), y: frame.minY.rounded(.down)), size: frame.size)
    }

    private func dismissHover() {
        railView.invalidateHover()
        hoverCard.hide()
    }

    private func syncSurfaceRegistration() {
        let currentWindowNumber = windowNumber
        guard currentWindowNumber > 0 else {
            surfaceCoordinator.unregister(id: surfaceID)
            registeredSurfaceWindowNumber = nil
            return
        }
        guard registeredSurfaceWindowNumber != currentWindowNumber else { return }

        surfaceCoordinator.registerWindowNumber(
            id: surfaceID,
            windowNumber: currentWindowNumber,
            frameProvider: { [weak self] in
                self?.lastFrame
            },
            visibilityProvider: { [weak self] in
                self?.isOrderedIn == true && self?.lastFrame != nil
            },
            policy: SurfacePolicy(
                kind: .tabRail,
                hitTestPolicy: .interactive,
                capturePolicy: .excluded,
                suppressesManagedFocusRecovery: false
            )
        )
        registeredSurfaceWindowNumber = currentWindowNumber
    }

    private static func surfaceID(workspaceId: WorkspaceDescriptor.ID, owner: TabRailOwner) -> String {
        "tab-rail-\(workspaceId.uuidString)-\(owner.surfaceIdentifier)"
    }
}

extension TabRailWindow {
    var isOrderedIn: Bool {
        isVisible && !isOrderedOutInWindowServer
    }

    func isOrderedAbove(_ target: Int, at location: CGPoint?) -> Bool {
        guard currentInfo?.activeWindowId == target, lastOrderingWindowId == target, isOrderedIn else { return false }
        guard let location else { return true }
        return visibleTileFrame.contains(location) || appliedFrame.contains(location)
    }

    func restoreOrdering(coveredRing: CGWindowID?) {
        guard isOrderedIn, let target = lastOrderingWindowId.flatMap(CGWindowID.init(exactly:)) else { return }
        if let ring = ringOrderedAbove?(target), ring != coveredRing {
            orderDirectly(above: ring)
        } else {
            orderDirectly(above: target)
        }
    }

    func isLevel(with point: CGPoint, atTopOf workingFrame: CGRect) -> Bool {
        guard isOrderedIn else { return false }
        let frame = appliedFrame
        return frame.maxY > workingFrame.maxY - frame.height && point.y >= frame.minY && point.y <= workingFrame.maxY
    }

    func covers(_ point: CGPoint) -> Bool {
        isOrderedIn && appliedFrame.contains(point)
    }

    func dragTarget(at point: CGPoint) -> (token: WindowToken, visualIndex: Int)? {
        guard isOrderedIn else { return nil }
        let frame = appliedFrame
        guard frame.contains(point) else { return nil }
        return railView.dragTarget(at: CGPoint(x: point.x - frame.minX, y: point.y - frame.minY))
    }

    @discardableResult
    private func setBarGeometry(_ placement: TabRailPlacementResult, style: TabRailStyle) -> Bool {
        let previousBarFrame = barFrame
        let previousClipOrigin = barClipOrigin
        barFrame = placement.barFrame
        guard style.edge == .top else {
            barClipOrigin = .zero
            return false
        }
        let panelOrigin = Self.appKitPlacement(of: placement.windowFrame).origin
        let barOrigin = Self.appKitPlacement(of: placement.barFrame).origin
        barClipOrigin = placement.windowFrame.isEmpty ? .zero : CGPoint(
            x: panelOrigin.x - barOrigin.x,
            y: panelOrigin.y - barOrigin.y
        )
        let clipChanged = barClipOrigin != previousClipOrigin
        if clipChanged || barFrame.width != previousBarFrame.width || self.style.edge != style.edge,
           let bar = railView as? TabBarView
        {
            bar.performWithoutAccessibilityGeometryUpdates {
                bar.setBarGeometry(barWidth: barFrame.width, clipOrigin: barClipOrigin)
            }
        }
        return clipChanged || barFrame != previousBarFrame
    }

    private func connect(_ view: any TabRailContentView) {
        view.onSelect = { [weak self] visualIndex in
            guard let self, let currentInfo else { return }
            let token = currentInfo.tabs.first(where: { $0.visualIndex == visualIndex })?.token
            self.onSelect?(currentInfo, visualIndex, token)
        }
        view.onDrag = { [weak self] event, location in
            self?.forwardDrag(event, at: location)
        }
        view.acceptsDrags = { [weak self] in
            guard let self, let currentInfo else { return false }
            return acceptsDrags(currentInfo)
        }
        view.onHoverChange = { [weak self] tab, itemRect in
            self?.updateHoverCard(tab: tab, itemRect: itemRect)
        }
    }

    private static func makeContentView(
        for style: TabRailStyle, frame: CGRect, motionPolicy: MotionPolicy, appInfoCache: AppInfoCache
    ) -> any TabRailContentView {
        switch style.edge {
        case .top:
            TabBarView(frame: frame, appInfoCache: appInfoCache)
        case .left:
            TabRailView(frame: frame, motionPolicy: motionPolicy, appInfoCache: appInfoCache)
        }
    }

    private func replaceContentView(for style: TabRailStyle) {
        dismissHover()
        let view = Self.makeContentView(
            for: style, frame: CGRect(origin: .zero, size: frame.size),
            motionPolicy: motionPolicy, appInfoCache: appInfoCache
        )
        connect(view)
        railView = view
        contentView = view
    }

    private func updateHoverCard(tab: TabRailTabInfo?, itemRect: CGRect?) {
        guard let tab, let itemRect, let currentInfo, isOrderedIn else {
            hoverCard.hide()
            return
        }
        let screenFrame = screen?.visibleFrame
            ?? NSScreen.screens.first(where: { $0.frame.intersects(appliedFrame) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
        guard let screenFrame else {
            hoverCard.hide()
            return
        }
        let cardSize = TabRailMetrics.hoverCardSize
        let cardFrame = if style.edge == .top {
            TabRailHoverCardPlacement.frameBelow(
                barFrame: barFrame,
                itemRect: itemRect.offsetBy(dx: barClipOrigin.x, dy: barClipOrigin.y),
                cardSize: cardSize,
                visibleFrame: screenFrame,
                gap: TabRailMetrics.hoverCardGap
            )
        } else {
            TabRailHoverCardPlacement.frame(
                railFrame: lastFrame ?? appliedFrame,
                itemRect: itemRect,
                cardSize: cardSize,
                visibleFrame: screenFrame,
                gap: TabRailMetrics.hoverCardGap
            )
        }
        hoverCard.show(tab: tab, tabCount: currentInfo.tabCount, frame: cardFrame)
    }
}
