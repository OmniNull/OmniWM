// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class MonitorRoutingWorkspaceTests: XCTestCase {
    private func makeSettings() -> SettingsStore {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OmniWMRoutingTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            if FileManager.default.fileExists(atPath: root.path) {
                try FileManager.default.removeItem(at: root)
            }
        }
        return SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config", isDirectory: true),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: RuntimeStateStore(
                directory: root.appendingPathComponent("state", isDirectory: true),
                deferSaves: false
            ),
            autosaveEnabled: false
        )
    }

    private func makeMonitor(
        _ displayId: CGDirectDisplayID, _ name: String, _ frame: CGRect, desk: CGRect? = nil
    ) -> Monitor {
        Monitor(
            id: .init(displayId: displayId),
            displayId: displayId,
            frame: frame,
            deskFrame: desk,
            visibleFrame: frame,
            hasNotch: false,
            name: name
        )
    }

    private func routing(
        _ displayId: CGDirectDisplayID,
        _ name: String,
        _ column: Int,
        _ row: Int
    ) -> MonitorRoutingSettings {
        MonitorRoutingSettings(monitorName: name, monitorDisplayId: displayId, gridColumn: column, gridRow: row)
    }

    func testMacOSModeMatchesGeometryNeighbors() {
        let manager = WorkspaceManager(settings: makeSettings())
        let left = makeMonitor(1, "L", CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let right = makeMonitor(2, "R", CGRect(x: 1920, y: 0, width: 1920, height: 1080))
        manager.applyMonitorConfigurationChange([left, right])

        XCTAssertEqual(manager.adjacentMonitor(from: left.id, direction: .right)?.id, right.id)
        XCTAssertEqual(manager.adjacentMonitor(from: right.id, direction: .left)?.id, left.id)
        XCTAssertNil(manager.adjacentMonitor(from: left.id, direction: .up))
    }

    func testMacOSModeIgnoresOffsetStackedMonitorsHorizontally() {
        let manager = WorkspaceManager(settings: makeSettings())
        let top = makeMonitor(1, "Top", CGRect(x: 100, y: 1080, width: 1920, height: 1080))
        let bottom = makeMonitor(2, "Bottom", CGRect(x: 0, y: 0, width: 1920, height: 1080))
        manager.applyMonitorConfigurationChange([top, bottom])

        XCTAssertNil(manager.adjacentMonitor(from: top.id, direction: .left))
        XCTAssertNil(manager.adjacentMonitor(from: bottom.id, direction: .right))
        XCTAssertEqual(manager.adjacentMonitor(from: top.id, direction: .down)?.id, bottom.id)
        XCTAssertEqual(manager.adjacentMonitor(from: bottom.id, direction: .up)?.id, top.id)
    }

    func testCustomRoutingDivergesFromMacOSGeometry() {
        let settings = makeSettings()
        let manager = WorkspaceManager(settings: settings)
        let top = makeMonitor(1, "Top", CGRect(x: 0, y: 1080, width: 1920, height: 1080))
        let bottom = makeMonitor(2, "Bottom", CGRect(x: 0, y: 0, width: 1920, height: 1080))
        manager.applyMonitorConfigurationChange([top, bottom])

        XCTAssertNil(manager.adjacentMonitor(from: top.id, direction: .right))

        settings.monitors.routingMode = .custom
        settings.monitors.arrangements = [MonitorArrangement(monitors: [
            routing(1, "Top", 0, 0),
            routing(2, "Bottom", 1, 0)
        ])]

        XCTAssertEqual(manager.adjacentMonitor(from: top.id, direction: .right)?.id, bottom.id)
        XCTAssertEqual(manager.adjacentMonitor(from: bottom.id, direction: .left)?.id, top.id)
        XCTAssertNil(manager.adjacentMonitor(from: top.id, direction: .down))
    }

    func testCustomModeFallsBackToMacOSWhenLayoutMissing() {
        let settings = makeSettings()
        let manager = WorkspaceManager(settings: settings)
        let left = makeMonitor(1, "L", CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let right = makeMonitor(2, "R", CGRect(x: 1920, y: 0, width: 1920, height: 1080))
        manager.applyMonitorConfigurationChange([left, right])

        settings.monitors.routingMode = .custom
        settings.monitors.arrangements = []

        XCTAssertEqual(manager.adjacentMonitor(from: left.id, direction: .right)?.id, right.id)
    }

    func testDirectionsOrderAndSeedFollowTheDeskWhileDisplaysAreArranged() {
        let manager = WorkspaceManager(settings: makeSettings())
        let size = CGSize(width: 1080, height: 1920)
        let wide = CGSize(width: 2560, height: 1440)
        let left = makeMonitor(
            1, "Left", CGRect(origin: CGPoint(x: wide.width, y: wide.height), size: size),
            desk: CGRect(origin: CGPoint(x: -size.width, y: 0), size: size)
        )
        let main = makeMonitor(2, "Main", CGRect(origin: .zero, size: wide))
        manager.applyMonitorConfigurationChange([main, left])

        XCTAssertEqual(manager.adjacentMonitor(from: main.id, direction: .left)?.id, left.id)
        XCTAssertNil(manager.adjacentMonitor(from: main.id, direction: .right))
        XCTAssertNil(manager.adjacentMonitor(from: main.id, direction: .up))
        XCTAssertEqual(manager.adjacentMonitor(from: left.id, direction: .right)?.id, main.id)
        XCTAssertEqual(manager.sortedMonitors().map(\.id), [left.id, main.id])
        XCTAssertEqual(
            MonitorRouting.seedLayout(from: [left, main]).map(\.gridColumn),
            [0, 1]
        )
    }

    func testADisplayTheCustomMapCutsOffIsNoticed() {
        let settings = makeSettings()
        let manager = WorkspaceManager(settings: settings)
        let displays = (0 ..< 3).map { index in
            makeMonitor(
                CGDirectDisplayID(index + 1), "D\(index)",
                CGRect(x: CGFloat(index) * 1920, y: 0, width: 1920, height: 1080)
            )
        }
        let withoutTheMiddle = [displays[0], displays[2]]
        settings.monitors.arrangements = [MonitorArrangement(monitors: [
            routing(1, "D0", 0, 0),
            routing(2, "D1", 1, 0),
            routing(3, "D2", 1, 1)
        ])]
        XCTAssertTrue(manager.reachesEveryDisplay(withoutTheMiddle))

        settings.monitors.routingMode = .custom

        XCTAssertTrue(manager.reachesEveryDisplay(displays))
        XCTAssertFalse(manager.reachesEveryDisplay(withoutTheMiddle))
    }

    func testADisplayNoDirectionLeadsToIsNoticed() {
        let manager = WorkspaceManager(settings: makeSettings())
        let size = CGSize(width: 1920, height: 1080)
        let main = makeMonitor(1, "Main", CGRect(origin: .zero, size: size))
        let above = makeMonitor(2, "Above", main.frame.offsetBy(dx: size.height, dy: size.height))
        let right = makeMonitor(3, "Right", main.frame.offsetBy(dx: size.width, dy: -size.height / 3))
        let displays = [main, above, right]
        manager.applyMonitorConfigurationChange(displays)

        for source in [main, above] {
            for direction in [Direction.left, .right, .up, .down] {
                XCTAssertNotEqual(manager.adjacentMonitor(from: source.id, direction: direction)?.id, right.id)
            }
        }
        XCTAssertNotNil(manager.adjacentMonitor(from: right.id, direction: .left))
        XCTAssertFalse(manager.reachesEveryDisplay(displays))
        XCTAssertTrue(manager.reachesEveryDisplay([main, right]))
    }

    func testStoredFloatingFramesMoveWithTheirDisplay() throws {
        enum Kind: CaseIterable { case hidden, tiledAgain, tiledAgainAndHidden, shown }
        let manager = WorkspaceManager(settings: makeSettings())
        let main = makeMonitor(1, "Main", CGRect(x: 0, y: 0, width: 2560, height: 1440))
        let side = makeMonitor(2, "Side", CGRect(x: 2560, y: 0, width: 1920, height: 1080))
        let arranged = makeMonitor(2, "Side", side.frame.offsetBy(dx: 0, dy: main.frame.height), desk: side.frame)
        manager.applyMonitorConfigurationChange([main, side])
        let workspace = try XCTUnwrap(manager.workspaces.first?.id)
        let pid = pid_t(471_001)
        let frame = side.frame.insetBy(dx: side.frame.width / 4, dy: side.frame.height / 4)
        var tokens: [Kind: WindowToken] = [:]
        for (windowId, kind) in Kind.allCases.enumerated() {
            let token = manager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId + 1),
                pid: pid, windowId: windowId + 1, to: workspace, mode: .floating
            )
            manager.updateFloatingGeometry(frame: frame, for: token, referenceMonitor: side)
            if kind == .tiledAgain || kind == .tiledAgainAndHidden {
                XCTAssertTrue(manager.setWindowMode(.tiling, for: token))
            }
            if kind == .hidden || kind == .tiledAgainAndHidden {
                manager.setHiddenState(.init(
                    proportionalPosition: .zero, referenceMonitorId: side.id, reason: .workspaceInactive
                ), for: token)
            }
            tokens[kind] = token
        }
        let before = tokens.compactMapValues { manager.entry(for: $0) }

        manager.applyMonitorConfigurationChange([main, arranged])

        for kind in Kind.allCases {
            let entry = try XCTUnwrap(tokens[kind].flatMap { manager.entry(for: $0) })
            let expected = kind == .shown ? frame : frame.offsetBy(dx: 0, dy: main.frame.height)
            XCTAssertEqual(entry.floatingState?.lastFrame, expected, "\(kind)")
            XCTAssertEqual(entry.restoreIntent?.floatingFrame, expected, "\(kind)")
            XCTAssertEqual(entry.mode, before[kind]?.mode, "\(kind)")
            XCTAssertEqual(entry.hiddenState, before[kind]?.hiddenState, "\(kind)")
            XCTAssertEqual(entry.lifecyclePhase, before[kind]?.lifecyclePhase, "\(kind)")
            XCTAssertEqual(entry.desiredState.disposition, before[kind]?.desiredState.disposition, "\(kind)")
        }

        manager.applyMonitorConfigurationChange([main, arranged])
        manager.applyMonitorConfigurationChange([main, side])

        for kind in Kind.allCases {
            XCTAssertEqual(tokens[kind].flatMap { manager.floatingState(for: $0) }?.lastFrame, frame, "\(kind)")
        }
    }

    func testAWorkspaceStaysOnItsDisplayWhenTheStaircaseSwapsSides() throws {
        let manager = WorkspaceManager(settings: makeSettings())
        let main = makeMonitor(1, "Main", CGRect(x: 0, y: 0, width: 2560, height: 1440))
        let left = makeMonitor(2, "Left", CGRect(x: -1920, y: 0, width: 1920, height: 1080))
        let arranged = makeMonitor(
            2, "Left", CGRect(origin: CGPoint(x: main.frame.maxX, y: main.frame.maxY), size: left.frame.size),
            desk: left.frame
        )
        manager.applyMonitorConfigurationChange([main, left])
        let workspace = try XCTUnwrap(manager.createDynamicWorkspace(named: "99", on: left.id))
        XCTAssertNil(manager.monitorIdShowingWorkspace(workspace.id))

        manager.applyMonitorConfigurationChange([main, arranged])

        XCTAssertEqual(manager.effectiveMonitor(for: workspace.id)?.id, left.id)
    }

    func testASavedFloatingWindowKeepsItsPlaceOnADisplayThatStandsElsewhere() {
        let side = makeMonitor(2, "Side", CGRect(x: 2560, y: 0, width: 1920, height: 1080))
        let arranged = makeMonitor(2, "Side", side.frame.offsetBy(dx: 0, dy: 1440), desk: side.frame)

        XCTAssertNotEqual(DisplayFingerprint(monitor: side), DisplayFingerprint(monitor: arranged))
        XCTAssertEqual(MonitorRestoreKey(monitor: side), MonitorRestoreKey(monitor: arranged))
    }

    func testSeedLayoutReproducesMacOSNeighbors() {
        let topLeft = makeMonitor(1, "TL", CGRect(x: 0, y: 1080, width: 1920, height: 1080))
        let topRight = makeMonitor(2, "TR", CGRect(x: 1920, y: 1080, width: 1920, height: 1080))
        let bottomLeft = makeMonitor(3, "BL", CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let bottomRight = makeMonitor(4, "BR", CGRect(x: 1920, y: 0, width: 1920, height: 1080))
        let monitors = [topLeft, topRight, bottomLeft, bottomRight]
        let layout = MonitorRouting.seedLayout(from: monitors)

        XCTAssertEqual(
            MonitorRouting.gridAdjacent(
                from: topLeft,
                direction: .right,
                layout: layout,
                monitors: monitors,
                wrapAround: false
            ),
            .monitor(topRight)
        )
        XCTAssertEqual(
            MonitorRouting.gridAdjacent(
                from: topLeft,
                direction: .down,
                layout: layout,
                monitors: monitors,
                wrapAround: false
            ),
            .monitor(bottomLeft)
        )
        XCTAssertEqual(
            MonitorRouting.gridAdjacent(
                from: bottomRight,
                direction: .up,
                layout: layout,
                monitors: monitors,
                wrapAround: false
            ),
            .monitor(topRight)
        )
    }

    func testCustomArrangementsSurviveHomeWorkHomeAndSettingsReload() throws {
        let settings = makeSettings()
        let manager = WorkspaceManager(settings: settings)
        let laptop = makeMonitor(1, "Laptop", CGRect(x: 0, y: 0, width: 1440, height: 900))
        let home = makeMonitor(2, "Home", CGRect(x: 1440, y: 0, width: 1920, height: 1080))
        let work = makeMonitor(3, "Work", CGRect(x: 1440, y: 0, width: 1920, height: 1080))
        settings.monitors.routingMode = .custom
        manager.applyMonitorConfigurationChange([laptop, home])
        settings.monitors.storeRoutingLayout(
            [routing(1, "Laptop", 0, 1), routing(2, "Home", 0, 0)],
            for: [laptop, home]
        )
        let homeArrangement = settings.monitors.arrangements[0]
        XCTAssertEqual(manager.adjacentMonitor(from: laptop.id, direction: .up), home)
        XCTAssertNil(manager.adjacentMonitor(from: laptop.id, direction: .right))

        manager.applyMonitorConfigurationChange([laptop, work])
        XCTAssertEqual(manager.adjacentMonitor(from: laptop.id, direction: .right), work)
        XCTAssertNil(manager.adjacentMonitor(from: laptop.id, direction: .up))
        settings.monitors.storeRoutingLayout(
            [routing(1, "Laptop", 0, 0), routing(3, "Work", 1, 0)],
            for: [laptop, work]
        )
        XCTAssertEqual(settings.monitors.arrangements.count, 2)
        XCTAssertEqual(settings.monitors.arrangements[0], homeArrangement)
        manager.applyMonitorConfigurationChange([home, laptop])
        XCTAssertEqual(manager.adjacentMonitor(from: laptop.id, direction: .up), home)
        XCTAssertNil(manager.adjacentMonitor(from: laptop.id, direction: .right))

        let reloaded = makeSettings()
        reloaded.applyExport(try SettingsLuauFixture.decode(SettingsLuauDocument.initialSource(settings.toExport())))
        let restarted = WorkspaceManager(settings: reloaded)
        restarted.applyMonitorConfigurationChange([home, laptop])
        XCTAssertEqual(reloaded.monitors.arrangements, settings.monitors.arrangements)
        XCTAssertEqual(restarted.adjacentMonitor(from: laptop.id, direction: .up), home)
        restarted.applyMonitorConfigurationChange([laptop, work])
        XCTAssertEqual(restarted.adjacentMonitor(from: laptop.id, direction: .right), work)
    }
}

