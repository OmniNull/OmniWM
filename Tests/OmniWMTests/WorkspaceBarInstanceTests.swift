// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Observation
@testable import OmniWM
import SwiftUI
import Synchronization
import XCTest

@MainActor
final class WorkspaceBarInstanceTests: XCTestCase {
    private final class MeasurementView: NSHostingView<WorkspaceBarMeasurementView> {
        var measurementCount = 0

        override var fittingSize: NSSize {
            measurementCount += 1
            return NSSize(width: 120, height: 24)
        }
    }

    private struct Fixture {
        let instance: WorkspaceBarInstance
        let measurementView: MeasurementView
    }

    func testRepeatedSnapshotReusesMeasurementAndChangedSnapshotInvalidatesIt() {
        let fixture = makeFixture()
        let instance = fixture.instance
        let snapshot = instance.model.snapshot
        defer { instance.primary.panel.close() }

        XCTAssertEqual(instance.measuredLength(for: snapshot, slice: .all), 120)
        XCTAssertEqual(fixture.measurementView.measurementCount, 1)
        instance.updateSnapshot(snapshot)
        XCTAssertEqual(instance.measuredLength(for: snapshot, slice: .all), 120)
        XCTAssertEqual(fixture.measurementView.measurementCount, 1)

        let changed = WorkspaceBarSnapshot(
            projection: WorkspaceBarProjection(items: snapshot.items, scratchpads: [
                WorkspaceBarScratchpadItem(index: 1, label: "Terminal", windows: [], isVisible: false)
            ]),
            backgroundOpacity: snapshot.backgroundOpacity,
            barHeight: snapshot.barHeight,
            secureInputActive: true
        )
        XCTAssertEqual(changed.replacingShellWidgets([]), changed)
        instance.updateSnapshot(changed)
        XCTAssertEqual(instance.measuredLength(for: changed, slice: .all), 120)
        XCTAssertEqual(fixture.measurementView.measurementCount, 2)
        XCTAssertEqual(instance.model.snapshot, changed)
    }

    func testSnapshotObservationFiresOnlyForChangedInput() {
        let fixture = makeFixture()
        let instance = fixture.instance
        let snapshot = instance.model.snapshot
        let changes = Mutex(0)
        defer { instance.primary.panel.close() }

        withObservationTracking {
            _ = instance.model.snapshot
        } onChange: {
            changes.withLock { $0 += 1 }
        }

        instance.updateSnapshot(snapshot)
        XCTAssertEqual(changes.withLock { $0 }, 0)

        let changed = WorkspaceBarSnapshot(
            projection: snapshot.projection,
            backgroundOpacity: snapshot.backgroundOpacity,
            barHeight: snapshot.barHeight,
            secureInputActive: !snapshot.secureInputActive
        )
        instance.updateSnapshot(changed)
        XCTAssertEqual(changes.withLock { $0 }, 1)
        XCTAssertEqual(instance.model.snapshot, changed)
    }

    func testMissingScreenRejectsUpdateWithoutChangingExistingMonitorOrPanels() {
        let fixture = makeFixture(screenDisplayId: 1)
        let instance = fixture.instance
        let originalMonitor = instance.monitor
        let panel = instance.primary.panel
        defer { panel.close() }

        XCTAssertFalse(instance.updateMonitor(makeMonitor(width: 800), screen: nil))
        XCTAssertEqual(instance.monitor.frame, originalMonitor.frame)
        XCTAssertEqual(instance.screenDisplayId, 1)
        XCTAssertTrue(instance.primary.panel === panel)
    }

    func testHeadlessMonitorUpdateRetainsPanelAndModelIdentity() {
        let fixture = makeFixture()
        let instance = fixture.instance
        let panel = instance.primary.panel
        let model = instance.model
        let updated = makeMonitor(width: 800)
        defer { panel.close() }

        XCTAssertTrue(instance.updateMonitor(updated, screen: nil))
        XCTAssertEqual(instance.monitor.frame, updated.frame)
        XCTAssertNil(instance.screenDisplayId)
        XCTAssertTrue(instance.primary.panel === panel)
        XCTAssertTrue(instance.model === model)
    }

