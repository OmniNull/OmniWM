// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import QuartzCore
import XCTest

final class NiriTopTabBarLayoutTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
    private let bar = TabBarMetrics.reservedHeight
    private let gap: CGFloat = 16
    private let overviewGap: CGFloat = 12
    private let minimumSpan: CGFloat = 400
    private let maximumSpan: CGFloat = 600
    private let startSpan: CGFloat = 410

    private struct Fixture {
        let engine: NiriLayoutEngine
        let workspace: WorkspaceDescriptor.ID
        let column: NiriContainer
        let windows: [NiriWindow]
    }

    func testNiriTopInsetBothOrientations() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            let compact = makeTabbedColumn(orientation: orientation)
            compact.engine.updateTabIndicator(width: 0, edge: .left, motion: .disabled)
            let top = makeTabbedColumn(orientation: orientation)
            top.engine.updateTabIndicator(width: bar, edge: .top, motion: .disabled)
            let compactFrame = try activeFrame(compact, orientation: orientation, gap: gap)
            let topFrame = try activeFrame(top, orientation: orientation, gap: gap)
            let columnFrame = try XCTUnwrap(top.column.frame)

            XCTAssertEqual(columnFrame, compact.column.frame)
            XCTAssertEqual(topFrame.minX, compactFrame.minX)
            XCTAssertEqual(topFrame.width, compactFrame.width)
            XCTAssertEqual(topFrame.minY, compactFrame.minY)
            XCTAssertEqual(compactFrame.maxY - topFrame.maxY, bar)
            XCTAssertEqual(compactFrame.height - topFrame.height, bar)
            if orientation == .horizontal {
                XCTAssertEqual(topFrame.minX, columnFrame.minX)
                XCTAssertEqual(topFrame.width, columnFrame.width)
            } else {
                XCTAssertEqual(topFrame.maxY, columnFrame.maxY - bar)
            }

            for fixture in [compact, top] {
                fixture.engine.setProjectionExclusions([fixture.windows[0].token], in: fixture.workspace)
            }
            let compactSingleton = try activeFrame(compact, orientation: orientation, gap: gap)
            XCTAssertEqual(try activeFrame(top, orientation: orientation, gap: gap), compactSingleton)
        }
    }

    func testClosingOrHidingTheSecondTabDropsTheReserveBeforeResizing() throws {
        for fits in [false, true] {
            try checkLastVisibleTab(fitsVisibleContainerCount: fits, removal: .close)
            try checkLastVisibleTab(fitsVisibleContainerCount: fits, removal: .batch)
            try checkLastVisibleTab(fitsVisibleContainerCount: fits, removal: .hide)
        }
    }

    private enum Removal {
        case close, batch, hide
    }

    private func checkLastVisibleTab(fitsVisibleContainerCount: Bool, removal: Removal) throws {
        let fixture = minimumHeightColumn(count: 2, fitsVisibleContainerCount: fitsVisibleContainerCount)
        let engine = fixture.engine
        engine.updateTabIndicator(width: bar, edge: .top, motion: .disabled)
        XCTAssertEqual(fixture.column.cachedHeight, minimumSpan + bar)

        let second = fixture.windows[1].token
        var state = ViewportState(selectedNodeId: fixture.windows[0].id)
        let context = portraitContext(fixture)
        switch removal {
        case .close:
            engine.removeWindow(token: second, in: fixture.workspace)
        case .batch:
            let result = engine.removeWindows(
                [second], context: context, state: &state,
                selectedNodeId: fixture.windows[0].id, removedNodeIds: []
            )
            XCTAssertEqual(result.removedTokens, [second])
        case .hide:
            engine.setProjectionExclusions([second], in: fixture.workspace)
        }
        let scenario = "\(removal), fit \(fitsVisibleContainerCount)"
        XCTAssertEqual(try activeFrame(fixture, orientation: .vertical, gap: 0).height, minimumSpan, scenario)
        XCTAssertEqual(fixture.column.cachedHeight, minimumSpan, scenario)
        engine.setWindowPrimarySpan(
            fixture.windows[0], change: .adjustFixed(startSpan - minimumSpan), context: context, state: &state
        )
        XCTAssertEqual(fixture.column.cachedHeight, startSpan, scenario)
        if removal == .hide {
            engine.setProjectionExclusions([], in: fixture.workspace)
            XCTAssertEqual(try activeFrame(fixture, orientation: .vertical, gap: 0).height, minimumSpan, scenario)
            XCTAssertEqual(fixture.column.cachedHeight, minimumSpan + bar, scenario)
        }
    }

    func testAddingASecondTabRestoresTheHeightReserve() throws {
        let fixture = minimumHeightColumn(count: 1, fitsVisibleContainerCount: false)
        let engine = fixture.engine
        engine.updateTabIndicator(width: bar, edge: .top, motion: .disabled)
        XCTAssertEqual(try activeFrame(fixture, orientation: .vertical, gap: 0).height, minimumSpan)
        XCTAssertEqual(fixture.column.cachedHeight, minimumSpan)

        let second = engine.addWindow(
            token: WindowToken(pid: 2, windowId: 2), to: fixture.workspace, afterSelection: nil
        )
        var state = ViewportState(selectedNodeId: fixture.windows[0].id)
        XCTAssertTrue(engine.consumeWindow(
            second, into: fixture.column, enteringFrom: .right, context: portraitContext(fixture), state: &state
        ))
        XCTAssertEqual(try activeFrame(fixture, orientation: .vertical, gap: 0).height, minimumSpan)
        XCTAssertEqual(fixture.column.cachedHeight, minimumSpan + bar)
    }

    func testHiddenTopBarDoesNotInflateTheHeightUsedByTheNextResize() {
        for count in [1, 2] {
            let fixture = minimumHeightColumn(count: count)
            let engine = fixture.engine
            let column = fixture.column
            column.displayMode = .normal
            engine.setProjectionExclusions(Set(fixture.windows.dropFirst().map(\.token)), in: fixture.workspace)
            engine.updateTabIndicator(width: bar, edge: .top, motion: .disabled)
            XCTAssertTrue(engine.setColumnDisplay(
                .tabbed, for: column, in: fixture.workspace, motion: .disabled, orientation: .vertical
            ))
            XCTAssertEqual(column.cachedHeight, minimumSpan)

            var state = ViewportState(selectedNodeId: fixture.windows[0].id)
            engine.setContainerPrimarySpan(
                column, change: .adjustFixed(startSpan - minimumSpan), context: portraitContext(fixture), state: &state
            )
            XCTAssertEqual(column.cachedHeight, startSpan)
        }
    }

    private func minimumHeightColumn(count: Int, fitsVisibleContainerCount: Bool = true) -> Fixture {
        let fixture = makeTabbedColumn(
            orientation: .vertical, count: count, fitsVisibleContainerCount: fitsVisibleContainerCount
        )
        fixture.column.height = .fixed(minimumSpan)
        fixture.column.cachedHeight = minimumSpan
        fixture.windows[0].constraints = WindowSizeConstraints(
            minSize: CGSize(width: 1, height: minimumSpan), maxSize: .zero, isFixed: false
        )
        return fixture
    }

    private func portraitContext(_ fixture: Fixture) -> NiriInteractionContext {
        NiriInteractionContext(
            workspaceId: fixture.workspace, motion: .disabled, workingFrame: screen, gaps: 0, orientation: .vertical
        )
    }

    func testNiriTopInsetIsPartOfPortraitHeightBounds() throws {
        let fixture = makeTabbedColumn(orientation: .vertical)
        let engine = fixture.engine
        let column = fixture.column
        fixture.windows[0].constraints = WindowSizeConstraints(
            minSize: CGSize(width: 1, height: minimumSpan),
            maxSize: CGSize(width: 0, height: maximumSpan),
            isFixed: false
        )
        column.cachedHeight = startSpan
        engine.updateTabIndicator(width: bar, edge: .left, motion: .disabled)
        XCTAssertEqual(engine.tabHeightInset(for: column), 0)
        XCTAssertEqual(column.cachedHeight, startSpan)

        engine.updateTabIndicator(width: bar, edge: .top, motion: .disabled)

        XCTAssertEqual(engine.tabContentInset(for: column), 0)
        XCTAssertEqual(engine.tabHeightInset(for: column), bar)
        XCTAssertEqual(engine.tabPrimaryInset(for: column, orientation: .vertical), bar)
        XCTAssertEqual(engine.tabPrimaryInset(for: column, orientation: .horizontal), 0)
        let bounds = column.heightBounds(contentInset: engine.tabHeightInset(for: column))
        XCTAssertEqual(bounds.min, minimumSpan + bar)
        XCTAssertEqual(bounds.max, maximumSpan + bar)
        XCTAssertEqual(column.cachedHeight, minimumSpan + bar)
        let frame = try activeFrame(fixture, orientation: .vertical, gap: 0)
        let columnFrame = try XCTUnwrap(column.frame)
        XCTAssertEqual(frame.height, columnFrame.height - bar)
        XCTAssertGreaterThanOrEqual(columnFrame.height, minimumSpan + bar)
        XCTAssertLessThanOrEqual(columnFrame.height, maximumSpan + bar)
    }

    func testNiriShrinkingWindowStaysBelowTheTopBar() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for maximumHeight in [0, screen.height / 3] {
                for initialGap in [0, gap] {
                    let fixture = makeTabbedColumn(orientation: orientation)
                    let before = try activeFrame(fixture, orientation: orientation, gap: initialGap)
                    fixture.windows[0].constraints = WindowSizeConstraints(
                        minSize: CGSize(width: 1, height: 1),
                        maxSize: CGSize(width: 0, height: maximumHeight), isFixed: false
                    )
                    fixture.engine.updateTabIndicator(width: bar, edge: .top, motion: .disabled)
                    let after = try activeFrame(fixture, orientation: orientation, gap: gap)
                    XCTAssertGreaterThanOrEqual(before.height - after.height, bar)
                    let active = try XCTUnwrap(fixture.engine.projectedActiveWindow(
                        in: fixture.column, workspaceId: fixture.workspace
                    ))
                    XCTAssertTrue(fixture.engine.animateFilledSizeChanges(
                        in: fixture.workspace, oldFrames: [active.token: before], newFrames: [active.token: after],
                        motion: .enabled, orientation: orientation
                    ))
                    let spring = try XCTUnwrap(active.heightAnimation).animation
                    XCTAssertGreaterThan(spring.duration, 0)
                    for time in frameTimes(fixture, start: spring.startTime, duration: spring.duration) {
                        let frame = try activeFrame(fixture, orientation: orientation, gap: gap, at: time)
                        let column = try XCTUnwrap(fixture.column.frame)
                        let label = "\(orientation) \(maximumHeight) gap \(initialGap) at \(time)"
                        XCTAssertLessThanOrEqual(frame.maxY, after.maxY, label)
                        XCTAssertGreaterThanOrEqual(frame.minY, column.minY, label)
                        XCTAssertGreaterThanOrEqual(frame.minY, after.minY, label)
                        XCTAssertGreaterThanOrEqual(frame.height, after.height, label)
                    }
                }
            }
        }
    }

    func testNiriTransferredWindowStaysBelowTheTopBar() throws {
        for minimumHeight in [CGFloat(1), screen.height - gap] {
            let fixture = makeTabbedColumn(orientation: .horizontal)
            fixture.windows[0].constraints = WindowSizeConstraints(
                minSize: CGSize(width: 1, height: minimumHeight), maxSize: .zero, isFixed: false
            )
            fixture.engine.updateTabIndicator(width: 0, edge: .top, motion: .disabled)
            let before = try activeFrame(fixture, orientation: .horizontal, gap: 0)
            fixture.engine.updateTabIndicator(width: bar, edge: .top, motion: .disabled)
            let active = try XCTUnwrap(fixture.engine.projectedActiveWindow(
                in: fixture.column, workspaceId: fixture.workspace
            ))
            XCTAssertEqual(active.renderedFrame, before)
            let timing = SpringAnimation.UnitDecay(startTime: CACurrentMediaTime(), config: .niriWindowMovement)
            active.beginTransferResize(timing: timing, curve: 0, orientation: .horizontal, crossing: nil)
            XCTAssertNotNil(active.transferResize)
            XCTAssertGreaterThan(timing.duration, 0)
            let after = try activeFrame(fixture, orientation: .horizontal, gap: gap, at: .infinity)
            XCTAssertGreaterThan(before.maxY, after.maxY)
            for time in frameTimes(fixture, start: timing.startTime, duration: timing.duration) {
                let frame = try activeFrame(fixture, orientation: .horizontal, gap: gap, at: time)
                let column = try XCTUnwrap(fixture.column.frame)
                let label = "\(minimumHeight) \(time)"
                XCTAssertLessThanOrEqual(frame.maxY, after.maxY, label)
                XCTAssertGreaterThanOrEqual(frame.minY, min(column.minY, after.minY), label)
            }
        }
    }

    func testNiriPositionSwitchRetargetsRunningAnimations() throws {
        let fixture = makeTabbedColumn(orientation: .horizontal)
        let engine = fixture.engine
        let column = fixture.column
        fixture.windows[0].constraints = WindowSizeConstraints(
            minSize: CGSize(width: minimumSpan, height: minimumSpan),
            maxSize: CGSize(width: maximumSpan, height: maximumSpan),
            isFixed: false
        )
        engine.updateTabIndicator(width: bar, edge: .left, motion: .disabled)
        column.cachedWidth = startSpan
        column.animateWidthTo(newWidth: startSpan, clock: nil, config: .niriWindowMovement, animated: true)
        column.cachedHeight = startSpan
        column.animateHeightTo(newHeight: startSpan, clock: nil, config: .niriWindowMovement, animated: true)

        for edge in [TabRailPosition.top, .left, .top] {
            engine.updateTabIndicator(width: bar, edge: edge, motion: .enabled)
            let widthBounds = column.widthBounds(contentInset: engine.tabContentInset(for: column))
            let heightBounds = column.heightBounds(contentInset: engine.tabHeightInset(for: column))
            let targetWidth = try XCTUnwrap(column.targetWidth)
            let targetHeight = try XCTUnwrap(column.targetHeight)
            XCTAssertGreaterThanOrEqual(targetWidth, widthBounds.min)
            XCTAssertLessThanOrEqual(targetWidth, try XCTUnwrap(widthBounds.max))
            XCTAssertGreaterThanOrEqual(targetHeight, heightBounds.min)
            XCTAssertLessThanOrEqual(targetHeight, try XCTUnwrap(heightBounds.max))
            XCTAssertEqual(column.widthAnimation?.target, targetWidth)
            XCTAssertEqual(column.heightAnimation?.target, targetHeight)
        }
        XCTAssertEqual(column.targetWidth, minimumSpan + bar)
        XCTAssertEqual(column.targetHeight, minimumSpan + bar)
    }

    func testNiriTopBarLeavesAPlainNeighbourColumnUnchanged() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            var plainFrames: [CGRect] = []
            for edge in [TabRailPosition.left, .top] {
                let fixture = makeTabbedColumn(orientation: orientation)
                let plain = fixture.engine.addWindow(
                    token: WindowToken(pid: 99, windowId: 99), to: fixture.workspace,
                    afterSelection: fixture.windows[0].id
                )
                let plainColumn = try XCTUnwrap(fixture.engine.findColumn(containing: plain, in: fixture.workspace))
                XCTAssertFalse(plainColumn === fixture.column)
                XCTAssertFalse(plainColumn.isTabbed)
                fixture.engine.updateTabIndicator(width: bar, edge: edge, motion: .disabled)
                let frames = fixture.engine.calculateLayout(
                    state: ViewportState(selectedNodeId: fixture.windows[0].id),
                    workspaceId: fixture.workspace,
                    monitorFrame: screen,
                    gaps: (horizontal: gap, vertical: gap),
                    orientation: orientation
                )
                plainFrames.append(try XCTUnwrap(frames[plain.token], "\(orientation) \(edge)"))
            }
            XCTAssertEqual(plainFrames[0], plainFrames[1], "\(orientation)")
        }
    }

    func testNiriTopInsetLeavesFullscreenAndMaximizedUnchanged() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for mode in [SizingMode.maximized, .fullscreen] {
                var frames: [CGRect] = []
                for edge in [TabRailPosition.left, .top] {
                    let fixture = makeTabbedColumn(orientation: orientation)
                    fixture.engine.updateTabIndicator(width: bar, edge: edge, motion: .disabled)
                    let active = try XCTUnwrap(fixture.engine.projectedActiveWindow(
                        in: fixture.column, workspaceId: fixture.workspace
                    ))
                    active.sizingMode = mode
                    frames.append(try activeFrame(fixture, orientation: orientation, gap: gap))
                }
                XCTAssertEqual(frames[0], frames[1], "\(orientation) \(mode)")
            }
        }
    }

    func testNiriOverviewAndProjectionMatchTopLayout() throws {
        let frame = CGRect(x: 1370, y: -180, width: 1280, height: 920)
        let area = WorkingAreaContext(
            workingFrame: frame.insetBy(dx: 28, dy: 36), borderSafeFillFrame: frame.insetBy(dx: 4, dy: 6),
            fullscreenLayoutFrame: frame, viewFrame: frame, scale: 2
        )
        let tallHeight = area.workingFrame.height - bar
        let cases: [(Monitor.Orientation, CGFloat?)] = [(.horizontal, nil), (.vertical, nil), (.horizontal, tallHeight)]
        for (orientation, minimumHeight) in cases {
            let fixture = makeTabbedColumn(orientation: orientation, count: 2, workingFrame: area.workingFrame)
            if let minimumHeight {
                for window in fixture.windows {
                    window.constraints = WindowSizeConstraints(
                        minSize: CGSize(width: 1, height: minimumHeight), maxSize: .zero, isFixed: false
                    )
                }
            }
            fixture.column.invalidateCachedPrimarySpans()
            fixture.engine.updateTabIndicator(width: bar, edge: .top, motion: .disabled)
            XCTAssertEqual(
                fixture.engine.projectedTilesOrigin(displayMode: .tabbed, visibleWindowCount: 2),
                .zero
            )
            let state = ViewportState(selectedNodeId: fixture.windows[0].id)
            _ = fixture.engine.calculateLayoutWithVisibility(
                state: state, workspaceId: fixture.workspace, monitorFrame: area.workingFrame,
                gaps: (horizontal: overviewGap, vertical: overviewGap), workingArea: area, orientation: orientation,
                isSettled: true
            )
            let snapshot = try XCTUnwrap(fixture.engine.overviewSnapshot(
                for: fixture.workspace, state: state,
                geometry: NiriLayoutGeometry(
                    workingArea: area, gaps: LayoutGaps(horizontal: overviewGap, vertical: overviewGap),
                    orientation: orientation
                )
            ))
            let columnFrame = try XCTUnwrap(fixture.column.frame)
            let offset = orientation == .horizontal
                ? columnFrame.minX - area.workingFrame.minX
                : columnFrame.minY - area.workingFrame.minY
            let tabbed = try XCTUnwrap(snapshot.columns.first)
            XCTAssertTrue(tabbed.isTabbed)
            for tile in tabbed.tiles {
                let window = try XCTUnwrap(fixture.engine.findNode(for: tile.token, in: fixture.workspace))
                let canonical = try XCTUnwrap(window.frame)
                if let minimumHeight { XCTAssertEqual(canonical.height, minimumHeight) }
                XCTAssertEqual(canonical.maxY, columnFrame.maxY - bar - (orientation == .horizontal ? overviewGap : 0))
                let shifted = canonical.offsetBy(
                    dx: orientation == .horizontal ? -offset : 0,
                    dy: orientation == .vertical ? -offset : 0
                ).roundedToPhysicalPixels(scale: area.scale)
                XCTAssertEqual(tile.stripFrame, shifted.offsetBy(dx: -frame.minX, dy: -frame.minY))
            }
        }
        let left = makeTabbedColumn(orientation: .horizontal)
        left.engine.updateTabIndicator(width: bar, edge: .left, motion: .disabled)
        XCTAssertEqual(
            left.engine.projectedTilesOrigin(displayMode: .tabbed, visibleWindowCount: 2),
            CGPoint(x: bar, y: 0)
        )
    }

    func testNiriTopBarStaysClearOfAWindowTallerThanTheRoomLeft() throws {
        let roomUnderBar = screen.height - bar - 2 * gap
        let roomBesideRail = screen.height - 2 * gap
        let fitsWithoutGaps = roomUnderBar + gap
        let tooTallForEither = screen.height - gap
        XCTAssertLessThanOrEqual(fitsWithoutGaps, screen.height - bar)
        XCTAssertGreaterThan(tooTallForEither, max(roomBesideRail, screen.height - bar))
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for edge in [TabRailPosition.left, .top] {
                for minimumHeight in [fitsWithoutGaps, tooTallForEither] {
                    let fixture = makeTabbedColumn(orientation: orientation)
                    for window in fixture.windows {
                        window.constraints = WindowSizeConstraints(
                            minSize: CGSize(width: 1, height: minimumHeight), maxSize: .zero, isFixed: false
                        )
                    }
                    fixture.engine.updateTabIndicator(width: bar, edge: edge, motion: .disabled)
                    let frame = try activeFrame(fixture, orientation: orientation, gap: gap)
                    let column = try XCTUnwrap(fixture.column.frame)
                    let label = "\(orientation) \(edge) \(minimumHeight)"
                    switch (orientation, edge) {
                    case (.horizontal, .top):
                        XCTAssertEqual(frame.height, minimumHeight, label)
                        XCTAssertLessThanOrEqual(frame.maxY, column.maxY - bar, label)
                        if minimumHeight == fitsWithoutGaps {
                            XCTAssertEqual(frame.minY, column.minY, label)
                        } else {
                            XCTAssertEqual(frame.maxY, column.maxY - bar - gap, label)
                        }
                    case (.horizontal, .left):
                        XCTAssertEqual(frame.minX, column.minX + bar, label)
                        XCTAssertEqual(frame.minY, column.minY + gap, label)
                        XCTAssertEqual(frame.height, max(minimumHeight, roomBesideRail), label)
                    case (.vertical, .top):
                        XCTAssertGreaterThanOrEqual(frame.height, minimumHeight, label)
                        XCTAssertEqual(frame.maxY, column.maxY - bar, label)
                    case (.vertical, .left):
                        XCTAssertEqual(frame.minY, column.minY, label)
                        XCTAssertEqual(frame.maxY, column.maxY, label)
                    }
                }
            }
        }
    }

    private func makeTabbedColumn(
        orientation: Monitor.Orientation,
        count: Int = 2,
        workingFrame: CGRect? = nil,
        fitsVisibleContainerCount: Bool = true
    ) -> Fixture {
        let engine = NiriLayoutEngine()
        engine.policies.fitsVisibleContainerCount = fitsVisibleContainerCount
        engine.renderStyle.tabIndicatorWidth = 10
        engine.singleWindowFit = SingleWindowFit(mode: .containerPrimarySpan)
        let workspace = WorkspaceDescriptor.ID()
        var windows = [engine.addWindow(token: WindowToken(pid: 1, windowId: 1), to: workspace, afterSelection: nil)]
        let column = engine.columns(in: workspace)[0]
        var state = ViewportState()
        for index in 1 ..< count {
            let window = engine.addWindow(
                token: WindowToken(pid: pid_t(index + 1), windowId: index + 1), to: workspace, afterSelection: nil
            )
            XCTAssertTrue(engine.consumeWindow(
                window, into: column, enteringFrom: .right,
                context: .init(
                    workspaceId: workspace, motion: .disabled, workingFrame: workingFrame ?? screen,
                    gaps: 0, orientation: orientation
                ),
                state: &state
            ))
            windows.append(window)
        }
        column.displayMode = .tabbed
        engine.updateTabbedColumnVisibility(column: column)
        column.width = .fixed(500)
        column.cachedWidth = 500
        column.height = .fixed(400)
        column.cachedHeight = 400
        return Fixture(engine: engine, workspace: workspace, column: column, windows: windows)
    }

    private func frameTimes(_ fixture: Fixture, start: TimeInterval, duration: TimeInterval) -> [TimeInterval] {
        let interval = 1 / fixture.engine.displayRefreshRate(in: fixture.workspace)
        return Array(stride(from: start, to: start + duration, by: interval)) + [.infinity]
    }

    private func activeFrame(
        _ fixture: Fixture,
        orientation: Monitor.Orientation,
        gap: CGFloat,
        at time: TimeInterval? = nil
    ) throws -> CGRect {
        let active = try XCTUnwrap(fixture.engine.projectedActiveWindow(
            in: fixture.column, workspaceId: fixture.workspace
        ))
        let frames = fixture.engine.calculateLayoutWithVisibility(
            state: ViewportState(selectedNodeId: active.id),
            workspaceId: fixture.workspace,
            monitorFrame: screen,
            gaps: (horizontal: gap, vertical: gap),
            orientation: orientation,
            animationTime: time,
            excludedTokens: fixture.engine.projectionExclusions(in: fixture.workspace)
        ).frames
        return try XCTUnwrap(frames[active.token])
    }
}

