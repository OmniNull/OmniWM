// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
struct OverviewMapFixture {
    static let display = CGRect(x: 0, y: 0, width: 1_600, height: 1_000)
    static let portraitDisplay = CGRect(x: 0, y: 0, width: 1_000, height: 1_600)

    let screen: CGRect
    let orientation: Monitor.Orientation
    var working: CGRect
    var monitorId: Monitor.ID? = Monitor.ID(displayId: 99)
    private(set) var items: [OverviewWorkspaceLayoutItem] = []
    private(set) var handles: [WorkspaceDescriptor.ID: [WindowHandle]] = [:]
    private(set) var snapshots: [WorkspaceDescriptor.ID: NiriOverviewWorkspaceSnapshot] = [:]
    var windows: [WindowHandle: OverviewWindowLayoutData] = [:]
    var groups: [WorkspaceDescriptor.ID: [OverviewDwindleGroup]] = [:]
    private var lastWindowId = 0

    init(screen: CGRect = Self.display, orientation: Monitor.Orientation = .horizontal) {
        self.screen = screen
        self.orientation = orientation
        working = screen
    }

    var allHandles: [WindowHandle] {
        items.flatMap { handles[$0.id] ?? [] }
    }

    @discardableResult
    mutating func addEmpty(_ name: String = "") -> WorkspaceDescriptor.ID {
        let id = WorkspaceDescriptor.ID()
        items.append(OverviewWorkspaceLayoutItem(
            id: id, number: "\(items.count + 1)", name: name, isActive: items.isEmpty, tint: items.count,
            workingFrame: working
        ))
        handles[id] = []
        return id
    }

    mutating func retitle(_ handle: WindowHandle, to title: String) {
        guard let window = windows[handle] else { return }
        windows[handle] = OverviewWindowLayoutData(
            token: window.token, workspaceId: window.workspaceId, title: title, appName: window.appName,
            appIcon: window.appIcon, frame: window.frame, isNativeFullscreen: window.isNativeFullscreen,
            floatingPreviewFrame: window.floatingPreviewFrame, isFloating: window.isFloating
        )
    }

    @discardableResult
    mutating func addNiri(
        _ name: String = "",
        shares: [CGFloat],
        rows: [Int] = [],
        scrolledBy scrolled: CGFloat = 0,
        tabbed: Bool = false
    ) -> WorkspaceDescriptor.ID {
        let id = addEmpty(name)
        let axis = OverviewAxis(orientation)
        var start = axis.minimum(working) - scrolled * axis.span(working)
        var columns: [NiriOverviewColumnSnapshot] = []
        for (index, share) in shares.enumerated() {
            let frame = axis.frame(start: start, span: share * axis.span(working), across: working)
            start = axis.maximum(frame)
            let count = rows.indices.contains(index) ? rows[index] : 1
            let tiles = (0 ..< count).map { row in tile(row, of: count, in: frame, stacked: tabbed, workspace: id) }
            columns.append(NiriOverviewColumnSnapshot(
                index: index, widthWeight: share, preferredWidth: axis.span(frame), tiles: tiles,
                stripFrame: frame, isTabbed: tabbed && count > 1, activeToken: tiles.first?.token
            ))
        }
        snapshots[id] = NiriOverviewWorkspaceSnapshot(
            workspaceId: id, columns: columns,
            strip: NiriOverviewStripGeometry(workingFrame: working, secondaryGap: 0, orientation: orientation)
        )
        return id
    }

    @discardableResult
    mutating func addDwindle(_ name: String = "", tiles: [CGRect]) -> WorkspaceDescriptor.ID {
        let id = addEmpty(name)
        for tile in tiles {
            addWindow(to: id, frame: CGRect(
                x: working.minX + tile.minX * working.width, y: working.minY + tile.minY * working.height,
                width: tile.width * working.width, height: tile.height * working.height
            ))
        }
        return id
    }

