// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class TourTrialTests: XCTestCase {
    func testASingleWindowOffersFinderAndClosingDetachesTheTrial() throws {
        let desk = try makeDesk(count: 1)
        var endings: [Bool] = []
        let trial = desk.begin(.together) { endings.append($0) }
        XCTAssertEqual(trial.step, .needWindow)
        trial.finish(true)
        XCTAssertTrue(endings.isEmpty)
        trial.finish(false)
        trial.finish(false)
        XCTAssertEqual(endings, [false])
        XCTAssertNil(trial.card)
        XCTAssertNil(desk.controller.onTourCommand)
        XCTAssertNil(desk.controller.surfaceReconciler.onSceneApplied)
    }

    func testJoinTabsAndSeparateOnlyCompleteOnRealChanges() throws {
        let desk = try makeDesk()
        var endings: [Bool] = []
        let trial = desk.begin(.together) { endings.append($0) }
        defer { trial.close() }
        XCTAssertEqual(trial.step, .join(.right))
        desk.controller.onTourCommand?()
        XCTAssertEqual(trial.step, .join(.right))
        trial.perform()
        XCTAssertEqual(trial.step, .tabs)
        trial.perform()
        XCTAssertEqual(trial.step, .separate(.left))
        trial.perform()
        XCTAssertEqual(trial.step, .done)
        trial.finish(true)
        trial.finish(false)
        XCTAssertEqual(endings, [true])
    }

    func testResizingUsesTheSelectedColumn() throws {
        let desk = try makeDesk()
        let trial = desk.begin(.columns)
        defer { trial.close() }
        XCTAssertEqual(trial.step, .grow)
        trial.perform()
        XCTAssertEqual(trial.step, .shrink)
        trial.perform()
        XCTAssertEqual(trial.step, .done)
    }

    func testSplitsMakeTabsOnTheFirstMove() throws {
        let desk = try makeDesk(splits: true)
        XCTAssertFalse(TourTrial.isAvailable(for: .columns, on: desk.controller))
        let trial = desk.begin(.together)
        defer { trial.close() }
        XCTAssertEqual(trial.step, .join(.left))
        trial.perform()
        XCTAssertEqual(trial.step, .separate(.right))
        trial.perform()
        XCTAssertEqual(trial.step, .done)
    }

    func testPortraitRowsUseUpAndDownEvenWithStackingTurnedOff() throws {
        let desk = try makeDesk(portrait: true)
        desk.controller.settings.niri.moveWindowStacksIntoColumn = false
        desk.controller.settings.hotkeysEnabled = false
        let trial = desk.begin(.together)
        defer { trial.close() }
        XCTAssertEqual(trial.step, .join(.up))
        XCTAssertEqual(trial.command, .windowMovement(.consumeOrExpelRight))
        XCTAssertNil(trial.shortcut)
        trial.perform()
        XCTAssertEqual(trial.step, .tabs)
        trial.perform()
        XCTAssertEqual(trial.step, .separate(.down))
        trial.perform()
        XCTAssertEqual(trial.step, .done)
    }

    func testPortraitRowsUseHeightForSizing() throws {
        let desk = try makeDesk(portrait: true)
        let trial = desk.begin(.columns)
        defer { trial.close() }
        XCTAssertTrue(trial.vertical)
        XCTAssertEqual(trial.step, .grow)
        trial.perform()
        XCTAssertEqual(trial.step, .shrink)
        trial.perform()
        XCTAssertEqual(trial.step, .done)
    }

    func testSwitchingToAWiderColumnDoesNotCountAsResizing() throws {
        let desk = try makeDesk()
        let controller = desk.controller
        let engine = try XCTUnwrap(controller.niriEngine)
        let last = try XCTUnwrap(engine.columns(in: desk.workspace).last)
        last.cachedWidth = desk.monitor.visibleFrame.width
        let trial = desk.begin(.columns)
        defer { trial.close() }
        try desk.focusLastColumn()
        XCTAssertEqual(trial.step, .grow)
    }

    func testChangingFocusChangesTheSuggestedMoveAndItsShortcut() throws {
        let desk = try makeDesk()
        let controller = desk.controller
        controller.hotkeys.updateBindings(controller.settings.hotkeyBindings)
        let trial = desk.begin(.together)
        defer { trial.close() }
        XCTAssertEqual(trial.step, .join(.right))
        try desk.focusLastColumn()
        XCTAssertEqual(trial.step, .join(.left))
        let binding = try XCTUnwrap(controller.settings.hotkeyBindings.first {
            $0.command == .move(.left) && !$0.binding.isUnassigned
        })
        XCTAssertEqual(trial.shortcut, binding.binding.humanReadableString)
        controller.settings.hotkeysEnabled = false
        XCTAssertNil(trial.shortcut)
        controller.settings.hotkeysEnabled = true
        controller.hotkeys.updateBindings([])
        XCTAssertNil(trial.shortcut)
        trial.perform()
        XCTAssertEqual(trial.step, .tabs)
    }

    func testFloatingFocusDoesNotMoveAWindowBehindIt() throws {
        let desk = try makeDesk()
        let controller = desk.controller
        let manager = controller.workspaceManager
        let floating = WindowToken(pid: pid_t.max, windowId: Int(pid_t.max) - desk.tokens.count - 1)
        _ = WindowAdmissionTestSupport.track(floating, in: desk.workspace, controller: controller)
        XCTAssertTrue(manager.setWindowMode(.floating, for: floating))
        let trial = desk.begin(.together)
        defer { trial.close() }
        XCTAssertTrue(manager.setManagedFocus(floating, in: desk.workspace))
        trial.perform()
        XCTAssertEqual(trial.step, .focusHere)
        XCTAssertNil(trial.command)
        try desk.focusLastColumn()
        XCTAssertEqual(trial.step, .join(.left))
    }

    func testClosingTheOtherTabDoesNotFinishTheTrial() throws {
        let desk = try makeDesk()
        let trial = desk.begin(.together)
        defer { trial.close() }
        trial.perform()
        trial.perform()
        XCTAssertEqual(trial.step, .separate(.left))
        let engine = try XCTUnwrap(desk.controller.niriEngine)
        let other = try XCTUnwrap(desk.tokens.last)
        let manager = desk.controller.workspaceManager
        manager.withEngineMutationScope { engine.removeWindow(token: other, in: desk.workspace) }
        _ = manager.removeWindow(pid: other.pid, windowId: other.windowId)
        desk.controller.surfaceReconciler.onSceneApplied?()
        XCTAssertEqual(trial.step, .needWindow)
    }

    func testDisconnectEndsTheTrialOnlyOnce() throws {
        let desk = try makeDesk()
        var endings: [Bool] = []
        let trial = desk.begin(.columns) { endings.append($0) }
        let replacement = Monitor(
            id: .init(displayId: desk.monitor.displayId + 1),
            displayId: desk.monitor.displayId + 1,
            frame: desk.monitor.frame,
            visibleFrame: desk.monitor.visibleFrame,
            hasNotch: false,
            name: "Other"
        )
        desk.controller.workspaceManager.applyMonitorConfigurationChange([replacement])
        desk.controller.surfaceReconciler.onSceneApplied?()
        XCTAssertEqual(endings, [false])
        XCTAssertNil(trial.card)
        trial.begin()
        trial.finish(true)
        XCTAssertEqual(endings, [false])
    }

    func testOnlyPartsWithObservableResultsOfferATrial() throws {
        let desk = try makeDesk()
        let controller = desk.controller
        for part in [TourPart.workspaces, .switcher, .pins] {
            XCTAssertFalse(TourTrial.isAvailable(for: part, on: controller))
        }
        controller.settings.quakeTerminal.enabled = false
        XCTAssertFalse(TourTrial.isAvailable(for: .terminal, on: controller))
        controller.settings.quakeTerminal.enabled = true
        for provider in [QuakeTerminalProvider.kitty, .foot] {
            controller.settings.quakeTerminal.provider = provider
            XCTAssertFalse(TourTrial.isAvailable(for: .terminal, on: controller))
        }
        controller.settings.quakeTerminal.provider = .ghostty
        XCTAssertTrue(TourTrial.isAvailable(for: .terminal, on: controller))
        let trial = desk.begin(.terminal)
        defer { trial.close() }
        XCTAssertEqual(trial.step, .showTerminal)
        trial.perform()
        XCTAssertEqual(trial.step, .showTerminal)
    }

    func testPaletteOpeningIsEnoughIfNothingCanBeBroughtHere() throws {
        let desk = try makeDesk(count: 1)
        let palette = try desk.makePalette()
        let trial = desk.begin(.find)
        defer { trial.close() }
        XCTAssertEqual(trial.step, .openPalette)
        XCTAssertFalse(trial.hasAnotherWorkspaceWindow)
        XCTAssertEqual(trial.findStep(in: desk.workspace, palette: palette), .done)
    }

    func testBringingAWindowHereWaitsForItToLandBesideTheOriginalWindow() async throws {
        try await checkBringingAWindow(splits: false)
        try await checkBringingAWindow(splits: true)
    }

    private func checkBringingAWindow(splits: Bool) async throws {
        let desk = try makeDesk(splits: splits)
        let controller = desk.controller
        let manager = controller.workspaceManager
        let other = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        let remote = WindowToken(pid: pid_t.max - 1, windowId: Int(pid_t.max))
        _ = WindowAdmissionTestSupport.track(remote, in: other, controller: controller)
        if splits { controller.niriLayoutHandler.enableNiriLayout() }
        let engine = try XCTUnwrap(controller.niriEngine)
        manager.withEngineMutationScope {
            _ = engine.addWindow(token: remote, to: other, afterSelection: nil)
        }
        let handle = try XCTUnwrap(manager.handle(for: remote))
        let palette = try desk.makePalette()
        let item = CommandPaletteWindowItem(
            id: remote, handle: handle, title: "Notes", appName: "TextEdit", workspaceName: "2",
            isAppHidden: false, markNames: []
        )
        palette.windows = [item]
        let trial = desk.begin(.find)
        defer { trial.close() }
        XCTAssertTrue(trial.hasAnotherWorkspaceWindow)
        XCTAssertEqual(trial.step, .openPalette)
        XCTAssertEqual(trial.findStep(in: desk.workspace, palette: palette), .bring("TextEdit on workspace 2"))
        XCTAssertEqual(trial.findStep(in: desk.workspace, palette: nil), .openPalette)
        let focus = try XCTUnwrap(palette.focusSession.summonAnchor)
        XCTAssertTrue(controller.windowActionHandler.summonWindowRight(
            handle: handle, anchorToken: focus.token, anchorWorkspaceId: focus.workspaceId
        ), splits ? "Splits" : "Scrolling Columns")
        if splits { await WindowAdmissionTestSupport.drainLayoutRefreshes(controller) }
        controller.surfaceReconciler.onSceneApplied?()
        XCTAssertEqual(trial.step, .done)
    }

    func testTerminalHasToBecomeVisibleBeforeHidingCounts() {
        let initial = TourTrial.Step.showTerminal
        XCTAssertEqual(initial.terminal(visible: false), .showTerminal)
        let open = initial.terminal(visible: true)
        XCTAssertEqual(open, .hideTerminal)
        XCTAssertEqual(open.terminal(visible: true), .hideTerminal)
        XCTAssertEqual(open.terminal(visible: false), .done)
    }
}

