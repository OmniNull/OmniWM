// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class WelcomePresentationTests: XCTestCase {
    func testFirstRunPresentsGetStartedAndRecordsTheFlagAfterPresentation() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }

        fixture.finishLaunchOverlay()

        let window = try XCTUnwrap(fixture.presenter.window)
        XCTAssertEqual(fixture.recorder.flagsAtPresentation, [false])
        XCTAssertTrue(fixture.runtimeState.welcomePresented)
        XCTAssertTrue(fixture.reloadedRuntimeState().welcomePresented)
        XCTAssertEqual(try fixture.view().reason, .firstRun)
        XCTAssertEqual(WelcomeReason.firstRun.primaryActionTitle, "Get Started")
        XCTAssertEqual(window.title, "Welcome to OmniWM")
        XCTAssertEqual(window.styleMask, [.titled, .closable, .resizable])
        XCTAssertEqual(window.collectionBehavior, [.moveToActiveSpace])
        XCTAssertEqual(window.contentMinSize, WelcomeView.minimumSize)
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size, WelcomeView.minimumSize)
        XCTAssertNil(fixture.delegate.monitorSetupEvaluationTask)
    }

    func testLaterRunPresentsNothingAndSchedulesTheDisplayGuideEvaluation() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true

        fixture.finishLaunchOverlay()

        XCTAssertNil(fixture.presenter.window)
        XCTAssertTrue(fixture.recorder.flagsAtPresentation.isEmpty)
        XCTAssertNotNil(fixture.delegate.monitorSetupEvaluationTask)
    }

    func testShowingTheWelcomeCancelsAQueuedEvaluationAndTheEvaluatorLeavesTheGuideAlone() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true
        fixture.delegate.startMonitorSetupPresentationObservation()
        fixture.finishLaunchOverlay()
        let queued = try XCTUnwrap(fixture.delegate.monitorSetupEvaluationTask)

        fixture.reopen()

        XCTAssertTrue(queued.isCancelled)
        XCTAssertNil(fixture.delegate.monitorSetupEvaluationTask)
        fixture.evaluateDisplayGuide()
        XCTAssertEqual(fixture.settings.monitorSetupStatus, .notPresented)
        XCTAssertNotNil(fixture.delegate.monitorSetupScreenObserver)
        XCTAssertNotNil(fixture.presenter.window)
    }

    func testScreenChangeWhileTheWelcomeIsVisibleQueuesAndPresentsNoGuide() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.delegate.startMonitorSetupPresentationObservation()
        fixture.finishLaunchOverlay()

        fixture.delegate.scheduleMonitorSetupEvaluation()
        fixture.evaluateDisplayGuide()

        XCTAssertNil(fixture.delegate.monitorSetupEvaluationTask)
        XCTAssertEqual(fixture.settings.monitorSetupStatus, .notPresented)
        XCTAssertNotNil(fixture.delegate.monitorSetupScreenObserver)
    }

    func testClosingTheFirstRunWelcomeSchedulesTheEvaluation() throws {
        for close in [Fixture.Close.primaryButton, .escape, .closeButton] {
            let fixture = Fixture()
            defer { fixture.cleanup() }
            fixture.finishLaunchOverlay()

            try fixture.close(close)

            XCTAssertNil(fixture.presenter.window, "\(close)")
            XCTAssertNotNil(fixture.delegate.monitorSetupEvaluationTask, "\(close)")
        }
    }

    func testClosingAReopenedWelcomeReschedulesTheEvaluation() throws {
        for close in [Fixture.Close.primaryButton, .escape, .closeButton] {
            let fixture = Fixture()
            defer { fixture.cleanup() }
            fixture.runtimeState.welcomePresented = true
            fixture.finishLaunchOverlay()

            fixture.reopen()
            try fixture.close(close)

            XCTAssertNil(fixture.presenter.window, "\(close)")
            XCTAssertNotNil(fixture.delegate.monitorSetupEvaluationTask, "\(close)")
        }
    }

    func testSettingsButtonsKeepTheWelcomeOpenAndTheGuideWaitsUntilItCloses() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.finishLaunchOverlay()

        try fixture.view().onOpenSettings(.styles)
        try fixture.view().onOpenSettings(.hotkeys)
        fixture.delegate.scheduleMonitorSetupEvaluation()

        XCTAssertNotNil(fixture.presenter.window)
        XCTAssertEqual(fixture.recorder.routes, [
            .init(section: .styles, welcomeVisible: true),
            .init(section: .hotkeys, welcomeVisible: true)
        ])
        XCTAssertNotNil(fixture.delegate.monitorSetupScreenObserver)
        XCTAssertNil(fixture.delegate.monitorSetupEvaluationTask)
        XCTAssertEqual(fixture.settings.monitorSetupStatus, .notPresented)

        try fixture.close(.primaryButton)

        XCTAssertNil(fixture.presenter.window)
        XCTAssertNotNil(fixture.delegate.monitorSetupEvaluationTask)
    }

    func testAScreenChangeQueuedAfterTheObservationStopsSchedulesNothing() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true
        fixture.finishLaunchOverlay()

        fixture.delegate.stopMonitorSetupPresentationObservation()
        fixture.delegate.scheduleMonitorSetupEvaluation()

        XCTAssertNil(fixture.delegate.monitorSetupScreenObserver)
        XCTAssertNil(fixture.delegate.monitorSetupEvaluationTask)
        XCTAssertEqual(fixture.settings.monitorSetupStatus, .notPresented)
    }

    func testMenuReopenShowsDoneWithoutChangingTheFlag() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let model = StatusMenuModel(settings: fixture.settings, controller: fixture.controller)
        fixture.controller.commandHandler.openWelcome = { [unowned fixture] in fixture.reopen() }

        model.openWelcome()

        XCTAssertEqual(try fixture.view().reason, .reopened)
        XCTAssertEqual(WelcomeReason.reopened.primaryActionTitle, "Done")
        XCTAssertFalse(fixture.runtimeState.welcomePresented)
        try fixture.close(.primaryButton)
        XCTAssertFalse(fixture.runtimeState.welcomePresented)
        XCTAssertNil(fixture.delegate.monitorSetupEvaluationTask)
    }

    func testMenuClickWhileTheFirstRunWelcomeIsOpenKeepsGetStartedAndItsGuideBehavior() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.finishLaunchOverlay()
        let window = try XCTUnwrap(fixture.presenter.window)

        fixture.reopen()

        XCTAssertIdentical(fixture.presenter.window, window)
        XCTAssertEqual(fixture.recorder.flagsAtPresentation, [false, true])
        XCTAssertEqual(try fixture.view().reason, .firstRun)
        try fixture.close(.primaryButton)
        XCTAssertNotNil(fixture.delegate.monitorSetupEvaluationTask)
    }

    func testChangingPresetsPersistsTheNewShortcutsAndCanBeUndone() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }

        fixture.controller.observeConfirmedSettingsEdits()
        let manager = fixture.controller.workspaceManager
        let workspaceName = try XCTUnwrap(fixture.settings.workspaces.configurations.first?.name)
        let workspace = try XCTUnwrap(manager.workspaceId(for: workspaceName, createIfMissing: true))
        let defaultLeft = try XCTUnwrap(HotkeyBindingRegistry.defaultBinding(for: "focus.left"))
        let tilingLeft = try XCTUnwrap(WelcomePreset.tilingShortcuts[defaultLeft.id])

        let first = WelcomeSetup(settings: fixture.settings)
        first.select(.tiling)
        XCTAssertTrue(first.apply(), first.errorMessage ?? "")
        XCTAssertEqual(manager.activeLayoutKind(for: workspace), .dwindle)
        let tiling = fixture.reloadSettings()
        XCTAssertEqual(tiling.workspaces.layoutType(for: workspaceName), .dwindle)
        XCTAssertEqual(tiling.hotkeyBindings.first { $0.id == defaultLeft.id }?.binding, tilingLeft)

        let reopened = WelcomeSetup(settings: tiling)
        XCTAssertFalse(reopened.preset.replaceShortcuts)
        reopened.select(.scrolling)
        reopened.preset.replaceShortcuts = true
        XCTAssertTrue(reopened.apply(), reopened.errorMessage ?? "")
        let scrolling = fixture.reloadSettings()
        XCTAssertEqual(scrolling.workspaces.layoutType(for: workspaceName), .niri)
        XCTAssertEqual(scrolling.hotkeyBindings.first { $0.id == defaultLeft.id }?.binding, defaultLeft.binding)

        let displayName = "Writing"
        let index = try XCTUnwrap(tiling.workspaces.configurations.firstIndex { $0.name == workspaceName })
        tiling.workspaces.configurations[index].displayName = displayName
        XCTAssertTrue(reopened.undo(), reopened.errorMessage ?? "")
        let restored = fixture.reloadSettings()
        XCTAssertEqual(restored.workspaces.layoutType(for: workspaceName), .dwindle)
        XCTAssertEqual(restored.workspaces.configurations.first { $0.name == workspaceName }?.displayName, displayName)
        XCTAssertEqual(restored.hotkeyBindings.first { $0.id == defaultLeft.id }?.binding, tilingLeft)
    }

    func testReapplyingAnUnchangedPresetKeepsTheOriginalUndo() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.settings.gaps.size = 12
        fixture.settings.flushNow()

        let setup = WelcomeSetup(settings: fixture.settings)
        setup.preset.replaceShortcuts = false
        XCTAssertTrue(setup.apply(), setup.errorMessage ?? "")
        XCTAssertTrue(setup.canUndo)
        XCTAssertEqual(fixture.reloadSettings().gaps.size, 24)

        XCTAssertTrue(setup.apply(), setup.errorMessage ?? "")
        XCTAssertTrue(setup.canUndo)
        XCTAssertTrue(setup.undo(), setup.errorMessage ?? "")
        XCTAssertEqual(fixture.reloadSettings().gaps.size, 12)
    }

    func testUndoRestoresSwappedBuiltInShortcuts() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }

        let left = try XCTUnwrap(HotkeyBindingRegistry.defaultBinding(for: "focus.left"))
        let right = try XCTUnwrap(HotkeyBindingRegistry.defaultBinding(for: "focus.right"))
        fixture.settings.updateTrigger(for: left.id, newTrigger: right.binding)
        fixture.settings.updateTrigger(for: right.id, newTrigger: left.binding)
        fixture.settings.flushNow()

        let setup = WelcomeSetup(settings: fixture.reloadSettings())
        setup.select(.scrolling)
        setup.preset.replaceShortcuts = true
        XCTAssertTrue(setup.apply(), setup.errorMessage ?? "")
        let applied = fixture.reloadSettings().hotkeyBindings
        XCTAssertEqual(applied.first { $0.id == left.id }?.binding, left.binding)
        XCTAssertEqual(applied.first { $0.id == right.id }?.binding, right.binding)

        XCTAssertTrue(setup.undo(), setup.errorMessage ?? "")
        let restored = fixture.reloadSettings().hotkeyBindings
        XCTAssertEqual(restored.first { $0.id == left.id }?.binding, right.binding)
        XCTAssertEqual(restored.first { $0.id == right.id }?.binding, left.binding)
    }

    func testMouseFirstApplyAndUndoKeepPresentationDefaults() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let defaults = HotkeyBindingRegistry.defaults().filter { $0.command.isPresentationLocal }
        XCTAssertFalse(defaults.isEmpty)
        XCTAssertTrue(defaults.allSatisfy { $0.binding == .presentationDefault })

        let setup = WelcomeSetup(settings: fixture.settings)
        setup.select(.macOS)
        setup.preset.replaceShortcuts = true
        XCTAssertTrue(setup.apply(), setup.errorMessage ?? "")
        XCTAssertEqual(fixture.reloadSettings().hotkeyBindings.filter { $0.command.isPresentationLocal }, defaults)

        XCTAssertTrue(setup.undo(), setup.errorMessage ?? "")
        XCTAssertEqual(fixture.reloadSettings().hotkeyBindings.filter { $0.command.isPresentationLocal }, defaults)
    }

    func testPresetsPreserveAGlobalShortcutSharedWithOverview() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let global = try XCTUnwrap(HotkeyBindingRegistry.defaultBinding(for: "focus.left"))
        let local = try XCTUnwrap(HotkeyBindingRegistry.defaultBinding(for: "overview.nextDisplay"))
        fixture.settings.updateTrigger(for: local.id, newTrigger: global.binding)
        fixture.settings.flushNow()

        let setup = WelcomeSetup(settings: fixture.settings)
        setup.select(.macOS)
        setup.preset.replaceShortcuts = true
        XCTAssertTrue(setup.apply(), setup.errorMessage ?? "")
        let applied = fixture.reloadSettings().hotkeyBindings
        XCTAssertEqual(applied.first { $0.id == global.id }?.binding, .unassigned)
        XCTAssertEqual(applied.first { $0.id == local.id }?.binding, global.binding)

        XCTAssertTrue(setup.undo(), setup.errorMessage ?? "")
        let restored = fixture.reloadSettings().hotkeyBindings
        XCTAssertEqual(restored.first { $0.id == global.id }?.binding, global.binding)
        XCTAssertEqual(restored.first { $0.id == local.id }?.binding, global.binding)

        setup.select(.scrolling)
        XCTAssertTrue(setup.apply(), setup.errorMessage ?? "")
        let scrolling = fixture.reloadSettings().hotkeyBindings
        XCTAssertEqual(scrolling.first { $0.id == global.id }?.binding, global.binding)
        XCTAssertEqual(scrolling.first { $0.id == local.id }?.binding, global.binding)
    }

    func testUndoUsesTheCurrentHyperComposition() throws {
        let prior = try XCTUnwrap(HyperKeyModifiers(carbonMask: KeySymbolMapper.hyperModifiers))
        let fixture = Fixture()
        defer {
            fixture.cleanup()
            KeySymbolMapper.setHyperKeyModifiers(prior)
        }
        let initial = fixture.settings.hyperKeyModifiers
        let updated = try XCTUnwrap(initial.setting(UInt32(shiftKey), included: false))
        XCTAssertNotEqual(updated, initial)
        let factory = try XCTUnwrap(HotkeyBindingRegistry.defaultBinding(for: "openCommandPalette"))
        let customKey = UInt32(kVK_ANSI_Period)
        let custom = HotkeyTrigger.chord(KeyBinding(keyCode: customKey, modifiers: initial.carbonMask))
        fixture.settings.updateTrigger(for: factory.id, newTrigger: custom)
        fixture.settings.flushNow()

        let setup = WelcomeSetup(settings: fixture.settings)
        setup.select(.scrolling)
        setup.preset.replaceShortcuts = true
        XCTAssertTrue(setup.apply(), setup.errorMessage ?? "")
        XCTAssertEqual(fixture.reloadSettings().hotkeyBindings.first { $0.id == factory.id }?.binding, factory.binding)

        fixture.settings.hyperKeyModifiers = updated
        fixture.settings.flushNow()
        XCTAssertEqual(fixture.reloadSettings().hotkeyBindings.first { $0.id == factory.id }?.binding, factory.binding)

        XCTAssertTrue(setup.undo(), setup.errorMessage ?? "")
        let restored = fixture.reloadSettings()
        let expected = HotkeyTrigger.chord(KeyBinding(keyCode: customKey, modifiers: updated.carbonMask))
        XCTAssertEqual(restored.hyperKeyModifiers, updated)
        XCTAssertEqual(restored.hotkeyBindings.first { $0.id == factory.id }?.binding, expected)
    }

    func testRejectedPresetLeavesSettingsUntouched() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let url = fixture.settings.settingsFileURL
        let formula = Data("return { gaps = { size = 4 * 3 } }".utf8)
        try formula.write(to: url, options: .atomic)
        let store = fixture.reloadSettings()
        let before = store.toExport()
        let setup = WelcomeSetup(settings: store)

        XCTAssertFalse(setup.apply())
        XCTAssertNotNil(setup.errorMessage)
        XCTAssertFalse(setup.canUndo)
        XCTAssertEqual(store.toExport(), before)
        XCTAssertEqual(try Data(contentsOf: url), formula)
    }

    func testEachControlKeepsTheWelcomeOpenAndRoutesToItsSettingsSection() throws {
        XCTAssertEqual(WelcomeFeature.allCases.map(\.destination), [nil, .hotkeys, .quakeTerminal, .network])
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let sections: [SettingsSection] = [.styles, .hotkeys, .quakeTerminal, .network]

        fixture.reopen()
        for section in sections {
            try fixture.view().onOpenSettings(section)
        }

        XCTAssertNotNil(fixture.presenter.window)
        XCTAssertEqual(fixture.recorder.routes, sections.map { Fixture.Route(section: $0, welcomeVisible: true) })
    }

    func testBoundShortcutsShowTheirDisplayStringAndTryItSentence() throws {
        let bindings = HotkeyBindingRegistry.defaults()
        let menu = try displayString("openMenuAnywhere", in: bindings)
        let palette = try displayString("openCommandPalette", in: bindings)
        let quake = try displayString("toggleQuakeTerminal", in: bindings)

        XCTAssertEqual(
            content(.barMenus, bindings),
            WelcomeFeatureContent(
                shortcut: .assigned(menu),
                detail: "The Apple button on the bar opens the Apple menu, and the app name opens that app's menus. Menu Anywhere opens them at the pointer; try it in another app."
            )
        )
        XCTAssertEqual(
            content(.commandPalette, bindings),
            WelcomeFeatureContent(
                shortcut: .assigned(palette),
                detail: "Search windows, apps, files, the clipboard, app menus and OmniWM commands. Press \(palette) to try it now."
            )
        )
        XCTAssertEqual(
            content(.quakeTerminal, bindings),
            WelcomeFeatureContent(
                shortcut: .assigned(quake),
                detail: "A terminal that drops down over any app, on any Space. Choose Ghostty, Kitty or foot. Press \(quake) to try it now."
            )
        )
        XCTAssertEqual(
            content(.widgetPermissions, bindings),
            WelcomeFeatureContent(
                shortcut: nil,
                detail: "Widgets ask the first time they contact a server, and programs ask before they run. Weather and Lyrics have their own switches."
            )
        )
    }

    func testUnassignedOrMissingShortcutsShowUnassignedWithoutTryIt() throws {
        let unassigned = HotkeySettingsDisplayModel.displayString(for: HotkeyTrigger.unassigned)
        let cleared = HotkeyBindingRegistry.defaults().map { binding in
            ["openMenuAnywhere", "openCommandPalette", "toggleQuakeTerminal"].contains(binding.id)
                ? HotkeyBinding(id: binding.id, command: binding.command, trigger: .unassigned)
                : binding
        }

        for bindings in [cleared, []] {
            XCTAssertEqual(
                content(.barMenus, bindings),
                WelcomeFeatureContent(
                    shortcut: .unassigned(unassigned),
                    detail: "The Apple button on the bar opens the Apple menu, and the app name opens that app's menus. Menu Anywhere opens them at the pointer."
                )
            )
            XCTAssertEqual(
                content(.commandPalette, bindings),
                WelcomeFeatureContent(
                    shortcut: .unassigned(unassigned),
                    detail: "Search windows, apps, files, the clipboard, app menus and OmniWM commands."
                )
            )
            XCTAssertEqual(
                content(.quakeTerminal, bindings),
                WelcomeFeatureContent(
                    shortcut: .unassigned(unassigned),
                    detail: "A terminal that drops down over any app, on any Space. Choose Ghostty, Kitty or foot."
                )
            )
        }
    }

    func testDisabledQuakeKeepsItsBindingAndPointsToItsSettings() throws {
        let bindings = HotkeyBindingRegistry.defaults()
        let quake = try displayString("toggleQuakeTerminal", in: bindings)

        XCTAssertEqual(
            WelcomeFeature.quakeTerminal.content(bindings: bindings, quakeEnabled: false),
            WelcomeFeatureContent(
                shortcut: .assigned(quake),
                detail: "A terminal that drops down over any app, on any Space. Choose Ghostty, Kitty or foot. Turn it on in Quake Terminal Settings."
            )
        )
    }

    func testContentFitsTheMinimumWindowSize() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        for reason in [WelcomeReason.firstRun, .reopened] {
            for step in [WelcomeView.Step.system, .tour] {
                let view = WelcomeView(
                    settings: fixture.settings, reason: reason, initialStep: step,
                    tourBindings: { fixture.settings.hotkeyBindings }, onOpenMonitorSetup: {},
                    onOpenSettings: { _ in }, onDone: {}
                )
                let fitted = NSHostingController(rootView: view.fixedSize(horizontal: false, vertical: step == .system))
                    .sizeThatFits(in: WelcomeView.minimumSize)
                XCTAssertEqual(fitted, WelcomeView.minimumSize, "\(reason), \(step)")
            }
        }
    }

    private func content(_ feature: WelcomeFeature, _ bindings: [HotkeyBinding]) -> WelcomeFeatureContent {
        feature.content(bindings: bindings, quakeEnabled: true)
    }

    private func displayString(_ id: String, in bindings: [HotkeyBinding]) throws -> String {
        let binding = try XCTUnwrap(bindings.first { $0.id == id })
        XCTAssertFalse(binding.binding.isUnassigned, id)
        return HotkeySettingsDisplayModel.displayString(for: binding.binding)
    }
}