extension NiriTopTabBarLayoutTests {
    func testNiriLiveDragFrameMatchesTheTabbedLayout() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for edge in [TabRailPosition.left, .top] {
                for minimumHeight in [CGFloat(1), screen.height - bar - gap] {
                    let fixture = makeTabbedColumn(orientation: orientation)
                    fixture.windows[0].constraints = WindowSizeConstraints(
                        minSize: CGSize(width: 1, height: minimumHeight), maxSize: .zero, isFixed: false
                    )
                    fixture.engine.updateTabIndicator(width: bar, edge: edge, motion: .disabled)
                    _ = try activeFrame(fixture, orientation: orientation, gap: gap)
                    let active = try XCTUnwrap(fixture.engine.projectedActiveWindow(
                        in: fixture.column, workspaceId: fixture.workspace
                    ))
                    for window in fixture.windows {
                        let live = try XCTUnwrap(fixture.engine.liveWindowFrame(
                            of: window, in: fixture.column,
                            context: .init(
                                workspaceId: fixture.workspace, motion: .disabled, workingFrame: screen,
                                gaps: gap, orientation: orientation
                            ),
                            state: ViewportState(selectedNodeId: active.id)
                        ))
                        XCTAssertEqual(live, window.frame, "\(orientation) \(edge) \(minimumHeight) \(window.token)")
                    }
                }
            }
        }
    }

    func testNiriTopInsetCoversPortraitResizeAndPresets() throws {
        let context = { (fixture: Fixture, frame: CGRect) in
            NiriInteractionContext(
                workspaceId: fixture.workspace, motion: .disabled, workingFrame: frame, gaps: 0, orientation: .vertical
            )
        }
        let resized = topFixture()
        resized.engine.setProjectionExclusions([resized.windows[2].token], in: resized.workspace)
        let active = try XCTUnwrap(resized.engine.projectedActiveWindow(
            in: resized.column, workspaceId: resized.workspace
        ))
        XCTAssertTrue(resized.engine.interactiveResizeBegin(
            windowId: active.id, edges: .top, startLocation: .zero, in: resized.workspace, orientation: .vertical
        ))
        _ = resized.engine.interactiveResizeUpdate(
            currentLocation: CGPoint(x: 0, y: -2000), monitorFrame: screen,
            gaps: LayoutGaps(horizontal: 0, vertical: 0)
        )
        XCTAssertEqual(resized.column.cachedHeight, minimum(resized))

        let cycled = topFixture()
        var state = ViewportState(selectedNodeId: cycled.windows[0].id)
        for _ in 0 ..< cycled.engine.presetContainerPrimarySpans.count + 1 {
            cycled.engine.toggleContainerPrimarySpan(
                cycled.column, forwards: true, context: context(cycled, screen), state: &state
            )
            XCTAssertGreaterThanOrEqual(cycled.column.cachedHeight, minimum(cycled))
        }

        let full = topFixture()
        state = ViewportState(selectedNodeId: full.windows[0].id)
        let shortFrame = CGRect(x: 0, y: 0, width: screen.width, height: startSpan)
        full.engine.toggleContainerFullPrimarySpan(full.column, context: context(full, shortFrame), state: &state)
        XCTAssertTrue(full.column.isFullHeight)
        XCTAssertGreaterThanOrEqual(full.column.cachedHeight, minimum(full))

        let turned = topFixture(tabbed: false)
        XCTAssertEqual(turned.column.cachedHeight, startSpan)
        XCTAssertTrue(turned.engine.setColumnDisplay(
            .tabbed, for: turned.column, in: turned.workspace, motion: .disabled, orientation: .vertical
        ))
        XCTAssertGreaterThanOrEqual(turned.column.cachedHeight, minimum(turned))
    }

    private func topFixture(tabbed: Bool = true) -> Fixture {
        let fixture = makeTabbedColumn(orientation: .vertical, count: 3)
        fixture.windows[0].constraints = WindowSizeConstraints(
            minSize: CGSize(width: 1, height: minimumSpan), maxSize: .zero, isFixed: false
        )
        fixture.column.displayMode = tabbed ? .tabbed : .normal
        fixture.column.cachedHeight = startSpan
        fixture.engine.updateTabIndicator(width: bar, edge: .top, motion: .disabled)
        return fixture
    }

    private func minimum(_ fixture: Fixture) -> CGFloat {
        fixture.column.heightBounds(contentInset: bar).min
    }
}
