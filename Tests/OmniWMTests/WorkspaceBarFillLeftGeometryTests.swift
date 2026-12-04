// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

final class WorkspaceBarFillLeftGeometryTests: XCTestCase {
    private func makeMonitor(
        frame: CGRect = CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleTop: CGFloat = 950,
        hasNotch: Bool = true,
        notchRange: ClosedRange<CGFloat>? = 656 ... 856
    ) -> Monitor {
        Monitor(
            id: Monitor.ID(displayId: 1),
            displayId: 1,
            frame: frame,
            visibleFrame: CGRect(
                x: frame.minX,
                y: frame.minY,
                width: frame.width,
                height: visibleTop - frame.minY
            ),
            hasNotch: hasNotch,
            notchRange: notchRange,
            name: "Test"
        )
    }

    private func makeResolved(
        notchMode: WorkspaceBarNotchMode = .fillLeftOfNotch,
        position: WorkspaceBarPosition = .overlappingMenuBar,
        height: Double = 24,
        reserveLayoutSpace: Bool = false,
        xOffset: Double = 0,
        yOffset: Double = 0,
        fillLeftOfNotchWidth: WorkspaceBarFillWidth? = nil
    ) -> ResolvedBarSettings {
        ResolvedBarSettings(
            enabled: true,
            showLabels: true,
            showFloatingWindows: false,
            deduplicateAppIcons: false,
            hideEmptyWorkspaces: false,
            excludedBundleIDs: [],
            reserveLayoutSpace: reserveLayoutSpace,
            notchMode: notchMode,
            notchActiveZoneWidth: 180,
            fillLeftOfNotchWidth: fillLeftOfNotchWidth,
            systemStatsButton: false,
            position: position,
            windowLevel: .popup,
            height: height,
            backgroundOpacity: 0.1,
            inactiveIconOpacity: nil,
            transparentBackground: false,
            solidBlackBackground: false,
            showItemBackgrounds: true,
            showAccentHighlights: true,
            xOffset: xOffset,
            yOffset: yOffset,
            accentColor: nil,
            textColor: nil
        )
    }