    func testRepeatedFrameDoesNotApplyAgainAndRetargetingUsesSamePanel() {
        let fixture = makeFixture()
        let island = fixture.instance.primary
        let panel = island.panel
        let initial = NSRect(x: 100, y: 740, width: 120, height: 24)
        let retargeted = initial.offsetBy(dx: 80, dy: 0)
        var appliedFrames: [NSRect] = []
        let apply: (WorkspaceBarPanel, NSRect) -> Void = { target, frame in
            XCTAssertTrue(target === panel)
            appliedFrames.append(frame)
        }
        defer { panel.close() }

        island.applyFrame(initial, using: apply)
        island.applyFrame(initial, using: apply)
        island.applyFrame(retargeted, using: apply)
        XCTAssertEqual(appliedFrames, [initial, retargeted])
        XCTAssertEqual(island.lastAppliedFrame, retargeted)
    }

    func testCrowdedSplitPanelStaysInsideItsAssignedFrame() throws {
        guard let screen = NSScreen.screens.first else {
            throw MissingTestPrerequisite("Requires an NSScreen to check the actual panel frame")
        }
        let fixture = makeFixture()
        let instance = fixture.instance
        let island = instance.primary
        let panel = island.panel
        defer { panel.close() }
        panel.targetScreen = screen
        let slot = WorkspaceBarShellWidget(
            id: "workspaces", size: CGSize(width: 1400, height: 20), lane: .leading, island: .secondary
        )
        let content = NSView()
        island.hostingView.rootView = WorkspaceBarView(
            model: instance.model, slice: .secondary, motionPolicy: MotionPolicy(animationsEnabled: false),
            shellSurface: { _ in content }
        )
        let zones = WorkspaceBarZones(notch: nil, mode: .off)
        let edgeInsets = 2 * WorkspaceBarZoneLayout(zones: zones, vertical: false).inset
        let panelSize = CGSize(width: 320, height: 24)
        let frame = CGRect(
            x: screen.frame.midX + edgeInsets,
            y: screen.visibleFrame.maxY - panelSize.height,
            width: panelSize.width,
            height: panelSize.height
        )
        island.applyFrame(frame) { $0.setFrame($1, display: true) }
        instance.updateSnapshot(instance.model.snapshot.replacingShellWidgets([slot]))
        island.applyFrame(frame, fittingWidth: slot.size.width + edgeInsets) { _, _ in
            XCTFail("The panel frame did not change")
        }
        panel.layoutIfNeeded()
        island.hostingView.layoutSubtreeIfNeeded()
        XCTAssertEqual(panel.frame, frame)
        XCTAssertEqual(island.hostingView.frame.width, frame.width)
        let clip = try XCTUnwrap(content.superview as? ShellWidgetClipView)
        XCTAssertEqual(clip.bounds.width, frame.width - edgeInsets)
        XCTAssertEqual(content.frame.width, slot.size.width)
        island.applyFrame(frame, fittingWidth: frame.width) { _, _ in
            XCTFail("The panel frame did not change")
        }
        XCTAssertFalse(island.hostingView.rootView.fitsOverflow)
    }

    func testFrameApplicationAllowsSynchronousIslandRead() {
        let fixture = makeFixture()
        let instance = fixture.instance
        let panel = instance.primary.panel
        let frame = NSRect(x: 100, y: 740, width: 120, height: 24)
        var applied = false
        defer { panel.close() }

        instance.primary.applyFrame(frame) { target, _ in
            applied = true
            XCTAssertTrue(instance.primary.panel === target)
            XCTAssertEqual(instance.primary.slice, .all)
        }

        XCTAssertTrue(applied)
        XCTAssertEqual(instance.primary.lastAppliedFrame, frame)
    }

