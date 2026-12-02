// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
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

    func testTourContentFitsTheMinimumWindowSize() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let bindings = HotkeyBindingRegistry.defaults()

        for (hotkeys, quakeEnabled) in [(bindings, true), (bindings, false), ([], true), ([], false)] {
            fixture.settings.hotkeyBindings = hotkeys
            fixture.settings.quakeTerminal.enabled = quakeEnabled
            for reason in [WelcomeReason.firstRun, .reopened] {
                let setup = WelcomeSetup(settings: fixture.settings)
                setup.step = .tour
                let view = WelcomeView(
                    setup: setup,
                    reason: reason,
                    tourBindings: { hotkeys },
                    onOpenMonitorSetup: {},
                    onOpenSettings: { _ in },
                    onDone: {}
                )
                let fitted = NSHostingController(rootView: view).sizeThatFits(in: WelcomeView.minimumSize)
                XCTAssertEqual(fitted, WelcomeView.minimumSize, "\(hotkeys.count) bindings, Quake \(quakeEnabled)")
            }
        }
    }

    func testSkipAndCloseKeepTheSettingsFileByteForByte() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let original = try Data(contentsOf: fixture.settings.settingsFileURL)
        fixture.finishLaunchOverlay()
        let setup = try fixture.view().setup
        XCTAssertEqual(setup.step, .system)
        setup.select(.tiling)
        setup.preset.animations.toggle()
        setup.skip()
        XCTAssertEqual(setup.step, .tour)
        XCTAssertFalse(setup.canUndo)
        try fixture.close(.primaryButton)
        fixture.reopen()
        XCTAssertEqual(try fixture.view().setup.step, .system)
        try fixture.close(.escape)
        XCTAssertEqual(try Data(contentsOf: fixture.settings.settingsFileURL), original)
    }

    func testEachProfilePersistsItsLayoutAndActualTourShortcutsAndCanUndo() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let settings = fixture.settings
        let original = settings.toExport()
        for profile in WelcomeProfile.allCases {
            fixture.reopen()
            let view = try fixture.view()
            let setup = view.setup
            setup.select(profile)
            setup.apply()
            XCTAssertNil(setup.errorMessage, "\(profile)")
            XCTAssertEqual(setup.step, .tour)
            XCTAssertTrue(setup.canUndo)
            let persisted = fixture.reloadSettings()
            XCTAssertEqual(persisted.toExport(), settings.toExport())
            XCTAssertEqual(persisted.workspaces.layoutType(for: "1"), profile == .scrolling ? .niri : .dwindle)
            XCTAssertEqual(persisted.workspaceBar.enabled, !profile.mouseFirst)
            if profile.mouseFirst {
                let assigned = persisted.hotkeyBindings.filter { !$0.binding.isUnassigned }
                XCTAssertEqual(
                    Set(assigned.map(\.id)),
                    ["openCommandPalette", "openMenuAnywhere", "toggleQuakeTerminal"]
                )
                for feature in [WelcomeFeature.barMenus, .commandPalette, .quakeTerminal] {
                    guard case .assigned = content(feature, view.tourBindings()).shortcut else {
                        return XCTFail("Missing tour shortcut for \(feature)")
                    }
                }
            }
            if profile == .macOS { XCTAssertEqual(persisted.gaps.size, 24) }
            if profile == .tiling {
                for (direction, key) in [("left", "H"), ("down", "J"), ("up", "K"), ("right", "L")] {
                    XCTAssertEqual(
                        persisted.hotkeyBindings.first { $0.id == "focus.\(direction)" }?.binding,
                        HotkeyTrigger.fromHumanReadable("Option+\(key)")
                    )
                }
                for index in 0 ..< 9 {
                    XCTAssertEqual(
                        persisted.hotkeyBindings.first { $0.id == "switchWorkspace.\(index)" }?.binding,
                        HotkeyTrigger.fromHumanReadable("Option+\(index + 1)")
                    )
                }
            }
            if profile == .scrolling {
                XCTAssertEqual(persisted.niri.centerFocusedColumn, .onOverflow)
                XCTAssertEqual(persisted.hotkeyBindings, original.hotkeyBindings)
            }
            setup.undo()
            XCTAssertNil(setup.errorMessage)
            XCTAssertFalse(setup.canUndo)
            XCTAssertEqual(fixture.reloadSettings().toExport(), original)
            try fixture.close(.closeButton)
        }
    }

    func testLiveApplyAndUndoPreserveCustomSettingsAndLaterEdits() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let settings = fixture.settings
        settings.workspaceBar.enabled = false
        settings.hiddenBar.enabled = false
        settings.quakeTerminal.enabled = false
        settings.workspaces.configurations[0].displayName = "Writing"
        let reusedID = settings.workspaces.configurations[0].id
        settings.workspaces.configurations.append(.init(id: reusedID, name: "10", layoutType: .niri))
        let custom = try XCTUnwrap(HotkeyTrigger.fromHumanReadable("Option+H"))
        settings.updateTrigger(for: "openMenuAnywhere", newTrigger: custom)
        settings.flushNow()
        fixture.controller.observeConfirmedSettingsEdits()
        let manager = fixture.controller.workspaceManager
        let workspace = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        fixture.reopen()
        let setup = try fixture.view().setup
        let original = settings.toExport()
        setup.select(.tiling)
        setup.preset.showBar = false
        setup.preset.animations = false
        setup.apply()
        XCTAssertNil(setup.errorMessage)
        XCTAssertFalse(fixture.controller.motionPolicy.userAnimationsEnabled)
        XCTAssertEqual(manager.activeLayoutKind(for: workspace), .dwindle)
        XCTAssertEqual(settings.workspaces.layoutType(for: "10"), .niri)
        XCTAssertEqual(settings.workspaces.configurations[0].displayName, "Writing")
        XCTAssertEqual(settings.hotkeyBindings.first { $0.id == "openMenuAnywhere" }?.binding, custom)
        XCTAssertFalse(settings.hotkeyBindings.contains { $0.id == "focus.left" && $0.binding == custom })
        XCTAssertEqual(settings.workspaceBar.enabled, false)
        settings.workspaces.configurations[0].displayName = "Notes"
        settings.borders.width = 3
        setup.undo()
        XCTAssertNil(setup.errorMessage)
        XCTAssertTrue(fixture.controller.motionPolicy.userAnimationsEnabled)
        XCTAssertEqual(manager.activeLayoutKind(for: workspace), .niri)
        var expected = original
        expected.workspaceConfigurations[0].displayName = "Notes"
        expected.borders.width = 3
        XCTAssertEqual(fixture.reloadSettings().toExport(), expected)
    }

    func testUndoKeepsAReleasedShortcutReassignedInSettings() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let store = fixture.settings
        let released = try XCTUnwrap(store.hotkeyBindings.first { $0.id == "focus.left" }?.binding)
        let setup = WelcomeSetup(settings: store)
        setup.apply()
        XCTAssertNil(setup.errorMessage)
        guard case .applied = HotkeyBindingEditor.capture(released, for: "openMenuAnywhere", settings: store) else {
            return XCTFail("The mouse-first preset must free the old focus shortcut")
        }

        setup.undo()

        XCTAssertNil(setup.errorMessage)
        let reloaded = fixture.reloadSettings()
        XCTAssertEqual(reloaded.hotkeyBindings.filter { $0.binding.conflicts(with: released) }.map(\.id), [
            "openMenuAnywhere"
        ])
    }

    func testUndoRestoresTheGapEditedAfterOpeningWelcome() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.reopen()
        let setup = try fixture.view().setup
        fixture.settings.gaps.size = 18
        fixture.settings.flushNow()

        setup.apply()
        XCTAssertNil(setup.errorMessage)
        XCTAssertEqual(fixture.reloadSettings().gaps.size, 24)

        setup.undo()
        XCTAssertNil(setup.errorMessage)
        XCTAssertEqual(fixture.reloadSettings().gaps.size, 18)
    }

    func testMouseFirstKeepsACustomShortcutThatMatchesTheTilingPreset() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let store = fixture.settings
        let custom = try XCTUnwrap(HotkeyTrigger.fromHumanReadable("Option+H"))
        guard case .applied = HotkeyBindingEditor.capture(custom, for: "focus.left", settings: store)
        else { return XCTFail("The tiling shortcut must be available for manual assignment") }

        let setup = WelcomeSetup(settings: store)
        setup.apply()

        XCTAssertNil(setup.errorMessage)
        XCTAssertEqual(fixture.reloadSettings().hotkeyBindings.first { $0.id == "focus.left" }?.binding, custom)
    }

    func testUndoRestoresTheLayoutOfAWorkspaceRenamedAfterApply() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let store = fixture.settings
        let workspaceID = store.workspaces.configurations[0].id
        store.workspaces.defaultLayoutType = .dwindle
        let setup = WelcomeSetup(settings: store)
        setup.apply()
        XCTAssertNil(setup.errorMessage)
        XCTAssertEqual(store.workspaces.configurations[0].layoutType, .defaultLayout)
        store.workspaces.configurations[0].name = "10"
        store.flushNow()

        setup.undo()

        XCTAssertNil(setup.errorMessage)
        let restored = try XCTUnwrap(fixture.reloadSettings().workspaces.configurations.first { $0.id == workspaceID })
        XCTAssertEqual(restored.name, "10")
        XCTAssertEqual(restored.layoutType, .niri)
    }

    func testUndoRestoresHyperShortcutsInTheCurrentComposition() throws {
        defer { KeySymbolMapper.setHyperKeyModifiers(.default) }
        let hyper = try XCTUnwrap(HyperKeyModifiers.fromHumanReadable("Control+Option+Command"))
        for (claimedBeforeApply, claimedAfterApply) in [(false, false), (true, false), (false, true)] {
            let fixture = Fixture()
            defer { fixture.cleanup() }
            let store = fixture.settings
            let original = try XCTUnwrap(store.hotkeyBindings.first { $0.id == "openSettings" }?.binding.chordBinding)
            XCTAssertEqual(original.modifiers, HyperKeyModifiers.default.carbonMask)
            let restored = HotkeyTrigger.chord(KeyBinding(keyCode: original.keyCode, modifiers: hyper.carbonMask))
            if claimedBeforeApply {
                guard case .applied = HotkeyBindingEditor.capture(restored, for: "openMenuAnywhere", settings: store)
                else { return XCTFail("The future Hyper shortcut must be free before applying the preset") }
            }
            let setup = WelcomeSetup(settings: store)
            setup.apply()
            XCTAssertNil(setup.errorMessage)
            XCTAssertEqual(store.hotkeyBindings.first { $0.id == "openSettings" }?.binding, .unassigned)

            store.hyperKeyModifiers = hyper
            if claimedAfterApply {
                guard case .applied = HotkeyBindingEditor.capture(restored, for: "openMenuAnywhere", settings: store)
                else { return XCTFail("The new Hyper shortcut must be free to reassign") }
            }

            setup.undo()

            XCTAssertNil(setup.errorMessage)
            let persisted = fixture.reloadSettings()
            XCTAssertEqual(persisted.hyperKeyModifiers, hyper)
            XCTAssertEqual(
                persisted.hotkeyBindings.filter { $0.binding.conflicts(with: restored) }.map(\.id),
                [claimedBeforeApply || claimedAfterApply ? "openMenuAnywhere" : "openSettings"]
            )
            XCTAssertFalse(persisted.hotkeyBindings
                .contains { $0.id == "openSettings" && $0.binding == .chord(original) })
        }
    }

    func testUndoClearsAPresetShortcutAfterHyperChanges() throws {
        defer { KeySymbolMapper.setHyperKeyModifiers(.default) }
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let store = fixture.settings
        store.updateTrigger(for: "openSettings", newTrigger: .unassigned)
        let setup = WelcomeSetup(settings: store)
        setup.select(.scrolling)
        setup.preset.showBar = false
        setup.apply()
        XCTAssertNil(setup.errorMessage)

        let hyper = try XCTUnwrap(HyperKeyModifiers.fromHumanReadable("Control+Option+Command"))
        store.hyperKeyModifiers = hyper
        XCTAssertEqual(
            store.hotkeyBindings.first { $0.id == "openSettings" }?.binding.chordBinding?.modifiers,
            hyper.carbonMask
        )

        setup.undo()

        XCTAssertNil(setup.errorMessage)
        let persisted = fixture.reloadSettings()
        XCTAssertEqual(persisted.hyperKeyModifiers, hyper)
        XCTAssertEqual(persisted.hotkeyBindings.first { $0.id == "openSettings" }?.binding, .unassigned)
    }

    func testApplyAndUndoAfterTOMLMigrationPreservePaletteModesAndPendingEdits() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let directory = fixture.root.appendingPathComponent("migration")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let toml = directory.appendingPathComponent("settings.toml")
        let original = Data("""
        schemaVersion = 5
        [gaps]
        size = 18
        [commandPalette]
        disabledModes = ["commands"]
        """.utf8)
        try original.write(to: toml)
        let settings = TOMLImportLaunch.loadSettings(configDirectory: directory, runtimeState: fixture.runtimeState)
        XCTAssertNil(settings.configNotice)
        XCTAssertNotNil(settings.tomlImportNotice)
        XCTAssertEqual(settings.commandPalette.disabledModes, [.commands])

        let setup = WelcomeSetup(settings: settings)
        settings.borders.width = 3
        setup.apply()
        XCTAssertNil(setup.errorMessage)
        XCTAssertEqual(settings.gaps.size, 24)
        XCTAssertEqual(settings.borders.width, 3)

        setup.undo()
        XCTAssertNil(setup.errorMessage)
        let reloaded = TOMLImportLaunch.loadSettings(configDirectory: directory, runtimeState: fixture.runtimeState)
        XCTAssertNil(reloaded.tomlImportNotice)
        XCTAssertEqual(reloaded.gaps.size, 18)
        XCTAssertEqual(reloaded.borders.width, 3)
        XCTAssertEqual(reloaded.commandPalette.disabledModes, [.commands])
        XCTAssertEqual(try Data(contentsOf: toml), original)
    }

    func testFormulaAndExternalEditFailuresPreserveFileAndUndo() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let url = fixture.settings.settingsFileURL
        let formula = Data("return { gaps = { size = 4 * 3 } }".utf8)
        try formula.write(to: url, options: .atomic)
        let store = fixture.reloadSettings()
        let setup = WelcomeSetup(settings: store)
        var applied = 0
        store.onConfirmedSettingsEdit = { applied += 1 }
        setup.step = .preferences
        setup.apply()
        XCTAssertNotNil(setup.errorMessage)
        XCTAssertEqual(setup.step, .preferences)
        XCTAssertFalse(setup.canUndo)
        XCTAssertEqual(applied, 0)
        XCTAssertEqual(store.gaps.size, 12)
        XCTAssertEqual(try Data(contentsOf: url), formula)

        setup.select(.rectangle)
        setup.apply()
        XCTAssertNil(setup.errorMessage)
        XCTAssertTrue(setup.canUndo)
        XCTAssertEqual(applied, 1)
        XCTAssertEqual(fixture.reloadSettings().toExport(), store.toExport())
        let saved = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(saved.contains("4 * 3"))
        let external = Data((saved + "\n-- Edited outside OmniWM").utf8)
        try external.write(to: url, options: .atomic)
        setup.undo()
        XCTAssertNotNil(setup.errorMessage)
        XCTAssertTrue(setup.canUndo)
        XCTAssertEqual(setup.step, .tour)
        XCTAssertEqual(applied, 1)
        XCTAssertEqual(store.workspaces.defaultLayoutType, .dwindle)
        XCTAssertEqual(try Data(contentsOf: url), external)
    }

    func testApplyRejectsASettingsTableUsedToCalculateAnotherSetting() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let url = fixture.settings.settingsFileURL
        let source = Data("""
        local settings = { gaps = { size = 12 }, borders = { width = 1 } }
        settings.borders.width = settings.gaps.size / 4
        return settings
        """.utf8)
        try source.write(to: url, options: .atomic)
        let store = fixture.reloadSettings()
        let before = store.toExport()
        XCTAssertEqual(store.gaps.size, 12)
        XCTAssertEqual(store.borders.width, 3)

        let setup = WelcomeSetup(settings: store)
        setup.step = .preferences
        setup.apply()

        XCTAssertNotNil(setup.errorMessage)
        XCTAssertFalse(setup.canUndo)
        XCTAssertEqual(setup.step, .preferences)
        XCTAssertEqual(store.toExport(), before)
        XCTAssertEqual(try Data(contentsOf: url), source)
    }

    func testPaletteReopensTheSameGuideAndMonitorHandoffKeepsUndoAvailable() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.controller.commandHandler.openWelcome = { [unowned fixture] in fixture.reopen() }
        let commands = CommandPaletteSearch.buildCommandItems(from: fixture.controller)
        let command = try XCTUnwrap(CommandPaletteSearch.filterCommandItems(commands, query: "setup")
            .first { $0.id == "openWelcome" })
        XCTAssertEqual(command.spec.visibility, .unassignable)
        XCTAssertEqual(fixture.controller.commandHandler.performCommand(command.spec.command), .executed)
        let view = try fixture.view()
        XCTAssertEqual(view.reason, .reopened)
        view.setup.apply()
        fixture.reopen()
        XCTAssertIdentical(try fixture.view().setup, view.setup)
        view.onOpenMonitorSetup()
        XCTAssertEqual(fixture.recorder.monitorSetups, 1)
        XCTAssertTrue(view.setup.canUndo)
        XCTAssertEqual(fixture.settings.monitorSetupStatus, .dismissed)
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
        var monitorSetups = 0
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
        delegate.welcomeWindowController = WelcomeWindowController(
            presenter: presenter,
            showMonitorSetup: { _, _ in recorder.monitorSetups += 1 }
        ) { _, _, section in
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