    private func fillFrame(_ monitor: Monitor, width: WorkspaceBarFillWidth?) -> CGRect {
        let resolved = makeResolved(fillLeftOfNotchWidth: width)
        let geometry = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true)
        return geometry.frame(fittingLength: 0, monitor: monitor, resolved: resolved)
    }

    private func expectedLimit(_ monitor: Monitor) -> CGFloat {
        let notchStart = monitor.hasNotch ? monitor.notchRange?.lowerBound ?? monitor.frame.midX : monitor.frame.midX
        return notchStart - WorkspaceBarGeometry.notchGap - monitor.frame.minX
    }

    private var fillMonitors: [Monitor] {
        let notchless = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        return [
            makeMonitor(),
            makeMonitor(frame: notchless, visibleTop: notchless.maxY, hasNotch: false, notchRange: nil),
            makeMonitor(
                frame: notchless.offsetBy(dx: notchless.width, dy: 0),
                visibleTop: notchless.maxY,
                hasNotch: false,
                notchRange: nil
            )
        ]
    }

    func testFillWidthAutomaticKeepsTheNotchAndMidpointLimits() {
        for monitor in fillMonitors {
            XCTAssertEqual(fillFrame(monitor, width: nil).width, expectedLimit(monitor))
            XCTAssertEqual(fillFrame(monitor, width: .auto).width, expectedLimit(monitor))
        }
    }

    func testFillWidthCustomNarrowsTheBarFromTheLeftEdge() {
        for monitor in fillMonitors {
            let request = expectedLimit(monitor) / 2
            let frame = fillFrame(monitor, width: .points(Double(request)))
            XCTAssertEqual(frame.width, request)
            XCTAssertEqual(frame.minX, monitor.frame.minX)
        }
    }

    func testFillWidthWiderThanTheLimitStopsAtTheNotchOrMidpoint() {
        for monitor in fillMonitors {
            let request = expectedLimit(monitor) * 2
            XCTAssertEqual(fillFrame(monitor, width: .points(Double(request))).width, expectedLimit(monitor))
        }
    }

    func testFillWidthBelowTheMinimumRisesToTheMinimumIslandWidth() {
        let request = WorkspaceBarGeometry.minimumIslandWidth / 2
        for monitor in fillMonitors {
            XCTAssertEqual(
                fillFrame(monitor, width: .points(Double(request))).width,
                WorkspaceBarGeometry.minimumIslandWidth
            )
        }
    }

    func testFillWidthLimitBelowTheMinimumIslandWidthWins() {
        let room = WorkspaceBarGeometry.minimumIslandWidth / 2
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let notchStart = frame.minX + WorkspaceBarGeometry.notchGap + room
        let monitor = makeMonitor(frame: frame, notchRange: notchStart ... notchStart + room)
        let request = WorkspaceBarGeometry.minimumIslandWidth * 2

        XCTAssertEqual(fillFrame(monitor, width: .points(Double(request))).width, room)
    }

    func testFillWidthLeavesOtherNotchModesAlone() {
        let monitor = makeMonitor()
        let fittingLength = expectedLimit(monitor)
        let narrowed = makeResolved(notchMode: .off, fillLeftOfNotchWidth: .points(Double(fittingLength / 2)))
        let geometry = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: narrowed, isVisible: true)
        let frame = geometry.frame(fittingLength: fittingLength, monitor: monitor, resolved: narrowed)

        XCTAssertEqual(frame.width, fittingLength)
        XCTAssertEqual(frame.midX, monitor.frame.midX)
    }

    func testFillLeftOfNotchLaysContentOutAcrossTheWholeFrame() throws {
        let monitor = makeMonitor()
        let resolved = makeResolved(notchMode: .fillLeftOfNotch)
        let geometry = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true)
        let frame = geometry.frame(fittingLength: 900, monitor: monitor, resolved: resolved)
        let zones = try XCTUnwrap(geometry.zones(frame: frame, monitor: monitor, resolved: resolved))

        XCTAssertEqual(zones, WorkspaceBarZones(notch: nil, mode: .off))
        let spans = WorkspaceBarZoneLayout.spans(
            of: [.init(lane: .leading, length: 200), .init(lane: .trailing, length: 90)],
            length: frame.width,
            zones: zones,
            spacing: 8,
            inset: 4
        )
        XCTAssertEqual(spans[0].start, 4)
        XCTAssertEqual(spans[1].start + spans[1].length, frame.width - 4)
    }

    func testFillLeftOfNotchContentGivesWayInsteadOfRunningUnderTheNotch() throws {
        let monitor = makeMonitor()
        let resolved = makeResolved(notchMode: .fillLeftOfNotch)
        let geometry = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true)
        let frame = geometry.frame(fittingLength: 900, monitor: monitor, resolved: resolved)
        let zones = try XCTUnwrap(geometry.zones(frame: frame, monitor: monitor, resolved: resolved))

        let spans = WorkspaceBarZoneLayout.spans(
            of: [
                .init(lane: .leading, length: 500, priority: 0),
                .init(lane: .leading, length: 120, priority: 1),
                .init(lane: .trailing, length: 90, priority: 2)
            ],
            length: frame.width,
            zones: zones,
            spacing: 8,
            inset: 4
        )

        XCTAssertEqual(frame.maxX, 656 - WorkspaceBarGeometry.notchGap)
        XCTAssertEqual(spans[0].length, 500)
        XCTAssertEqual(spans[1].length, 120)
        XCTAssertLessThan(spans[2].length, 90)
        for span in spans where span.length > 0 {
            XCTAssertLessThanOrEqual(span.start + span.length, frame.width - 4)
        }
    }

    func testIslandWithoutFillKeepsContentSizedLayout() throws {
        let monitor = makeMonitor()
        let resolved = makeResolved(notchMode: .off)
        let geometry = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true)
        let frame = geometry.frame(fittingLength: 300, monitor: monitor, resolved: resolved)

        XCTAssertNil(geometry.zones(frame: frame, monitor: monitor, resolved: resolved))
    }

    func testFillLeftOfNotchFrameUsesVirtualMidpointWithoutNotch() throws {
        let monitor = makeMonitor(hasNotch: false, notchRange: nil)
        let resolved = makeResolved(notchMode: .fillLeftOfNotch)
        let geometry = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true)

        let frame = geometry.frame(fittingLength: 200, monitor: monitor, resolved: resolved)

        XCTAssertEqual(frame.minX, monitor.frame.minX)
        XCTAssertEqual(frame.maxX, monitor.frame.midX - WorkspaceBarGeometry.notchGap)
        XCTAssertEqual(frame.height, geometry.menuBarHeight)
        XCTAssertEqual(frame.minY, monitor.frame.maxY - geometry.menuBarHeight)
        XCTAssertEqual(geometry.effectivePosition, .overlappingMenuBar)
        XCTAssertEqual(geometry.barHeight, geometry.menuBarHeight)
        XCTAssertEqual(geometry.reservedInsets, .zero)
    }

    func testFillLeftOfNotchReservesItsOverlapWhenTheDisplayHasNoMenuBarStrip() throws {
        let monitor = makeMonitor(
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            visibleTop: 1440,
            hasNotch: false,
            notchRange: nil
        )
        let reserving = WorkspaceBarGeometry.resolve(
            monitor: monitor, resolved: makeResolved(reserveLayoutSpace: true), isVisible: true
        )
        let frame = reserving.frame(fittingLength: 200, monitor: monitor, resolved: makeResolved())

        XCTAssertEqual(reserving.reservedInsets.top, frame.height)
        XCTAssertEqual(reserving.reservedInsets.top, reserving.menuBarHeight)
        XCTAssertEqual(
            WorkspaceBarGeometry.resolve(monitor: monitor, resolved: makeResolved(), isVisible: true).reservedInsets,
            .zero
        )
        XCTAssertEqual(
            WorkspaceBarGeometry.resolve(
                monitor: monitor, resolved: makeResolved(reserveLayoutSpace: true), isVisible: false
            ).reservedInsets,
            .zero
        )
    }

    func testFillLeftOfNotchReservesNothingWhenTheMenuBarStripHoldsTheBar() throws {
        for hasNotch in [true, false] {
            let monitor = makeMonitor(hasNotch: hasNotch, notchRange: hasNotch ? 656 ... 856 : nil)
            let geometry = WorkspaceBarGeometry.resolve(
                monitor: monitor, resolved: makeResolved(reserveLayoutSpace: true), isVisible: true
            )

            XCTAssertEqual(geometry.reservedInsets, .zero)
        }
    }

    func testFillLeftOfNotchFrameWithTranslatedMonitor() throws {
        let monitor = makeMonitor(
            frame: CGRect(x: 100, y: 50, width: 1440, height: 900),
            visibleTop: 850,
            hasNotch: true,
            notchRange: 600 ... 840
        )
        let resolved = makeResolved(notchMode: .fillLeftOfNotch)
        let geometry = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true)

        let frame = geometry.frame(fittingLength: 200, monitor: monitor, resolved: resolved)

        let expectedNotchStart = monitor.notchRange?.lowerBound ?? monitor.frame.midX
        let expectedMaxX = expectedNotchStart - WorkspaceBarGeometry.notchGap
        let expectedWidth = max(0, expectedMaxX - monitor.frame.minX)

        XCTAssertEqual(frame.minX, monitor.frame.minX)
        XCTAssertEqual(frame.maxX, expectedMaxX)
        XCTAssertEqual(frame.width, expectedWidth)
        XCTAssertEqual(frame.height, 100)
        XCTAssertEqual(frame.minY, monitor.frame.maxY - 100)
    }

    func testFillLeftOfNotchIgnoresCustomHeight() throws {
        let monitor = makeMonitor()
        let resolved = makeResolved(
            notchMode: .fillLeftOfNotch,
            position: .overlappingMenuBar,
            height: 30,
            reserveLayoutSpace: true,
            xOffset: 19,
            yOffset: -11
        )
        let geometry = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true)

        let frame = geometry.frame(fittingLength: 200, monitor: monitor, resolved: resolved)

        let expectedNotchStart = monitor.notchRange?.lowerBound ?? monitor.frame.midX
        let expectedMaxX = expectedNotchStart - WorkspaceBarGeometry.notchGap
        let expectedWidth = max(0, expectedMaxX - monitor.frame.minX)

        XCTAssertEqual(frame.minX, monitor.frame.minX)
        XCTAssertEqual(frame.maxX, expectedMaxX)
        XCTAssertEqual(frame.width, expectedWidth)
        XCTAssertEqual(frame.height, 32)
        XCTAssertEqual(frame.minY, monitor.frame.maxY - 32)
        XCTAssertEqual(geometry.menuBarHeight, 32)
        XCTAssertEqual(geometry.barHeight, geometry.menuBarHeight)
        XCTAssertEqual(geometry.effectivePosition, .overlappingMenuBar)
        XCTAssertEqual(geometry.reservedInsets, .zero)
    }

    func testFillLeftOfNotchWithSplitModeIgnored() throws {
        let monitor = makeMonitor()
        let resolved = makeResolved(notchMode: .splitActiveLeft)
        let geometry = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true)

        let frame = geometry.frame(fittingLength: 200, monitor: monitor, resolved: resolved)

        XCTAssertEqual(frame.width, 200)
        XCTAssertEqual(frame.minX, monitor.frame.midX - 100)
    }
}
