// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Carbon
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class WindowRuleShortcutYieldTests: XCTestCase {
    private let bundle = "test.shortcut-yield.terminal"
    private let matchingTitle = "Terminal — Editor"
    private let firstText = "Option+H"
    private let secondText = "Option+L"
    private let unaffectedText = "Option+J"
    private let firstCommand: HotkeyCommand = .focus(.left)
    private let secondCommand: HotkeyCommand = .focus(.right)
    private let unaffectedCommand: HotkeyCommand = .focus(.down)

    func testFocusYieldsEveryMatchingRuleAndTitleChangeRestoresOnlyItsChords() throws {
        let controller = try makeController()
        let manager = controller.workspaceManager
        let workspace = try XCTUnwrap(controller.activeWorkspace()?.id)
        let target = addWindow(to: controller, workspace: workspace, id: 101, bundle: bundle, title: matchingTitle)
        let other = addWindow(to: controller, workspace: workspace, id: 102, bundle: "test.shortcut-yield.other")
        controller.settings.appRules = [
            try rule([firstText]),
            try rule([firstText, secondText], title: matchingTitle)
        ]
        controller.updateAppRules()
        XCTAssertTrue(controller.windowRuleEngine.compiledUserRules.isEmpty)
        XCTAssertTrue(controller.windowRuleEngine.requiresTitle(for: bundle))

        XCTAssertTrue(manager.setManagedFocus(target, in: workspace))
        assertRegistered([unaffectedCommand], in: controller)

        controller.axEventHandler.windowTitleProvider = { _ in "Terminal — Shell" }
        controller.axEventHandler.handleWindowTitleChanged(windowId: UInt32(target.windowId), pid: target.pid)
        XCTAssertEqual(manager.nativeManagedFocusToken, target)
        assertRegistered([secondCommand, unaffectedCommand], in: controller)

        XCTAssertTrue(manager.setManagedFocus(other, in: workspace))
        assertRegistered([firstCommand, secondCommand, unaffectedCommand], in: controller)
        controller.axEventHandler.windowTitleProvider = { [matchingTitle] _ in matchingTitle }
        controller.axEventHandler.handleWindowTitleChanged(windowId: UInt32(target.windowId), pid: target.pid)
        assertRegistered([firstCommand, secondCommand, unaffectedCommand], in: controller)
        XCTAssertTrue(manager.setManagedFocus(target, in: workspace))
        assertRegistered([unaffectedCommand], in: controller)
    }

    func testReloadReplacesTheYieldWithoutChangingFocusAndFailedLoadKeepsIt() async throws {
        let controller = try makeController()
        let manager = controller.workspaceManager
        let workspace = try XCTUnwrap(controller.activeWorkspace()?.id)
        let target = addWindow(to: controller, workspace: workspace, id: 103, bundle: bundle)
        XCTAssertTrue(manager.setManagedFocus(target, in: workspace))

        let file = controller.settings.settingsFileURL.deletingLastPathComponent().appendingPathComponent("init.luau")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let loader = ConfigScriptLoader()
        let script = ConfigScriptController(fileURL: file, settings: controller.settings, loader: loader) { _ in }
        script.onRulesChanged = { [weak controller] in controller?.updateAppRules() }
        defer { script.stop() }

        for (chord, expected, valid) in [
            (firstText, Set([secondCommand, unaffectedCommand]), true),
            ("Option+NotAKey", Set([secondCommand, unaffectedCommand]), false),
            (secondText, Set([firstCommand, unaffectedCommand]), true)
        ] {
            let source = "omniwm.rule { bundleId = '\(bundle)', passThrough = { '\(chord)' } }"
            try Data(source.utf8).write(to: file)
            let mask = controller.settings.hyperKeyModifiers.carbonMask
            let load = await loader.load(fileURL: file, hyperMask: mask)
            XCTAssertTrue(script.apply(load, hyperMask: mask))
            XCTAssertEqual(script.diagnostic == nil, valid)
            XCTAssertEqual(manager.nativeManagedFocusToken, target)
            assertRegistered(expected, in: controller)
        }
    }

    func testHyperChangeRetargetsTheFocusedYieldBeforeRebuildingBindings() throws {
        let controller = try makeController()
        let manager = controller.workspaceManager
        let workspace = try XCTUnwrap(controller.activeWorkspace()?.id)
        let target = addWindow(to: controller, workspace: workspace, id: 104, bundle: bundle)
        let initial = controller.settings.hyperKeyModifiers
        defer { controller.settings.hyperKeyModifiers = initial }
        controller.settings.systemHyperTrigger = .none
        let text = "Hyper+H"

        func rebuild() throws {
            let chord = try XCTUnwrap(KeySymbolMapper.fromHumanReadable(
                text, hyperMask: controller.settings.hyperKeyModifiers.carbonMask
            ))
            let binding = HotkeyBinding(id: text, command: firstCommand, binding: chord)
            controller.updateHotkeyBindings([binding], force: true)
        }

        controller.settings.appRules = [try rule([text])]
        controller.updateAppRules()
        XCTAssertTrue(manager.setManagedFocus(target, in: workspace))
        try rebuild()
        assertRegistered([], in: controller)

        let newMask = try XCTUnwrap(initial.setting(UInt32(cmdKey), included: !initial.contains(UInt32(cmdKey))))
        controller.settings.hyperKeyModifiers = newMask
        try rebuild()
        assertRegistered([], in: controller)
        XCTAssertTrue(manager.clearNativeFocusOwner())
        assertRegistered([firstCommand], in: controller)
    }

    func testAppNameMatchSurvivesCacheEvictionDuringATitleChangeAndReload() throws {
        let controller = try makeController()
        let manager = controller.workspaceManager
        let workspace = try XCTUnwrap(controller.activeWorkspace()?.id)
        let target = addWindow(to: controller, workspace: workspace, id: 105, bundle: bundle, title: matchingTitle)
        let name = "Terminal Test Application"
        _ = controller.appInfoCache.info(for: target.pid) { _ in
            .init(name: name, bundleId: bundle, icon: nil, activationPolicy: .regular)
        }
        controller.settings.appRules = [AppRule(
            bundleId: bundle, appNameSubstring: name, titleSubstring: "Terminal",
            passThrough: try AppRuleShortcutPassThrough([firstText])
        )]
        controller.updateAppRules()
        XCTAssertTrue(manager.setManagedFocus(target, in: workspace))
        let expected = Set([secondCommand, unaffectedCommand])
        assertRegistered(expected, in: controller)

        controller.appInfoCache.evict(pid: target.pid)
        controller.axEventHandler.windowTitleProvider = { _ in "Terminal — Shell" }
        controller.axEventHandler.handleWindowTitleChanged(windowId: UInt32(target.windowId), pid: target.pid)
        assertRegistered(expected, in: controller)
        controller.updateAppRules()
        assertRegistered(expected, in: controller)
    }

    private func makeController() throws -> WMController {
        let controller = InputControllerTestSupport.controller(for: self)
        controller.layoutRefreshController.suspendForLockScreen()
        let monitor = try XCTUnwrap(controller.workspaceManager.monitors.first)
        let workspace = try XCTUnwrap(controller.activeWorkspace())
        _ = controller.workspaceManager.setActiveWorkspace(workspace.id, on: monitor.id)
        let bindings = try [
            (firstText, firstCommand), (secondText, secondCommand), (unaffectedText, unaffectedCommand)
        ].map { chord, command in
            HotkeyBinding(
                id: chord, command: command,
                binding: try XCTUnwrap(KeySymbolMapper.fromHumanReadable(chord))
            )
        }
        controller.hotkeys.carbonRegistrations.syntheticRegistrationCounts = .init()
        controller.hotkeys.updateBindings(bindings, systemHyperTrigger: .none)
        controller.hotkeys.start()
        return controller
    }

    private func addWindow(
        to controller: WMController, workspace: WorkspaceDescriptor.ID, id: Int, bundle: String, title: String? = nil
    ) -> WindowToken {
        let pid = pid_t(901_000 + id)
        return controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: id),
            pid: pid, windowId: id, to: workspace,
            managedReplacementMetadata: .init(bundleId: bundle, workspaceId: workspace, mode: .tiling, title: title)
        )
    }

    private func rule(_ chords: [String], title: String? = nil) throws -> AppRule {
        AppRule(bundleId: bundle, titleSubstring: title, passThrough: try AppRuleShortcutPassThrough(chords))
    }

    private func assertRegistered(
        _ expected: Set<HotkeyCommand>, in controller: WMController, line: UInt = #line
    ) {
        XCTAssertEqual(controller.hotkeys.carbonRegistrations.registeredCommands, expected, line: line)
    }
}
