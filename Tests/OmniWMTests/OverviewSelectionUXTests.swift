// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class OverviewSelectionUXTests: XCTestCase {
    func testReturnActivatesSelectedEmptyWorkspaceWithoutCreatingOne() async throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let originalCatalog = manager.workspaces
        fixture.projection.selection = .workspace(fixture.workspaceIds[1])

        XCTAssertTrue(fixture.input.handleKeyDown(try keyEvent(kVK_Return)))

        XCTAssertEqual(manager.activeWorkspace(on: fixture.monitors[0].id)?.id, fixture.workspaceIds[1])
        XCTAssertEqual(manager.workspaces, originalCatalog)
        guard case .closed = fixture.overview.state else { return XCTFail("Expected completed workspace close") }
        await settle(fixture.controller)
    }

    func testReturnOnCreationTargetCreatesAndActivatesGloballyUniqueWorkspace() async throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let originalIDs = Set(manager.workspaces.map(\.id))
        fixture.projection.selection = .newWorkspace(fixture.monitors[0].id)

        XCTAssertTrue(fixture.input.handleKeyDown(try keyEvent(kVK_Return)))

        let created = try XCTUnwrap(manager.workspaces.first { !originalIDs.contains($0.id) })
        XCTAssertEqual(created.name, "5")
        XCTAssertEqual(manager.workspaces.count, originalIDs.count + 1)
        XCTAssertEqual(manager.monitorId(for: created.id), fixture.monitors[0].id)
        XCTAssertEqual(manager.activeWorkspace(on: fixture.monitors[0].id)?.id, created.id)
        XCTAssertEqual(manager.activeWorkspace(on: fixture.monitors[1].id)?.id, fixture.workspaceIds[3])
        guard case .closed = fixture.overview.state else { return XCTFail("Expected completed creation close") }
        await settle(fixture.controller)
    }

    func testEscapeCancelsEmptyAndCreationSelectionWithoutAllocatingOrSwitching() throws {
        for createsWorkspace in [false, true] {
            let fixture = try makeFixture()
            let manager = fixture.controller.workspaceManager
            let catalog = manager.workspaces
            let visible = manager.activeVisibleWorkspaceMap()
            fixture.projection.selection = createsWorkspace
                ? .newWorkspace(fixture.monitors[0].id)
                : .workspace(fixture.workspaceIds[1])
            let dismissal = fixture.input.selectionDismissal()
            XCTAssertEqual(dismissal.reason, .cancel)
            XCTAssertNil(dismissal.targetWindow)

            XCTAssertTrue(fixture.input.handleKeyDown(try keyEvent(kVK_Escape)))

            XCTAssertEqual(manager.workspaces, catalog)
            XCTAssertEqual(manager.activeVisibleWorkspaceMap(), visible)
            guard case .closed = fixture.overview.state else { return XCTFail("Expected completed cancel close") }
        }
    }

    func testSearchWithNoMatchesClearsCreationSelectionAndReturnDoesNothing() throws {
        let fixture = try makeFixture(localWindowCount: 2, remoteWindowCount: 1)
        let manager = fixture.controller.workspaceManager
        let catalog = manager.workspaces
        let visible = manager.activeVisibleWorkspaceMap()
        fixture.projection.selection = .newWorkspace(fixture.monitors[0].id)
        fixture.input.updateSearchQuery("No document has this title")
        XCTAssertNil(fixture.projection.selection)
        let layout = try XCTUnwrap(fixture.projection.layoutsByMonitor[fixture.monitors[0].id])
        XCTAssertEqual(layout.searchResultCount, 0)
        XCTAssertEqual(layout.searchFeedback(query: fixture.input.searchQuery), "No windows")
        XCTAssertEqual(layout.workspaceSections.filter(\.isEmpty).count, 2)
        XCTAssertNotNil(layout.newWorkspaceTarget)

        fixture.input.cycleSelection(forward: true)
        fixture.input.navigateSelection(.down)
        XCTAssertNil(fixture.projection.selection)
        XCTAssertTrue(fixture.input.handleKeyDown(try keyEvent(kVK_Return)))

        XCTAssertEqual(manager.workspaces, catalog)
        XCTAssertEqual(manager.activeVisibleWorkspaceMap(), visible)
        guard case .open = fixture.overview.state else { return XCTFail("Search with no results must remain open") }
    }

    func testSearchCountsAndTraversalStayOnInteractionMonitor() throws {
        let fixture = try makeFixture(localWindowCount: 3, remoteWindowCount: 2)
        fixture.input.updateSearchQuery("Document")
        let local = try XCTUnwrap(fixture.projection.layoutsByMonitor[fixture.monitors[0].id])
        let remote = try XCTUnwrap(fixture.projection.layoutsByMonitor[fixture.monitors[1].id])
        XCTAssertEqual(local.searchResultCount, 3)
        XCTAssertEqual(remote.searchResultCount, 2)
        XCTAssertEqual(local.searchFeedback(query: "Document"), "3 of 3")
        XCTAssertEqual(remote.searchFeedback(query: "Document"), "2 of 2")
        XCTAssertEqual(Set(local.allWindows.map(\.handle)), Set(fixture.localHandles))
        XCTAssertEqual(Set(remote.allWindows.map(\.handle)), Set(fixture.remoteHandles))

        for _ in 0 ..< 5 {
            fixture.input.cycleSelection(forward: true, on: fixture.monitors[1].id)
            let handle = try XCTUnwrap(fixture.projection.selectedWindowHandle)
            XCTAssertTrue(fixture.remoteHandles.contains(handle))
            XCTAssertEqual(fixture.projection.activeInteractionMonitorId, fixture.monitors[1].id)
        }
        fixture.input.cycleSelection(forward: true, on: fixture.monitors[0].id)
        XCTAssertTrue(fixture.localHandles.contains(try XCTUnwrap(fixture.projection.selectedWindowHandle)))
    }

    func testDefaultDisplayShortcutsMoveKeyboardSelectionToTheOtherDisplay() throws {
        let fixture = try makeFixture(localWindowCount: 2, remoteWindowCount: 2)
        let local = fixture.monitors[0].id
        let remote = fixture.monitors[1].id
        let nextDisplay = try defaultShortcut(.nextDisplay)
        let previousDisplay = try defaultShortcut(.previousDisplay)
        let nextSelection = try defaultShortcut(.nextSelection)
        fixture.input.updateSearchQuery("Document")

        XCTAssertTrue(try fixture.input.handleKeyDown(keyEvent(nextDisplay)))
        XCTAssertEqual(fixture.projection.activeInteractionMonitorId, remote)
        XCTAssertEqual(fixture.projection.selectedWindowHandle, try XCTUnwrap(fixture.remoteHandles.first))
        XCTAssertTrue(try fixture.input.handleKeyDown(keyEvent(nextSelection)))
        XCTAssertEqual(fixture.projection.selectedWindowHandle, try XCTUnwrap(fixture.remoteHandles.dropFirst().first))

        XCTAssertTrue(try fixture.input.handleKeyDown(keyEvent(previousDisplay)))
        XCTAssertEqual(fixture.projection.activeInteractionMonitorId, local)
        XCTAssertEqual(fixture.projection.selectedWindowHandle, try XCTUnwrap(fixture.localHandles.first))

        let queryWithoutMatches = "No match"
        fixture.input.updateSearchQuery(queryWithoutMatches)
        XCTAssertTrue(try fixture.input.handleKeyDown(keyEvent(nextDisplay)))
        XCTAssertEqual(fixture.projection.activeInteractionMonitorId, remote)
        XCTAssertNil(fixture.projection.selection)
        XCTAssertEqual(fixture.input.searchQuery, queryWithoutMatches)

        let invocation = HotkeyInvocation(command: .focus(.right), trigger: physicalTrigger(nextDisplay))
        XCTAssertEqual(fixture.input.handleHotkeyInvocation(invocation), .handled)
        XCTAssertEqual(fixture.projection.activeInteractionMonitorId, remote)
        XCTAssertNil(fixture.projection.selection)
    }

    func testDisplayShortcutsUseAReboundChordAndHonorAnExplicitClear() throws {
        let fixture = try makeFixture(localWindowCount: 2, remoteWindowCount: 2)
        let local = fixture.monitors[0].id
        let remote = fixture.monitors[1].id
        let next = HotkeyCommand.overviewShortcut(.nextDisplay)
        let previous = HotkeyCommand.overviewShortcut(.previousDisplay)
        let nextDisplay = try defaultShortcut(.nextDisplay)
        let previousDisplay = try defaultShortcut(.previousDisplay)
        let rebound = KeyBinding(keyCode: UInt32(kVK_ANSI_N), modifiers: nextDisplay.modifiers)
        var bindings = HotkeyBindingRegistry.defaults()
        bindings[try XCTUnwrap(bindings.firstIndex { $0.command == next })].binding = .chord(rebound)
        bindings[try XCTUnwrap(bindings.firstIndex { $0.command == previous })].binding = .unassigned
        fixture.input.shortcuts = PresentationShortcuts(bindings: bindings)
        fixture.input.updateSearchQuery("Document")

        XCTAssertTrue(try fixture.input.handleKeyDown(keyEvent(nextDisplay)))
        XCTAssertEqual(fixture.projection.activeInteractionMonitorId, local)
        XCTAssertTrue(try fixture.input.handleKeyDown(keyEvent(rebound)))
        XCTAssertEqual(fixture.projection.activeInteractionMonitorId, remote)
        XCTAssertEqual(fixture.projection.selectedWindowHandle, try XCTUnwrap(fixture.remoteHandles.first))
        XCTAssertTrue(try fixture.input.handleKeyDown(keyEvent(previousDisplay)))
        XCTAssertEqual(fixture.projection.activeInteractionMonitorId, remote)
    }

    func testConfiguredOverviewToggleKeepsTheChordAndClosesOverview() throws {
        let fixture = try makeFixture()
        let toggle = HotkeyCommand.presentation(.overview)
        let toggleID = try XCTUnwrap(ActionCatalog.spec(for: toggle)?.id)
        let overlap = try defaultShortcut(.nextDisplay)
        let settings = fixture.controller.settings
        settings.updateBinding(for: toggleID, newBinding: overlap)
        fixture.controller.updateHotkeyBindings(settings.hotkeyBindings)
        fixture.input.shortcuts = fixture.controller.presentationShortcuts()

        XCTAssertFalse(fixture.input.shortcuts.overviewChords.contains(overlap))
        let local = fixture.projection.activeInteractionMonitorId
        XCTAssertTrue(try fixture.input.handleKeyDown(keyEvent(overlap)))
        XCTAssertEqual(fixture.projection.activeInteractionMonitorId, local)
        XCTAssertEqual(
            fixture.input.handleHotkeyInvocation(.init(command: toggle, trigger: physicalTrigger(overlap))), .handled
        )
        guard case .closed = fixture.overview.state
        else { return XCTFail("Expected the configured toggle to close Overview") }
    }

    func testTabTraversesEmptyWorkspacesAndCreationTarget() throws {
        let fixture = try makeFixture(localWindowCount: 1)
        let monitorId = fixture.monitors[0].id
        let handle = try XCTUnwrap(fixture.localHandles.first)
        let stops: [OverviewSelection] = [
            .window(handle), .workspace(fixture.workspaceIds[1]), .workspace(fixture.workspaceIds[2]),
            .newWorkspace(monitorId)
        ]
        fixture.projection.selection = stops[0]
        for stop in stops.dropFirst() {
            fixture.input.cycleSelection(forward: true, on: monitorId)
            XCTAssertEqual(fixture.projection.selection, stop)
            fixture.input.navigateSelection(.left, on: monitorId)
            XCTAssertEqual(fixture.projection.selection, stop)
        }
        fixture.input.cycleSelection(forward: true, on: monitorId)
        for stop in stops.reversed() {
            XCTAssertEqual(fixture.projection.selection, stop)
            fixture.input.cycleSelection(forward: false, on: monitorId)
        }
        XCTAssertEqual(fixture.projection.selection, stops[0])
    }

    func testHideEmptyWorkspacesFiltersOverviewSectionsAndSelection() throws {
        let fixture = try makeFixture(localWindowCount: 1, remoteWindowCount: 1)
        let monitorId = fixture.monitors[0].id
        let remoteMonitorId = fixture.monitors[1].id
        let original = try XCTUnwrap(fixture.projection.layoutsByMonitor[monitorId])
        XCTAssertEqual(original.workspaceSections.map(\.workspaceId), Array(fixture.workspaceIds.prefix(3)))
        XCTAssertTrue(OverviewNavigation.selections(in: original, searching: false).contains(
            .workspace(fixture.workspaceIds[1])
        ))

        fixture.projection.selection = .workspace(fixture.workspaceIds[1])
        fixture.controller.settings.workspaceBar.hideEmptyWorkspaces = true
        refreshWorkspaceSections(fixture)

        let hidden = try XCTUnwrap(fixture.projection.layoutsByMonitor[monitorId])
        XCTAssertEqual(hidden.workspaceSections.map(\.workspaceId), [fixture.workspaceIds[0]])
        XCTAssertEqual(
            fixture.projection.layoutsByMonitor[remoteMonitorId]?.workspaceSections.map(\.workspaceId),
            [fixture.workspaceIds[3]]
        )
        XCTAssertEqual(fixture.projection.selection, .window(try XCTUnwrap(fixture.localHandles.first)))
        XCTAssertEqual(
            OverviewNavigation.selections(in: hidden, searching: false),
            [.window(try XCTUnwrap(fixture.localHandles.first)), .newWorkspace(monitorId)]
        )
        XCTAssertEqual(hidden.newWorkspaceTarget?.monitorId, monitorId)

        fixture.controller.settings.workspaceBar.hideEmptyWorkspaces = false
        refreshWorkspaceSections(fixture)

        let restored = try XCTUnwrap(fixture.projection.layoutsByMonitor[monitorId])
        XCTAssertEqual(restored.workspaceSections.map(\.workspaceId), Array(fixture.workspaceIds.prefix(3)))
        XCTAssertTrue(OverviewNavigation.selections(in: restored, searching: false).contains(
            .workspace(fixture.workspaceIds[2])
        ))
    }

    func testHideEmptyWorkspacesRetainsActiveEmptyWorkspace() throws {
        let fixture = try makeFixture(localWindowCount: 1)
        let manager = fixture.controller.workspaceManager
        let monitorId = fixture.monitors[0].id
        let emptyWorkspaceId = fixture.workspaceIds[1]
        fixture.controller.settings.workspaceBar.hideEmptyWorkspaces = true
        XCTAssertTrue(manager.setActiveWorkspace(emptyWorkspaceId, on: monitorId))
        refreshWorkspaceSections(fixture)

        let layout = try XCTUnwrap(fixture.projection.layoutsByMonitor[monitorId])
        XCTAssertEqual(layout.workspaceSections.map(\.workspaceId), [fixture.workspaceIds[0], emptyWorkspaceId])
        let activeSection = try XCTUnwrap(layout.workspaceSections.last)
        XCTAssertTrue(activeSection.isActive)
        XCTAssertTrue(activeSection.isEmpty)
        XCTAssertTrue(OverviewNavigation.selections(in: layout, searching: false).contains(
            .workspace(emptyWorkspaceId)
        ))
        XCTAssertEqual(layout.newWorkspaceTarget?.monitorId, monitorId)

        fixture.projection.selection = .workspace(emptyWorkspaceId)
        XCTAssertTrue(manager.setActiveWorkspace(fixture.workspaceIds[0], on: monitorId))
        refreshWorkspaceSections(fixture)

        XCTAssertEqual(
            fixture.projection.layoutsByMonitor[monitorId]?.workspaceSections.map(\.workspaceId),
            [fixture.workspaceIds[0]]
        )
        XCTAssertEqual(fixture.projection.selection, .window(try XCTUnwrap(fixture.localHandles.first)))
    }

    func testHideEmptyWorkspacesRespectsMonitorOverride() throws {
        let fixture = try makeFixture(localWindowCount: 1)
        let settings = fixture.controller.settings.workspaceBar
        let monitor = fixture.monitors[0]
        settings.hideEmptyWorkspaces = true
        settings.update(
            MonitorBarSettings(
                monitorName: monitor.name,
                monitorDisplayId: monitor.displayId,
                hideEmptyWorkspaces: false
            ),
            for: monitor
        )
        refreshWorkspaceSections(fixture)

        XCTAssertEqual(
            fixture.projection.layoutsByMonitor[monitor.id]?.workspaceSections.map(\.workspaceId),
            Array(fixture.workspaceIds.prefix(3))
        )
        XCTAssertEqual(
            fixture.projection.layoutsByMonitor[fixture.monitors[1].id]?.workspaceSections.map(\.workspaceId),
            [fixture.workspaceIds[3]]
        )

        settings.update(
            MonitorBarSettings(
                monitorName: monitor.name,
                monitorDisplayId: monitor.displayId,
                hideEmptyWorkspaces: true
            ),
            for: monitor
        )
        refreshWorkspaceSections(fixture)

        XCTAssertEqual(
            fixture.projection.layoutsByMonitor[monitor.id]?.workspaceSections.map(\.workspaceId),
            [fixture.workspaceIds[0]]
        )
    }

    func testHideEmptyWorkspacesRefreshesOpenOverviewWhenToggled() throws {
        let fixture = try makeFixture(localWindowCount: 1)
        let controller = fixture.controller
        controller.toggleOverview()
        defer { controller.windowActionHandler.releaseOverviewController() }

        XCTAssertTrue(controller.isOverviewOpen())
        let panel = try XCTUnwrap(
            controller.ownedWindowRegistry.visibleWindows(kind: .overview)
                .compactMap { $0 as? OverviewWindow }
                .first { $0.monitorId == fixture.monitors[0].id }
        )
        let view = try XCTUnwrap(panel.contentView?.subviews.compactMap { $0 as? OverviewView }.first)
        XCTAssertEqual(view.layout.workspaceSections.map(\.workspaceId), Array(fixture.workspaceIds.prefix(3)))

        controller.settings.workspaceBar.hideEmptyWorkspaces = true
        controller.updateWorkspaceBarSettings()

        XCTAssertTrue(controller.isOverviewOpen())
        XCTAssertEqual(view.layout.workspaceSections.map(\.workspaceId), [fixture.workspaceIds[0]])

        controller.settings.workspaceBar.hideEmptyWorkspaces = false
        controller.updateWorkspaceBarSettings()

        XCTAssertEqual(view.layout.workspaceSections.map(\.workspaceId), Array(fixture.workspaceIds.prefix(3)))
    }

    func testTypingMovesNoWindowAndClearingBringsTheSameViewBack() throws {
        let fixture = try makeFixture(localWindowCount: 5, remoteWindowCount: 2)
        let monitorId = fixture.monitors[0].id
        look(closer: 4, by: CGVector(dx: 200, dy: 0), on: monitorId, in: fixture)
        let before = try XCTUnwrap(fixture.projection.layoutsByMonitor[monitorId])
        let last = try XCTUnwrap(fixture.localHandles.last)
        for query in ["Document \(last.id.windowId)", "No matching title", ""] {
            fixture.input.updateSearchQuery(query)
            let after = try XCTUnwrap(fixture.projection.layoutsByMonitor[monitorId])
            XCTAssertEqual(after.zoom, before.zoom)
            XCTAssertEqual(after.workspaceSections.map(\.workspaceId), before.workspaceSections.map(\.workspaceId))
            XCTAssertEqual(after.workspaceSections.map(\.sectionFrame), before.workspaceSections.map(\.sectionFrame))
            XCTAssertEqual(after.searchBarFrame, before.searchBarFrame)
            XCTAssertEqual(after.newWorkspaceTarget?.frame, before.newWorkspaceTarget?.frame)
            XCTAssertEqual(after.allWindows.map(\.overviewFrame), before.allWindows.map(\.overviewFrame))
        }
        XCTAssertEqual(fixture.projection.layoutsByMonitor[monitorId]?.scrollOffset, before.scrollOffset)
    }

    func testScrollSpeedAndDirectionApplyToBothAxesAndPreservePreciseInput() throws {
        for precise in [false, true] {
            for inverted in [false, true] {
                for speed in [0.05, 1.0, 2.0] {
                    let fixture = try makeFixture(localWindowCount: 8)
                    let monitorId = fixture.monitors[0].id
                    let settings = fixture.controller.settings.overview
                    settings.invertScrollDirection = inverted
                    settings.mouseScrollSpeed = speed
                    look(closer: 6, by: .zero, on: monitorId, in: fixture)
                    let content = try XCTUnwrap(fixture.projection.layoutsByMonitor[monitorId]).contentFrame
                    fixture.projection.center(on: content.center, on: monitorId)
                    let before = try XCTUnwrap(fixture.projection.layoutsByMonitor[monitorId]).scrollOffset
                    let remote = fixture.projection.layoutsByMonitor[fixture.monitors[1].id]?.scrollOffset
                    let step = (precise ? 1 : 40 * speed) * (inverted ? -1 : 1)

                    fixture.input.handleScroll(.init(
                        deltaX: 1, deltaY: 1, modifiers: [], isPrecise: precise, location: .zero
                    ), on: monitorId)

                    let after = try XCTUnwrap(fixture.projection.layoutsByMonitor[monitorId]).scrollOffset
                    let slack = CGFloat.rounding(operations: 4, at: 1_000)
                    XCTAssertEqual(after.x - before.x, -step, accuracy: slack)
                    XCTAssertEqual(after.y - before.y, step, accuracy: slack)
                    XCTAssertEqual(fixture.projection.layoutsByMonitor[fixture.monitors[1].id]?.scrollOffset, remote)
                }
            }
        }
    }

    func testZoomingAndDraggingTheViewIgnoreWheelPreferences() throws {
        var zooms: Set<CGFloat> = [], offsets: Set<CGFloat> = []
        for (inverted, speed) in [(false, 1.0), (true, 2.0)] {
            let fixture = try makeFixture(localWindowCount: 5)
            let monitorId = fixture.monitors[0].id
            fixture.controller.settings.overview.invertScrollDirection = inverted
            fixture.controller.settings.overview.mouseScrollSpeed = speed
            for modifiers: NSEvent.ModifierFlags in [.command, [.option, .shift]] {
                fixture.projection.setZoom(1, on: monitorId)
                fixture.input.handleScroll(.init(
                    deltaX: 0, deltaY: 1, modifiers: modifiers, isPrecise: false, location: .zero
                ), on: monitorId)
                zooms.insert(try XCTUnwrap(fixture.projection.layoutsByMonitor[monitorId]).zoom)
            }
            look(closer: 4, by: .zero, on: monitorId, in: fixture)
            let before = try XCTUnwrap(fixture.projection.layoutsByMonitor[monitorId]).scrollOffset
            fixture.input.adjustScrollOffset(by: CGVector(dx: 25, dy: 0), on: monitorId)
            offsets.insert(try XCTUnwrap(fixture.projection.layoutsByMonitor[monitorId]).scrollOffset.x - before.x)
        }
        XCTAssertEqual(zooms.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(zooms.first), 1)
        XCTAssertEqual(offsets, [25])
    }

    func testEndpointInputLeavesSelectionAndViewportUnchanged() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            let fixture = try makeFixture(localWindowCount: 5, orientation: orientation)
            let projection = fixture.projection
            let monitorId = fixture.monitors[0].id
            look(closer: 3, by: CGVector(dx: 100, dy: -100), on: monitorId, in: fixture)
            let before = try XCTUnwrap(projection.layoutsByMonitor[monitorId]).scrollOffset
            let first = try XCTUnwrap(fixture.localHandles.first)
            projection.selection = .window(first)
            fixture.input.cycleSelection(forward: false, on: monitorId)
            XCTAssertEqual(fixture.input.handleHotkeyCommand(.focus(.left)), .handled)
            XCTAssertEqual(projection.selection, .window(first))
            projection.selection = .newWorkspace(monitorId)
            fixture.input.cycleSelection(forward: true, on: monitorId)
            XCTAssertEqual(projection.selection, .newWorkspace(monitorId))
            let windows = try XCTUnwrap(projection.layoutsByMonitor[monitorId]).allWindows
            for direction in [Direction.up, .down] {
                let endpoint = try XCTUnwrap(windows.max {
                    direction == .up
                        ? $0.overviewFrame.midY < $1.overviewFrame.midY
                        : $0.overviewFrame.midY > $1.overviewFrame.midY
                })
                projection.selection = .window(endpoint.handle)
                let beyond = OverviewNavigation.nextSelection(
                    in: try XCTUnwrap(projection.layoutsByMonitor[monitorId]), from: projection.selection,
                    direction: direction, searching: true
                )
                XCTAssertEqual(beyond, projection.selection)
            }
            XCTAssertEqual(projection.layoutsByMonitor[monitorId]?.scrollOffset, before)
        }
    }

    func testWheelRetargetsAndEndpointInputDoesNotRestartOrAffectOtherMonitor() throws {
        let fixture = try makeFixture(localWindowCount: 8, remoteWindowCount: 8)
        let views = try makeViews(in: fixture)
        defer { fixture.windowSession.closeWindows() }
        let content = views[0].layerRenderer.content
        let monitorId = fixture.monitors[0].id
        let remoteId = fixture.monitors[1].id
        func motion() -> CAAnimation? {
            content.animation(forKey: "overview.position")
        }
        func wheel(_ delta: CGFloat, precise: Bool = false, on monitor: Monitor.ID? = nil) {
            fixture.input.handleScroll(.init(
                deltaX: -delta, deltaY: 0, modifiers: [], isPrecise: precise, location: .zero
            ), on: monitor ?? monitorId)
        }
        look(closer: 4, by: CGVector(dx: -10_000, dy: 0), on: monitorId, in: fixture)
        fixture.windowSession.updateWindowDisplays(state: .open, update: .immediate)
        let before = try XCTUnwrap(fixture.projection.layoutsByMonitor[monitorId]).scrollOffset.x
        wheel(1)
        wheel(1)
        XCTAssertEqual(fixture.projection.layoutsByMonitor[monitorId]?.scrollOffset.x, before + 80)
        let started = try XCTUnwrap(motion()).beginTime
        wheel(0, precise: true, on: remoteId)
        XCTAssertEqual(motion()?.beginTime, started)

        wheel(10_000)
        let endpoint = try XCTUnwrap(motion()).beginTime
        wheel(10_000)
        wheel(0)
        XCTAssertEqual(motion()?.beginTime, endpoint)
        wheel(-1, precise: true)
        XCTAssertNil(motion())
        wheel(-1)
        XCTAssertNotNil(motion())
        fixture.projection.setZoom(2, on: remoteId)
        XCTAssertNotNil(motion())
    }

    func testGoingToAWorkspaceMovesSmoothlyAndScrollingTakesOverAtOnce() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            let fixture = try makeFixture(localWindowCount: 8, orientation: orientation)
            let renderer = try makeViews(in: fixture)[0].layerRenderer
            defer { fixture.windowSession.closeWindows() }
            let monitorId = fixture.monitors[0].id
            fixture.input.visit(fixture.workspaceIds[0], on: monitorId)
            XCTAssertTrue(renderer.isReflowing)
            XCTAssertTrue(
                renderer.windowLayers.values.contains { $0.root.animation(forKey: "overview.position") != nil }
            )
            fixture.input.handleScroll(.init(
                deltaX: 0, deltaY: 1, modifiers: [.option, .shift], isPrecise: true, location: .zero
            ), on: monitorId)
            XCTAssertFalse(renderer.isReflowing)
        }
    }

    func testKeyboardRevealMovesOnlyItsOwnDisplayAndOnlyWhenNeeded() throws {
        for route in 0 ... 2 {
            let fixture = try makeFixture(localWindowCount: 8, remoteWindowCount: 8)
            fixture.input.updateSearchQuery("Document")
            let monitorId = fixture.monitors[0].id
            let remoteId = fixture.monitors[1].id
            fixture.projection.selection = .window(fixture.localHandles[0])
            look(closer: 4, by: CGVector(dx: -10_000, dy: 0), on: monitorId, in: fixture)
            let views = try makeViews(in: fixture)
            defer { fixture.windowSession.closeWindows() }
            fixture.input.visit(fixture.workspaceIds[3], on: remoteId)
            let remoteContent = views[1].layerRenderer.content
            let remoteStart = remoteContent.animation(forKey: "overview.position")?.beginTime
            fixture.projection.activeInteractionMonitorId = monitorId

            for handle in fixture.localHandles.dropFirst() {
                switch route {
                case 0: XCTAssertTrue(fixture.input.handleKeyDown(try keyEvent(defaultShortcut(.nextSelection))))
                case 1: XCTAssertTrue(fixture.input.handleKeyDown(try keyEvent(kVK_RightArrow)))
                default: XCTAssertEqual(fixture.input.handleHotkeyCommand(.focus(.right)), .handled)
                }
                XCTAssertEqual(fixture.projection.selectedWindowHandle, handle, "route \(route)")
            }

            let content = views[0].layerRenderer.content
            let spring = try XCTUnwrap(content.animation(forKey: "overview.position") as? CASpringAnimation)
            let frequency = CGFloat(2 * Double.pi / OverviewNativeTransition.response)
            XCTAssertEqual(spring.stiffness, frequency * frequency)
            XCTAssertEqual(spring.damping, 2 * sqrt(spring.stiffness * spring.mass))
            fixture.input.cycleSelection(forward: true, on: monitorId)
            XCTAssertEqual(content.animation(forKey: "overview.position")?.beginTime, spring.beginTime)
            XCTAssertEqual(remoteContent.animation(forKey: "overview.position")?.beginTime, remoteStart)
        }
    }

    func testKeyboardRevealAnimatesOnlyWhenMotionIsEnabled() throws {
        for animationsEnabled in [true, false] {
            let fixture = try makeFixture(localWindowCount: 1)
            let views = try makeViews(in: fixture)
            defer { fixture.windowSession.closeWindows() }
            fixture.controller.motionPolicy.animationsEnabled = animationsEnabled
            let monitorId = fixture.monitors[0].id
            fixture.projection.selection = .window(fixture.localHandles[0])
            look(closer: 4, by: CGVector(dx: -10_000, dy: 10_000), on: monitorId, in: fixture)
            fixture.windowSession.updateWindowDisplays(state: .open, update: .immediate)
            let initialOffset = fixture.projection.layoutsByMonitor[monitorId]?.scrollOffset

            for _ in 0 ..< 3 { fixture.input.cycleSelection(forward: true, on: monitorId) }

            XCTAssertEqual(fixture.projection.selection, .newWorkspace(monitorId))
            XCTAssertNotEqual(fixture.projection.layoutsByMonitor[monitorId]?.scrollOffset, initialOffset)
            XCTAssertEqual(
                views[0].layerRenderer.content.animation(forKey: "overview.position") != nil, animationsEnabled
            )
        }
    }

    private func look(closer zoom: CGFloat, by delta: CGVector, on monitorId: Monitor.ID, in fixture: Fixture) {
        fixture.projection.setZoom(zoom, on: monitorId)
        fixture.projection.adjustScrollOffset(by: delta, on: monitorId)
    }

    private func makeViews(in fixture: Fixture) throws -> [OverviewView] {
        fixture.controller.motionPolicy.animationsEnabled = true
        fixture.windowSession.createWindows(controller: fixture.overview, monitors: fixture.monitors, palette: .default)
        fixture.windowSession.updateWindowDisplays(state: .open, update: .immediate)
        return try fixture.monitors.map { monitor in
            fixture.projection.activeInteractionMonitorId = monitor.id
            let panel = try XCTUnwrap(fixture.windowSession.primaryOverviewWindow())
            let view = try XCTUnwrap(panel.contentView?.subviews.compactMap { $0 as? OverviewView }.first)
            view.updateLayer()
            return view
        }
    }

    private struct Fixture {
        let controller: WMController
        let overview: OverviewController
        let snapshot: OverviewSnapshot
        let projection: OverviewViewportProjection
        let input: OverviewInputHandler
        let windowSession: OverviewWindowSession
        let monitors: [Monitor]
        let workspaceIds: [WorkspaceDescriptor.ID]
        let localHandles: [WindowHandle]
        let remoteHandles: [WindowHandle]
    }

    private func makeFixture(
        localWindowCount: Int = 0,
        remoteWindowCount: Int = 0,
        orientation: Monitor.Orientation = .horizontal
    ) throws -> Fixture {
        let directory = TestTemporaryDirectory.make(prefix: "OmniWMOverviewSelectionUX")
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(directory: directory, startWatching: false, deferSaves: false),
            runtimeState: RuntimeStateStore(directory: directory.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
        settings.animationsEnabled = false
        let monitors = (0 ... 1).map { index in
            let displayId = CGDirectDisplayID(98_300 + index)
            let width = orientation == .horizontal ? 1600 : 900
            let height = orientation == .horizontal ? 900 : 1600
            let frame = CGRect(x: index * width, y: 0, width: width, height: height)
            return Monitor(
                id: .init(displayId: displayId), displayId: displayId, frame: frame, visibleFrame: frame,
                hasNotch: false, name: "Selection UX \(index)"
            )
        }
        settings.workspaces.configurations = (0 ... 3).map { index in
            WorkspaceConfiguration(
                name: String(index + 1),
                monitorAssignment: .specificDisplay(OutputId(from: monitors[index == 3 ? 1 : 0])),
                layoutType: .niri
            )
        }
        for monitor in monitors {
            settings.monitors.updateOrientationSettings(
                MonitorOrientationSettings(monitorName: monitor.name, orientation: orientation), for: monitor
            )
        }
        let controller = WMController(settings: settings, windowFocusOperations: WindowFocusOperations(
            activateApp: { _ in }, focusSpecificWindow: { _, _, _ in }, raiseWindow: { _ in }
        ))
        let manager = controller.workspaceManager
        manager.applyMonitorConfigurationChange(monitors)
        manager.applySettings()
        let workspaceIds = try (1 ... 4).map { try XCTUnwrap(manager.workspaceId(named: String($0))) }
        XCTAssertTrue(manager.setActiveWorkspace(workspaceIds[0], on: monitors[0].id))
        XCTAssertTrue(manager.setActiveWorkspace(workspaceIds[3], on: monitors[1].id))
        _ = manager.setInteractionMonitor(monitors[0].id)
        let engine = NiriLayoutEngine()
        controller.niriEngine = engine
        controller.syncMonitorsToNiriEngine()
        let localHandles = addWindows(localWindowCount, to: workspaceIds[0], startingAt: 98_310, controller: controller)
        let remoteHandles = addWindows(
            remoteWindowCount,
            to: workspaceIds[3],
            startingAt: 98_330,
            controller: controller
        )
        controller.layoutRefreshController.layoutState.hasCompletedInitialRefresh = true
        var environment = OverviewEnvironment()
        environment.frontmostApplicationPID = { nil }
        environment.activateOmniWM = {}
        environment.addLocalEventMonitor = { _, _ in nil }
        environment.notificationCenter = NotificationCenter()
        environment.schedulePostCloseHandoff = { $0() }
        environment.windowTitle = { "Document \($0.windowId)" }
        environment.windowFrame = { _ in CGRect(x: 100, y: 100, width: 800, height: 600) }
        let overview = OverviewController(
            wmController: controller, motionPolicy: controller.motionPolicy, environment: environment
        )
        overview.onActivateWorkspace = controller.workspaceNavigationHandler.activateOverviewWorkspace
        overview.prepareOpenState()
        overview.onAnimationComplete(state: .open)
        let snapshot = OverviewSnapshot(
            wmController: controller, facts: OverviewWindowFacts(wmController: controller, environment: environment)
        )
        snapshot.build()
        let projection = OverviewViewportProjection(wmController: controller, snapshot: snapshot)
        projection.activeInteractionMonitorId = monitors[0].id
        projection.rebuildProjectedLayouts()
        let windowSession = OverviewWindowSession(
            projection: projection, ownedWindowRegistry: .shared, motionPolicy: controller.motionPolicy
        )
        let input = OverviewInputHandler(projection: projection, windowSession: windowSession, snapshot: snapshot)
        input.connect(controller: overview)
        return Fixture(
            controller: controller, overview: overview, snapshot: snapshot, projection: projection, input: input,
            windowSession: windowSession,
            monitors: monitors, workspaceIds: workspaceIds, localHandles: localHandles, remoteHandles: remoteHandles
        )
    }

    private func refreshWorkspaceSections(_ fixture: Fixture) {
        fixture.snapshot.refresh(affectedWorkspaceIds: [])
        fixture.projection.rebuildProjectedLayouts()
    }

    private func addWindows(
        _ count: Int,
        to workspaceId: WorkspaceDescriptor.ID,
        startingAt seed: Int,
        controller: WMController
    ) -> [WindowHandle] {
        let manager = controller.workspaceManager
        var lastNode: NiriWindow?
        return (0 ..< count).compactMap { offset in
            let number = seed + offset
            let token = manager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(pid_t(number)), windowId: number),
                pid: pid_t(number), windowId: number, to: workspaceId
            )
            lastNode = manager.withEngineMutationScope {
                controller.niriEngine?.addWindow(token: token, to: workspaceId, afterSelection: lastNode?.id)
            }
            return manager.handle(for: token)
        }
    }

    private func defaultShortcut(_ action: OverviewShortcut) throws -> KeyBinding {
        try XCTUnwrap(ActionCatalog.spec(for: .overviewShortcut(action))?.defaultBinding)
    }

    private func physicalTrigger(_ binding: KeyBinding) -> PhysicalHotkeyTrigger {
        .init(keyCode: binding.keyCode, modifiers: binding.modifiers, isRepeat: false)
    }

    private func keyEvent(_ binding: KeyBinding) throws -> NSEvent {
        try keyEvent(
            Int(binding.keyCode),
            modifiers: .init(rawValue: UInt(ModifierFlagMask.independentFlags(carbon: binding.modifiers)))
        )
    }

    private func keyEvent(_ code: Int, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(code)
        ))
    }

    private func settle(_ controller: WMController) async {
        while let task = controller.layoutRefreshController.layoutState.activeRefreshTask { await task.value }
    }
}