    @discardableResult
    mutating func addWindow(
        to workspace: WorkspaceDescriptor.ID,
        frame: CGRect,
        title: String? = nil,
        floating: CGRect? = nil
    ) -> WindowHandle {
        lastWindowId += 1
        let handle = WindowHandle(id: WindowToken(pid: 7, windowId: lastWindowId))
        var data = OverviewWindowLayoutData(
            token: handle.id, workspaceId: workspace, title: title ?? "Window \(lastWindowId)", appName: "App",
            appIcon: nil, frame: frame
        )
        data.floatingPreviewFrame = floating
        windows[handle] = data
        handles[workspace, default: []].append(handle)
        return handle
    }

    private mutating func tile(
        _ row: Int, of count: Int, in column: CGRect, stacked: Bool, workspace: WorkspaceDescriptor.ID
    ) -> NiriOverviewTileSnapshot {
        let across = OverviewAxis(orientation == .horizontal ? .vertical : .horizontal)
        let share = across.span(column) / CGFloat(stacked ? 1 : count)
        let offset = stacked ? 0 : CGFloat(row) * share
        let frame = orientation == .horizontal
            ? across.frame(start: column.maxY - offset - share, span: share, across: column)
            : across.frame(start: column.minX + offset, span: share, across: column)
        let handle = addWindow(to: workspace, frame: frame)
        return NiriOverviewTileSnapshot(token: handle.id, preferredHeight: share, stripFrame: frame)
    }

    func layout(
        zoom: CGFloat = 1,
        query: String = "",
        topInset: CGFloat = 0,
        lines: OverviewLineMemory = OverviewLineMemory()
    ) -> OverviewLayout {
        OverviewLayoutCalculator(screenFrame: screen, zoom: zoom, topSafeAreaInset: topInset).calculateLayout(
            workspaces: items, windows: windows, niriSnapshotsByWorkspace: snapshots, dwindleGroupsByWorkspace: groups,
            searchQuery: query, monitorId: monitorId, lines: lines
        )
    }
}

extension OverviewMapFixture {
    static func renderState(
        for layout: OverviewLayout,
        query: String = "",
        selected: WindowHandle? = nil,
        hovered: WindowHandle? = nil,
        palette: OverviewRenderPalette = .default
    ) -> OverviewRenderState {
        OverviewRenderState(
            searchQuery: query, selectedWindowHandle: selected, hoveredWindowHandle: hovered,
            closeButtonHovered: false, progress: 1, bounds: layout.viewportFrame, palette: palette
        )
    }

    static func renderer(
        _ layout: OverviewLayout,
        state: OverviewRenderState? = nil
    ) -> OverviewLayerRenderer {
        let renderer = OverviewLayerRenderer()
        let state = state ?? renderState(for: layout)
        renderer.updateLayout(layout, state: state, caretAnimated: false, update: .immediate)
        renderer.updatePresentation(layout, state: state)
        return renderer
    }

    static func view(_ layout: OverviewLayout) -> (view: OverviewView, panel: NSPanel) {
        let view = OverviewView(frame: layout.viewportFrame)
        let panel = NSPanel(
            contentRect: layout.viewportFrame, styleMask: [.borderless], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        view.updateLayout(layout, state: .open, searchQuery: "", selectedWindowHandle: nil)
        view.updateLayer()
        return (view, panel)
    }

    static func mouse(
        _ type: NSEvent.EventType,
        at point: CGPoint,
        in panel: NSPanel,
        modifiers: NSEvent.ModifierFlags = []
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: modifiers, timestamp: 1, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    static func layers(in root: CALayer) -> [CALayer] {
        (root.sublayers ?? []).flatMap { [$0] + layers(in: $0) }
    }

    static func texts(in root: CALayer) -> [String] {
        layers(in: root).compactMap { layer in
            guard !isHidden(layer), let string = (layer as? CATextLayer)?.string else { return nil }
            let text = (string as? NSAttributedString)?.string ?? string as? String
            return text?.isEmpty == false ? text : nil
        }
    }

    static func isHidden(_ layer: CALayer) -> Bool {
        sequence(first: layer, next: \.superlayer).contains { $0.isHidden || $0.opacity == 0 }
    }
}
