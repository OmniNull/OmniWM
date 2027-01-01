// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class OverviewDropResolutionTests: XCTestCase {
    private let workspaceId = WorkspaceDescriptor.ID()
    private let sourceWorkspaceId = WorkspaceDescriptor.ID()
    private let handle = WindowHandle(id: WindowToken(pid: 492_100, windowId: 71))
    private let monitor = Monitor(
        id: .init(displayId: 92_100), displayId: 92_100,
        frame: CGRect(x: -1600, y: -300, width: 1600, height: 1000),
        visibleFrame: CGRect(x: -1580, y: -280, width: 1560, height: 960),
        hasNotch: false, name: "Portrait ASUS"
    )

    func testFloatingPlacementUsesDesktopProjectionAtEveryZoomAndStackOffset() throws {
        for zoom: CGFloat in [1, 2, 4] {
            var layout = makeLayout(zoom: zoom)
            layout.scrollOffset = CGPoint(x: 30, y: -45)
            let section = try XCTUnwrap(layout.workspaceSections.first)
            let size = CGSize(width: 500, height: 320)
            let desktopCenter = CGPoint(x: 870, y: 510)
            let point = CGPoint(
                x: section.visibleFrame.minX + desktopCenter.x * section.contentScale - layout.scrollOffset.x,
                y: section.visibleFrame.minY + desktopCenter.y * section.contentScale - layout.scrollOffset.y
            )
            let result = layout.resolveDrop(
                at: point, draggedHandle: handle, sourceWorkspaceId: sourceWorkspaceId,
                floatingSize: size, monitor: monitor
            )
            guard case let .floatingPlacement(destination, frame, preview) = result.target else {
                return XCTFail("Expected floating placement at zoom \(zoom)")
            }
            XCTAssertEqual(destination, .workspace(workspaceId))
            let rounding = CGFloat.rounding(operations: 16, at: monitor.frame.width * zoom)
            XCTAssertEqual(frame.size, size)
            XCTAssertEqual(frame.midX, monitor.frame.minX + desktopCenter.x, accuracy: rounding)
            XCTAssertEqual(frame.midY, monitor.frame.minY + desktopCenter.y, accuracy: rounding)
            XCTAssertEqual(preview.width, size.width * section.contentScale, accuracy: rounding)
            XCTAssertEqual(preview.midX, layout.contentPoint(at: point).x, accuracy: rounding)
            XCTAssertEqual(preview.midY, layout.contentPoint(at: point).y, accuracy: rounding)
            XCTAssertEqual(result.label, "Place floating window")
        }
    }

    func testFloatingDropIgnoresTiledInsertion() throws {
        var layout = makeLayout()
        var sections = layout.workspaceSections
        let frame = sections[0].visibleFrame
        var window = makeWindow(frame: frame)
        window.isTiled = true
        sections[0].windows = [window]
        layout.replaceWorkspaceSections(sections)
        layout.niriColumnDropZonesByWorkspace[workspaceId] = [
            OverviewColumnDropZone(workspaceId: workspaceId, insertIndex: 0, frame: frame, line: frame.minX)
        ]
        layout.niriColumnsByWorkspace[workspaceId] = [
            OverviewNiriColumn(workspaceId: workspaceId, columnIndex: 0, frame: frame, windowHandles: [handle])
        ]
        let point = frame.center
        let before = layout.resolveDrop(
            at: point, draggedHandle: handle, sourceWorkspaceId: workspaceId,
            floatingSize: CGSize(width: 400, height: 300), monitor: monitor
        )
        guard case .floatingPlacement = before.target else { return XCTFail("Floating drop became insertion") }
    }

    func testOversizedFloatingWindowPreservesSizeAndClipsOnlyPreview() throws {
        let layout = makeLayout()
        let section = try XCTUnwrap(layout.workspaceSections.first)
        let size = CGSize(width: 2000, height: 1400)
        let result = layout.resolveDrop(
            at: section.visibleFrame.center, draggedHandle: handle, sourceWorkspaceId: sourceWorkspaceId,
            floatingSize: size, monitor: monitor
        )
        guard case let .floatingPlacement(_, frame, preview) = result.target else {
            return XCTFail("Expected floating placement")
        }
        XCTAssertEqual(frame.size, size)
        XCTAssertEqual(frame.origin, monitor.visibleFrame.origin)
        XCTAssertTrue(section.visibleFrame.contains(preview))
    }

    func testANewWorkspaceContainsTheFloatingPreviewEvenInATallTile() throws {
        var fixture = OverviewMapFixture(screen: CGRect(origin: .zero, size: monitor.frame.size))
        fixture.addNiri(shares: [1])
        let layout = fixture.layout()
        let target = try XCTUnwrap(layout.newWorkspaceTarget)
        let size = CGSize(width: monitor.frame.width / 2, height: monitor.frame.height / 2)
        let drop = layout.resolveFloatingDrop(at: target.frame.center, size: size, monitor: monitor)
        guard case let .floatingPlacement(_, _, preview) = drop else { return XCTFail("Missing preview") }
        XCTAssertTrue(target.frame.contains(preview), "\(preview) outside \(target.frame)")
    }

    func testNewWorkspaceFloatingDropUsesItsDesktopProjection() throws {
        let layout = makeLayout()
        let target = try XCTUnwrap(layout.newWorkspaceTarget)
        let result = layout.resolveDrop(
            at: target.frame.center, draggedHandle: handle,
            sourceWorkspaceId: sourceWorkspaceId, floatingSize: CGSize(width: 500, height: 300), monitor: monitor
        )
        guard case let .floatingPlacement(destination, frame, _) = result.target else {
            return XCTFail("Expected creation and floating placement")
        }
        XCTAssertEqual(destination, .newWorkspace(monitor.id))
        let rounding = CGFloat.rounding(operations: 16, at: abs(monitor.frame.minX) + monitor.frame.width)
        XCTAssertEqual(frame.midX, monitor.frame.midX, accuracy: rounding)
        XCTAssertEqual(frame.midY, monitor.frame.midY, accuracy: rounding)
        XCTAssertEqual(result.label, "To a new workspace")
    }

    func testInvalidAreasAndNoOpMoveHaveExplicitFeedback() throws {
        let layout = makeLayout()
        let section = try XCTUnwrap(layout.workspaceSections.first)
        let points = [CGPoint(x: 2, y: 999), CGPoint(x: -10, y: 200)]
        for point in points {
            XCTAssertEqual(layout.resolveDrop(
                at: point, draggedHandle: handle, sourceWorkspaceId: sourceWorkspaceId,
                floatingSize: CGSize(width: 500, height: 300), monitor: monitor
            ), .invalid)
        }
        XCTAssertEqual(layout.resolveDrop(
            at: section.visibleFrame.center, draggedHandle: handle, sourceWorkspaceId: workspaceId,
            floatingSize: nil, monitor: monitor
        ), .invalid)
    }

    func testOverviewPlacementNamesEmptyAndNewWorkspaceTargets() throws {
        let layout = OverviewLayoutCalculator(screenFrame: CGRect(origin: .zero, size: monitor.frame.size))
            .calculateLayout(
                workspaces: [.init(id: workspaceId, number: "5", name: "", isActive: false)],
                windows: [:], searchQuery: "", monitorId: monitor.id
            )
        let places = OverviewPlacements(layout: layout, draggedHandle: handle, sourceWorkspaceId: sourceWorkspaceId)
        let empty = try XCTUnwrap(places[.workspaceMove(workspaceId: workspaceId)])
        let new = try XCTUnwrap(places[.newWorkspace(monitorId: monitor.id)])
        XCTAssertEqual(empty.label, "To 5")
        XCTAssertEqual(empty.frame, layout.workspaceSections.first?.sectionFrame)
        XCTAssertEqual(new.label, "To a new workspace")
        XCTAssertEqual(new.frame, layout.newWorkspaceTarget?.frame)
    }

    private func makeLayout(zoom: CGFloat = 1) -> OverviewLayout {
        OverviewLayoutCalculator(screenFrame: CGRect(origin: .zero, size: monitor.frame.size), zoom: zoom)
            .calculateLayout(
                workspaces: [.init(id: workspaceId, name: "Design", isActive: true)],
                windows: [:], searchQuery: "", monitorId: monitor.id
            )
    }

    private func makeWindow(frame: CGRect) -> OverviewWindowItem {
        OverviewWindowItem(
            handle: handle, windowId: handle.id.windowId, workspaceId: workspaceId,
            title: "Window", appName: "App", appIcon: nil, originalFrame: frame,
            overviewFrame: frame, matchesSearch: true
        )
    }
}

extension OverviewLayout {
    @MainActor
    func resolveDrop(
        at point: CGPoint,
        draggedHandle: WindowHandle,
        sourceWorkspaceId: WorkspaceDescriptor.ID,
        floatingSize: CGSize?,
        monitor: Monitor
    ) -> OverviewDropResolution {
        if let floatingSize {
            return OverviewPlacements().resolution(for: resolveFloatingDrop(
                at: point,
                size: floatingSize,
                monitor: monitor
            ))
        }
        let placements = OverviewPlacements(
            layout: self,
            draggedHandle: draggedHandle,
            sourceWorkspaceId: sourceWorkspaceId
        )
        return placements.resolution(for: resolveTiledDrop(
            at: point,
            draggedHandle: draggedHandle,
            placements: placements
        ))
    }
}
