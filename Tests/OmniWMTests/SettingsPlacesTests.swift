// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class SettingsPlacesTests: XCTestCase {
    private func fixture(displays: [String] = ["Desk", "Side"]) -> SettingsControlFixture {
        let fixture = SettingsControlFixture(prefix: "SettingsPlaces", displays: displays)
        addTeardownBlock { @MainActor in fixture.close() }
        return fixture
    }

    func testAWorkspaceMovesToAnotherDisplayAndBack() throws {
        let fixture = fixture()
        let editor = SettingsWorkspaceEditor(context: fixture.context())
        let workspace = try XCTUnwrap(editor.workspaces.first)
        let side = fixture.monitors[1]
        XCTAssertEqual(editor.home(of: workspace, among: fixture.monitors), fixture.monitors[0].id)
        editor.move(workspace.id, to: side, among: fixture.monitors)
        let moved = try XCTUnwrap(editor.workspaces.first { $0.id == workspace.id })
        XCTAssertEqual(moved.monitorAssignment, .specificDisplay(OutputId(from: side)))
        XCTAssertEqual(editor.home(of: moved, among: fixture.monitors), side.id)
        let step = fixture.undo.name
        editor.move(workspace.id, to: side, among: fixture.monitors)
        XCTAssertEqual(fixture.undo.name, step)
        fixture.undo.undo()
        XCTAssertEqual(editor.workspaces.first { $0.id == workspace.id }, workspace)
        XCTAssertNil(fixture.undo.current)
    }

    func testANewWorkspaceTakesTheFirstFreeNumberAndUndoRemovesIt() {
        let fixture = fixture()
        let editor = SettingsWorkspaceEditor(context: fixture.context())
        let before = editor.workspaces
        let expected = WorkspaceConfigurationAddPolicy.nextAvailableWorkspaceName(in: before)
        let added = editor.add(on: fixture.monitors[1])
        XCTAssertEqual(added.name, expected)
        XCTAssertEqual(added.monitorAssignment, .specificDisplay(OutputId(from: fixture.monitors[1])))
        XCTAssertEqual(editor.workspaces.count, before.count + 1)
        fixture.undo.undo()
        XCTAssertEqual(editor.workspaces, before)
    }

    func testDeletingAWorkspaceClearsItFromRulesAndUndoBringsBothBack() throws {
        let fixture = fixture()
        let editor = SettingsWorkspaceEditor(context: fixture.context())
        let workspace = try XCTUnwrap(editor.workspaces.last)
        let rule = AppRule(bundleId: "com.example.app", assignToWorkspace: workspace.name)
        fixture.settings.appRules = [rule]
        XCTAssertTrue(editor.canDelete(workspace))
        editor.delete(workspace)
        XCTAssertFalse(editor.workspaces.contains { $0.id == workspace.id })
        XCTAssertNil(fixture.settings.appRules[0].assignToWorkspace)
        fixture.undo.undo()
        XCTAssertTrue(editor.workspaces.contains(workspace))
        XCTAssertEqual(fixture.settings.appRules, [rule])
    }

    func testLayoutOfOneWorkspaceLeavesTheOthersAlone() throws {
        let fixture = fixture()
        let context = fixture.context()
        let editor = SettingsWorkspaceEditor(context: context)
        let before = editor.workspaces
        let workspace = try XCTUnwrap(before.last)
        context.choose(LayoutType.dwindle, in: editor.layout(of: workspace))
        XCTAssertEqual(editor.workspaces.last?.layoutType, .dwindle)
        XCTAssertEqual(Array(editor.workspaces.dropLast()), Array(before.dropLast()))
        fixture.undo.undo()
        XCTAssertEqual(editor.workspaces, before)
    }

    func testLeavingADisplayAloneCanBeTakenBack() {
        let fixture = fixture()
        let side = fixture.monitors[1]
        func displays() -> SettingsDisplays {
            SettingsDisplays(monitors: fixture.monitors, settings: fixture.settings)
        }
        XCTAssertTrue(displays().isManaged(side))
        displays().setManaged(false, side, in: fixture.context())
        XCTAssertFalse(displays().isManaged(side))
        XCTAssertEqual(displays().managed.map(\.id), [fixture.monitors[0].id])
        fixture.undo.undo()
        XCTAssertTrue(displays().isManaged(side))
        XCTAssertTrue(fixture.settings.monitors.unmanaged.isEmpty)
    }

    func testTheChosenDisplayStaysChosenWhenTheDisplaysSwapNumbers() {
        let fixture = fixture(displays: ["Panel", "Panel"])
        let (first, second) = (fixture.monitors[0], fixture.monitors[1])
        func swapped(_ monitor: Monitor, with other: Monitor) -> Monitor {
            Monitor(
                id: other.id, displayId: other.displayId, frame: monitor.frame, visibleFrame: monitor.visibleFrame,
                hasNotch: monitor.hasNotch, name: monitor.name, displayUUID: monitor.displayUUID, isMain: monitor.isMain
            )
        }
        let monitors = [swapped(first, with: second), swapped(second, with: first)]
        func selected(_ monitor: Monitor?, in monitors: [Monitor]) -> String? {
            SettingsDisplays(
                monitors: monitors, settings: fixture.settings, selection: monitor.map(OutputId.init(from:))
            ).selected?.displayUUID
        }
        XCTAssertEqual(selected(first, in: monitors), first.displayUUID)
        XCTAssertEqual(selected(second, in: monitors), second.displayUUID)
        XCTAssertEqual(selected(nil, in: monitors), first.displayUUID)
        XCTAssertEqual(selected(first, in: [monitors[1]]), second.displayUUID)
        XCTAssertNil(selected(first, in: []))
    }

    func testDirectionAndOrderFollowTheChoice() {
        let fixture = fixture()
        let context = fixture.context()
        let displays = SettingsDisplays(monitors: fixture.monitors, settings: fixture.settings)
        let side = fixture.monitors[1]
        XCTAssertNil(displays.direction(of: side, in: context).value)
        context.choose(Monitor.Orientation.vertical, in: displays.direction(of: side, in: context))
        XCTAssertEqual(fixture.settings.monitors.effectiveOrientation(for: side), .vertical)
        context.choose(nil, in: displays.direction(of: side, in: context))
        XCTAssertEqual(fixture.settings.monitors.effectiveOrientation(for: side), side.autoOrientation)
        let order = fixture.monitors.reversed().map(OutputId.init(from:))
        context.choose(order, in: displays.order(in: context))
        let roles = SettingsDisplays(monitors: fixture.monitors, settings: fixture.settings)
        XCTAssertEqual(roles.role(of: side), "Main display")
        XCTAssertEqual(roles.role(of: fixture.monitors[0]), "Second display")
        fixture.undo.undo()
        XCTAssertTrue(fixture.settings.monitors.ranking.isEmpty)
    }

    func testAMoveOnTheMapIsOneStepBack() throws {
        let fixture = fixture()
        let context = fixture.context()
        let displays = SettingsDisplays(monitors: fixture.monitors, settings: fixture.settings)
        displays.resetMap(in: context)
        let settings = fixture.settings.monitors
        let before = displays.map(in: settings).settings
        XCTAssertEqual(before.map(\.gridColumn), [0, 1])
        displays.move(fixture.monitors[1].id, .left, in: context)
        XCTAssertEqual(displays.map(in: settings).settings.map(\.gridColumn), [1, 0])
        fixture.undo.undo()
        XCTAssertEqual(displays.map(in: settings).settings, before)
    }

    func testKittyDecidesUntilTheTerminalIsSetHere() {
        let fixture = fixture()
        let quake = fixture.settings.quakeTerminal
        let context = fixture.context()
        let places: [SettingsControlKey] = [.quakePosition, .quakeWidth, .quakeHeight]
        XCTAssertFalse(context.isRelevant(.quakeOwnPlace))
        XCTAssertTrue(places.allSatisfy(context.isRelevant))
        quake.provider = .kitty
        XCTAssertTrue(context.isRelevant(.quakeOwnPlace))
        XCTAssertFalse(places.contains(where: context.isRelevant))
        guard case let .toggle(own) = context.value(of: .quakeOwnPlace) else { return XCTFail("No switch") }
        context.change(own) { own.write(true) }
        XCTAssertEqual(quake.kitty.placement, .defaultOverride)
        XCTAssertTrue(places.allSatisfy(context.isRelevant))
        guard case let .number(width, range, _) = context.value(of: .quakeWidth) else { return XCTFail("No width") }
        context.change(width) { width.write(range.range.lowerBound) }
        XCTAssertEqual(quake.kitty.placement?.widthPercent, range.range.lowerBound)
        XCTAssertNil(quake.foot.placement)
        fixture.undo.undo()
        fixture.undo.undo()
        XCTAssertNil(quake.kitty.placement)
    }

    func testAnotherShellDropsTheProgramChosenForTheOldOne() {
        let fixture = fixture()
        let context = fixture.context()
        fixture.settings.launcher.shellExecutable = "/opt/homebrew/bin/fish"
        guard case let .choice(shell, labels) = context.value(of: .launcherShell) else { return XCTFail("No shell") }
        let before = fixture.settings.launcher
        context.choose(labels.indices.first { $0 != shell.value } ?? 0, in: shell)
        XCTAssertNotEqual(fixture.settings.launcher.shell, before.shell)
        XCTAssertEqual(fixture.settings.launcher.shellExecutable, "")
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.launcher, before)
    }
}