extension TourTrialTests {
    private struct Desk {
        let controller: WMController
        let monitor: Monitor
        let workspace: WorkspaceDescriptor.ID
        let tokens: [WindowToken]

        @MainActor
        func makePalette() throws -> CommandPaletteController {
            var environment = CommandPaletteEnvironment()
            environment.frontmostApplication = { nil }
            let palette = CommandPaletteController(motionPolicy: controller.motionPolicy, environment: environment)
            _ = try XCTUnwrap(palette.beginFocusSession(wmController: controller, requestedMode: .windows))
            controller.commandPaletteController = palette
            return palette
        }

        @MainActor
        func focusLastColumn() throws {
            let engine = try XCTUnwrap(controller.niriEngine)
            let token = try XCTUnwrap(tokens.last)
            let window = try XCTUnwrap(engine.findNode(for: token, in: workspace))
            let manager = controller.workspaceManager
            var state = manager.niriViewportState(for: workspace)
            state.selectedNodeId = window.id
            state.activeColumnIndex = tokens.count - 1
            manager.updateNiriViewportState(state, for: workspace)
            _ = manager.setManagedFocus(token, in: workspace)
            controller.surfaceReconciler.onSceneApplied?()
        }

        @MainActor
        func begin(_ part: TourPart, end: @escaping @MainActor (Bool) -> Void = { _ in }) -> TourTrial {
            let trial = TourTrial(part: part, monitor: monitor, controller: controller, orderFront: { _ in }, end: end)
            trial.begin()
            return trial
        }
    }