@MainActor
private final class Fixture {
    enum Close {
        case primaryButton
        case escape
        case closeButton
    }

    struct Route: Equatable {
        let section: SettingsSection
        let welcomeVisible: Bool
    }

    final class Recorder {
        var flagsAtPresentation: [Bool] = []
        var routes: [Route] = []
    }

    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("OmniWMWelcome-\(UUID().uuidString)", isDirectory: true)
    let recorder = Recorder()
    let runtimeState: RuntimeStateStore
    let settings: SettingsStore
    let controller: WMController
    let presenter: HostedWindowPresenter
    let delegate: AppDelegate

    init() {
        let recorder = recorder
        let runtimeState = RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false)
        let presenter = HostedWindowPresenter(ownedWindowRegistry: OwnedWindowRegistry()) { _ in
            recorder.flagsAtPresentation.append(runtimeState.welcomePresented)
        }
        self.runtimeState = runtimeState
        self.presenter = presenter
        settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config"),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: runtimeState,
            autosaveEnabled: false
        )
        controller = WMController(
            settings: settings,
            clipboardHistoryDirectory: root.appendingPathComponent("clipboard"),
            diagnosticsDirectory: root.appendingPathComponent("diagnostics"),
            ownedWindowRegistry: OwnedWindowRegistry()
        )
        delegate = AppDelegate()
        delegate.welcomeWindowController = WelcomeWindowController(presenter: presenter) { _, _, section in
            recorder.routes.append(Route(section: section, welcomeVisible: presenter.window != nil))
        }
    }

    func finishLaunchOverlay() {
        delegate.startMonitorSetupPresentationObservation()
        delegate.launchOverlayDidFinish(runtimeState: runtimeState, controller: controller)
    }

    func reopen() {
        delegate.presentWelcome(settings: settings, controller: controller, reason: .reopened)
    }

    func view() throws -> WelcomeView {
        try XCTUnwrap((presenter.window?.contentViewController as? NSHostingController<WelcomeView>)?.rootView)
    }

    func close(_ close: Close) throws {
        let window = try XCTUnwrap(presenter.window)
        switch close {
        case .primaryButton:
            try view().onDone()
        case .escape:
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
            ))
            XCTAssertTrue(window.performKeyEquivalent(with: event))
        case .closeButton:
            try XCTUnwrap(window.standardWindowButton(.closeButton)).performClick(nil)
        }
    }

    func evaluateDisplayGuide() {
        let bootstrap = AppBootstrapState()
        bootstrap.settings = settings
        bootstrap.controller = controller
        let previous = AppDelegate.sharedBootstrap
        AppDelegate.sharedBootstrap = bootstrap
        defer { AppDelegate.sharedBootstrap = previous }
        let displays = (0 ..< 2).map { index in
            let frame = CGRect(x: CGFloat(index) * 1_000, y: 0, width: 1_000, height: 900)
            return Monitor(
                id: .init(displayId: CGDirectDisplayID(index + 1)),
                displayId: CGDirectDisplayID(index + 1),
                frame: frame,
                visibleFrame: frame,
                hasNotch: false,
                name: "Display \(index + 1)"
            )
        }
        XCTAssertTrue(MonitorSetupPresentationPolicy.shouldAutomaticallyPresent(
            status: settings.monitorSetupStatus, monitors: displays, launchOverlayFinished: true
        ))
        delegate.evaluateMonitorSetupPresentation(monitors: displays)
    }

    func reloadSettings() -> SettingsStore {
        SettingsStore(
            persistence: SettingsFilePersistence(
                directory: settings.settingsFileURL.deletingLastPathComponent(),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: reloadedRuntimeState(),
            autosaveEnabled: false
        )
    }

    func reloadedRuntimeState() -> RuntimeStateStore {
        RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false)
    }

    func cleanup() {
        presenter.close()
        delegate.stopMonitorSetupPresentationObservation()
        try? FileManager.default.removeItem(at: root)
    }
}