    func testRepeatedFrameRepairsAnExternallyMovedPanel() throws {
        guard let screen = NSScreen.screens.first else {
            throw MissingTestPrerequisite("Requires an NSScreen to check the actual panel frame")
        }
        for width in [CGFloat(200), screen.frame.width] {
            let fixture = makeFixture()
            let island = fixture.instance.primary
            let panel = island.panel
            panel.targetScreen = screen
            defer { panel.close() }
            let frame = CGRect(
                x: screen.frame.midX - width / 2, y: screen.visibleFrame.maxY - 24,
                width: width, height: 24
            )
            var applied: [CGRect] = []
            let apply: (WorkspaceBarPanel, NSRect) -> Void = { panel, frame in
                panel.setFrame(frame, display: false)
                applied.append(frame)
            }
            island.applyFrame(frame, using: apply)
            let original = panel.frame
            island.applyFrame(frame, using: apply)
            XCTAssertEqual(applied.count, 1)

            panel.setFrame(frame.offsetBy(dx: 0, dy: 24), display: false)
            XCTAssertNotEqual(panel.frame, original)
            island.applyFrame(frame, using: apply)

            XCTAssertEqual(panel.frame, original)
            XCTAssertEqual(applied, [frame, frame])
            island.applyFrame(frame, using: apply)
            XCTAssertEqual(applied.count, 2)
        }
    }

    func testRepeatedFrameDoesNotReapplyAnUnchangedScreenConstraint() throws {
        guard let screen = NSScreen.screens.first else {
            throw MissingTestPrerequisite("Requires an NSScreen to check the actual panel frame")
        }
        let fixture = makeFixture()
        let island = fixture.instance.primary
        let panel = island.panel
        panel.targetScreen = screen
        defer { panel.close() }
        let frame = CGRect(x: screen.frame.midX, y: screen.frame.maxY, width: 120, height: 24)
        var count = 0
        let apply: (WorkspaceBarPanel, NSRect) -> Void = { panel, frame in
            panel.setFrame(panel.constrainFrameRect(frame, to: screen), display: false)
            count += 1
        }

        island.applyFrame(frame, using: apply)
        XCTAssertNotEqual(panel.frame, frame)
        let constrained = panel.frame
        island.applyFrame(frame, using: apply)

        XCTAssertEqual(count, 1)
        XCTAssertEqual(panel.frame, constrained)
    }