    private func makeDesk(count: Int = 2, portrait: Bool = false, splits: Bool = false) throws -> Desk {
        let controller = InputControllerTestSupport.controller(for: self)
        controller.motionPolicy.animationsEnabled = false
        let frame = CGRect(x: 0, y: 0, width: portrait ? 800 : 1200, height: portrait ? 1200 : 800)
        let display: CGDirectDisplayID = 432
        let monitor = Monitor(
            id: .init(displayId: display),
            displayId: display,
            frame: frame,
            visibleFrame: frame,
            hasNotch: false,
            name: "Trial"
        )
        let manager = controller.workspaceManager
        manager.applyMonitorConfigurationChange([monitor])
        let name = splits ? "97" : "1"
        let workspace = try XCTUnwrap(
            splits
                ? WindowAdmissionTestSupport.workspace(named: name, layoutType: .dwindle, controller: controller)
                : manager.workspaceId(for: name, createIfMissing: true)
        )
        _ = manager.setActiveWorkspace(workspace, on: monitor.id)
        let tokens = (1 ... count).map { WindowToken(pid: pid_t.max, windowId: Int(pid_t.max) - $0) }
        let desk = Desk(controller: controller, monitor: monitor, workspace: workspace, tokens: tokens)
        if splits {
            controller.dwindleLayoutHandler.enableDwindleLayout()
            let engine = try XCTUnwrap(controller.dwindleEngine)
            for token in tokens {
                _ = WindowAdmissionTestSupport.track(token, in: workspace, controller: controller)
            }
            manager.withEngineMutationScope {
                for token in tokens { _ = engine.addWindow(token: token, to: workspace, activeWindowFrame: nil) }
                _ = engine.calculateLayout(for: workspace, screen: frame)
            }
            _ = manager.setManagedFocus(tokens[count - 1], in: workspace)
        } else {
            try addColumns(to: desk, portrait: portrait)
        }
        controller.layoutRefreshController.resetState()
        return desk
    }

    private func addColumns(to desk: Desk, portrait: Bool) throws {
        let controller = desk.controller
        controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(controller.niriEngine)
        let area = controller.niriInteractionGeometry(for: desk.monitor)
        let count = CGFloat(desk.tokens.count)
        let length = portrait ? area.workingFrame.height : area.workingFrame.width
        let span = (length - area.innerGap * (count + 1)) / count
        var windows: [NiriWindow] = []
        for token in desk.tokens {
            _ = WindowAdmissionTestSupport.track(token, in: desk.workspace, controller: controller)
            windows.append(engine.addWindow(token: token, to: desk.workspace, afterSelection: windows.last?.id))
        }
        for column in engine.columns(in: desk.workspace) {
            column.width = .fixed(span)
            column.cachedWidth = span
            column.height = .fixed(span)
            column.cachedHeight = span
        }
        let manager = controller.workspaceManager
        manager.updateNiriViewportState(
            ViewportState(activeColumnIndex: 0, viewOffset: -area.innerGap, selectedNodeId: windows[0].id),
            for: desk.workspace
        )
        _ = manager.setManagedFocus(desk.tokens[0], in: desk.workspace)
    }
}