extension MonitorRoutingWorkspaceTests {
    func testTheFirstMapReachesDisplaysThatAreNotAlignedAtTheirMiddle() {
        let main = makeMonitor(1, "Main", CGRect(x: 0, y: 0, width: 2560, height: 1440))
        let beside = makeMonitor(2, "Beside", CGRect(x: 2560, y: 0, width: 1920, height: 1080))
        let below = makeMonitor(3, "Below", CGRect(x: 300, y: -982, width: 1512, height: 982))
        let monitors = [main, beside, below]
        let layout = MonitorRouting.seedLayout(from: monitors)

        for (direction, neighbor) in [(Direction.right, beside), (.down, below)] {
            XCTAssertEqual(
                MonitorRouting.gridAdjacent(
                    from: main, direction: direction, layout: layout, monitors: monitors, wrapAround: false
                ),
                .monitor(neighbor)
            )
        }
    }

    func testTheFirstMapReachesEveryDisplayOnAnyDesk() {
        let size = CGSize(width: 1920, height: 1080)
        for step in [CGFloat(0), 600, size.height] {
            let monitors = (0 ..< 3).map { index in
                makeMonitor(CGDirectDisplayID(index + 1), "\(index)", CGRect(
                    origin: CGPoint(x: size.width * CGFloat(index), y: step * CGFloat(index)), size: size
                ))
            }
            let layout = MonitorRouting.seedLayout(from: monitors)

            XCTAssertTrue(MonitorRouting.reachesEveryDisplay(monitors) { monitor, direction in
                guard case let .monitor(next) = MonitorRouting.gridAdjacent(
                    from: monitor, direction: direction, layout: layout, monitors: monitors, wrapAround: false
                ) else { return nil }
                return next
            }, "\(step)")
        }
    }
}
