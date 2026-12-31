// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
@testable import OmniWM
import XCTest

extension CrossDisplayDragTests {
    func testSharedResizeShortcutsChangeDwindleTilesAndTabsByOneStep() throws {
        let plan = HotkeyCenter.registrationPlan(for: HotkeyBindingRegistry.defaults())
        for (key, grow) in [(kVK_ANSI_Equal, true), (kVK_ANSI_Minus, false)] {
            let chord = KeyBinding(keyCode: UInt32(key), modifiers: UInt32(optionKey))
            let commands = plan.registrations.filter { $0.binding == chord }.map(\.command)
            XCTAssertEqual(commands, [.sizing(.resizeContainerPrimarySpan(grow: grow))])
            let command = try XCTUnwrap(commands.first)
            XCTAssertEqual(command.layoutCompatibility, .shared)
            try checkDwindleResize(command, grow: grow, grouped: false)
            try checkDwindleResize(command, grow: grow, grouped: true)
        }
    }

    func testCustomDwindleResizeBindingKeepsItsLayoutAndHistory() throws {
        let chord = try XCTUnwrap(KeySymbolMapper.fromHumanReadable("Hyper+Equal"))
        let row = try XCTUnwrap(HotkeyBindingRegistry.makeBinding(id: "resizeFocusedWindow.grow", binding: chord))
        let plan = HotkeyCenter.registrationPlan(for: [row])
        XCTAssertEqual(plan.registrations.map(\.binding), [chord])
        let command = try XCTUnwrap(plan.registrations.first?.command)
        XCTAssertEqual(command, .dwindle(.resizeFocusedWindow(true)))
        XCTAssertEqual(command.layoutCompatibility, .dwindle)
        try checkDwindleResize(command, grow: true, grouped: true)
    }

    private func checkDwindleResize(_ command: HotkeyCommand, grow: Bool, grouped: Bool) throws {
        let fixture = try makeNativeFixture([.dwindle])
        let controller = fixture.controller
        let engine = fixture.dwindle
        let workspace = fixture.source
        let first = addWindow(1, to: workspace, fixture)
        fixture.manager.withEngineMutationScope(in: workspace) {
            XCTAssertTrue(engine.setPreselection(grouped ? .up : .right, in: workspace))
        }
        let second = addWindow(2, to: workspace, fixture)
        let selected = grouped ? addWindow(3, to: workspace, fixture) : first
        fixture.manager.withEngineMutationScope(in: workspace) {
            controller.dwindleLayoutHandler.applyResolvedSettings(
                controller.resolvedDwindleSettings(for: fixture.monitors[0]), to: engine
            )
            if grouped { XCTAssertTrue(engine.groupWindow(selected, into: second, in: workspace)) }
            engine.setSelectedNode(engine.findNode(for: selected, in: workspace), in: workspace)
        }
        XCTAssertTrue(fixture.manager.confirmManagedFocus(
            selected, in: workspace, onMonitor: fixture.monitors[0].id, activateWorkspaceOnMonitor: true
        ))
        controller.settings.dwindle.resizeStepPercent = 12
        let step = controller.settings.dwindle.resizeStepRatio
        XCTAssertNotEqual(controller.settings.dwindle.resizeStepPercent, controller.settings.niri.resizeStepPercent)
        fixture.layout()
        let original = engine.currentFrames(in: workspace)
        let start = try XCTUnwrap(engine.root(for: workspace)?.splitRatio)
        let members = grouped ? [second, selected] : [first]
        XCTAssertEqual(fixture.dwindleTile(selected), members)
        let handler = controller.commandHandler
        XCTAssertEqual(handler.handleHotkeyInvocation(HotkeyInvocation(command: command)), .executed)
        fixture.layout()
        let change = grouped ? -step : step
        XCTAssertEqual(engine.root(for: workspace)?.splitRatio, start + (grow ? change : -change))
        XCTAssertNotEqual(engine.currentFrames(in: workspace), original)
        XCTAssertEqual(fixture.dwindleTile(selected), members)
        XCTAssertEqual(engine.layoutHistoryCounts(in: workspace).undo, 1)
        XCTAssertEqual(handler.performCommand(.sizing(.undo)), .executed)
        fixture.layout()
        XCTAssertEqual(engine.layoutHistoryCounts(in: workspace).undo, 0)
        XCTAssertEqual(engine.currentFrames(in: workspace), original)
        XCTAssertEqual(fixture.dwindleTile(selected), members)
        XCTAssertEqual(engine.projectedActiveToken(in: workspace), selected)
    }
}