    func testFillModeCompactsAgainstPanelWidthAndRecalculatesAfterModeAndMonitorChanges() {
        let monitor = makeMonitor(width: 1512, notchRange: 656 ... 856)
        let resolved = makeResolved(notchMode: .fillLeftOfNotch)
        let snapshot = WorkspaceBarSnapshot(
            projection: WorkspaceBarProjection(items: [], scratchpads: (1 ... 5).map {
                WorkspaceBarScratchpadItem(index: $0, label: "Scratchpad number \($0)", windows: [], isVisible: false)
            }),
            backgroundOpacity: 0.1,
            barHeight: 28
        )
        let compacted = { (monitor: Monitor, resolved: ResolvedBarSettings) in
            WorkspaceBarManager.compactScratchpads(
                snapshot,
                beside: [],
                availableWidth: WorkspaceBarInstance.scratchpadWidth(
                    on: .all,
                    geometry: WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true),
                    monitor: monitor,
                    resolved: resolved
                ),
                icons: 3
            )
        }
        let frame = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true)
            .frame(fittingLength: 0, monitor: monitor, resolved: resolved)
        let expandedWidth = 8 + WorkspaceBarScratchpadLayout.estimatedWidth(
            of: snapshot.scratchpads,
            barHeight: snapshot.barHeight,
            icons: 3
        )
        XCTAssertGreaterThan(expandedWidth, frame.width)
        XCTAssertLessThan(expandedWidth, monitor.frame.width)

        XCTAssertEqual(compacted(monitor, resolved), Set(1 ... 5))
        XCTAssertEqual(compacted(monitor, makeResolved()), [])
        XCTAssertEqual(compacted(makeMonitor(width: 3000, origin: CGPoint(x: 500, y: 100)), resolved), [])
    }

    func testPanelSettingsApplyToBothExistingIslands() {
        let primary = makeFixture()
        let secondary = makeFixture()
        let instance = primary.instance
        instance.secondary = secondary.instance.primary
        defer {
            instance.primary.panel.close()
            instance.secondary?.panel.close()
        }

        instance.applyPanelSettings(resolved: makeResolved(notchMode: .fillLeftOfNotch))
        for panel in [instance.primary.panel, secondary.instance.primary.panel] {
            XCTAssertEqual(panel.level.rawValue, NSWindow.Level.statusBar.rawValue + 1)
            XCTAssertFalse(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        }

        instance.applyPanelSettings(resolved: makeResolved())
        for panel in [instance.primary.panel, secondary.instance.primary.panel] {
            XCTAssertEqual(panel.level, .popUpMenu)
            XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        }
    }

    private func makeFixture(screenDisplayId: CGDirectDisplayID? = nil, barHeight: CGFloat = 24) -> Fixture {
        let snapshot = WorkspaceBarSnapshot(
            projection: WorkspaceBarProjection(items: [], scratchpads: []),
            backgroundOpacity: 0.1,
            barHeight: barHeight
        )
        let model = WorkspaceBarModel(snapshot: snapshot)
        let measurementView = MeasurementView(rootView: WorkspaceBarMeasurementView(snapshot: snapshot))
        let primary = WorkspaceBarIslandPanel(
            panel: WorkspaceBarPanel.defaultPanel(),
            rootView: WorkspaceBarView(
                model: model,
                motionPolicy: MotionPolicy(animationsEnabled: false)
            ),
            resolved: makeResolved(),
            monitor: makeMonitor(),
            appearance: nil
        )
        return Fixture(
            instance: WorkspaceBarInstance(
                monitor: makeMonitor(),
                primary: primary,
                measurementView: measurementView,
                model: model,
                screenDisplayId: screenDisplayId
            ),
            measurementView: measurementView
        )
    }

    private func makeMonitor(
        width: CGFloat = 1200,
        origin: CGPoint = .zero,
        notchRange: ClosedRange<CGFloat>? = nil
    ) -> Monitor {
        Monitor(
            id: Monitor.ID(displayId: 1),
            displayId: 1,
            frame: CGRect(origin: origin, size: CGSize(width: width, height: 800)),
            visibleFrame: CGRect(origin: origin, size: CGSize(width: width, height: 772)),
            hasNotch: notchRange != nil,
            notchRange: notchRange,
            name: "Test"
        )
    }

    private func makeResolved(
        notchMode: WorkspaceBarNotchMode = .off,
        accentColor: SettingsColor? = nil
    ) -> ResolvedBarSettings {
        ResolvedBarSettings(
            enabled: true,
            showLabels: true,
            showFloatingWindows: false,
            deduplicateAppIcons: false,
            hideEmptyWorkspaces: false,
            excludedBundleIDs: [],
            reserveLayoutSpace: false,
            notchMode: notchMode,
            notchActiveZoneWidth: 180,
            systemStatsButton: false,
            position: .overlappingMenuBar,
            windowLevel: .popup,
            height: 24,
            backgroundOpacity: 0.1,
            inactiveIconOpacity: nil,
            transparentBackground: false,
            solidBlackBackground: false,
            showItemBackgrounds: true,
            showAccentHighlights: true,
            xOffset: 0,
            yOffset: 0,
            accentColor: accentColor,
            textColor: nil
        )
    }
}
