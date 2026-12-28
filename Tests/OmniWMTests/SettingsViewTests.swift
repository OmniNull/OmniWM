// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import Observation
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class SettingsViewTests: XCTestCase {
    func testCapsLockTapControlChangesThePolicyWithoutReplacingHyper() throws {
        _ = NSApplication.shared
        let controller = InputControllerTestSupport.controller(for: self)
        let settings = controller.settings
        settings.hotkeyBindings = []
        settings.systemHyperTrigger = .key(UInt32(kVK_CapsLock))
        settings.capsLockTapEnabled = false
        controller.updateHotkeyBindings([])
        let navigation = SettingsNavigationModel()
        let result = try XCTUnwrap(SettingsSearchIndex.results(for: "Caps Lock").first { $0.route.section == .hotkeys })
        navigation.request(result.route)
        let view = HotkeySettingsView(settings: settings, controller: controller).environment(navigation)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 720, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        // Exercise the hosted control's change handler without installing a real HID mapping.
        controller.hotkeys.hyperTrigger.configure(trigger: settings.systemHyperTrigger, capsLockRemapped: true)
        let key = CapsLockHyperMapping.f18KeyCode
        for enabled in [false, true, false] {
            settings.capsLockTapEnabled = enabled
            NSApp.updateWindows()
            host.layoutSubtreeIfNeeded()
            window.display()
            XCTAssertEqual(controller.hotkeys.hyperTrigger.handleKeyDown(key), .suppress)
            XCTAssertEqual(
                controller.hotkeys.hyperTrigger.handleKeyUp(key, timestamp: 0.1),
                enabled ? .toggleCapsLock : .suppress
            )
            XCTAssertEqual(settings.systemHyperTrigger, .key(UInt32(kVK_CapsLock)))
        }
    }

    func testAppReactivationRefreshesDiagnosticsFromGeneralSection() async {
        let root = TestTemporaryDirectory.makeProcessScoped(prefix: "SettingsViewTests")
        let settings = SettingsStore(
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
        settings.hotkeyBindings = []
        let controller = WMController(
            settings: settings,
            diagnosticsDirectory: root.appendingPathComponent("diagnostics", isDirectory: true)
        )
        let sidedHyper = KeyBinding(
            keyCode: UInt32(kVK_ANSI_1),
            modifiers: KeySymbolMapper.hyperModifiers
        ).settingSide(.left)
        let initialIssueID = "hotkey-sided-hyper:settings-initial"
        settings.hotkeyBindings = [HotkeyBinding(
            id: "settings-initial",
            command: .focusNavigation(.previous),
            binding: sidedHyper
        )]
        let initialRefresh = expectation(description: "Initial hosted diagnostics publication")
        withObservationTracking {
            _ = controller.diagnosticsIssues
        } onChange: {
            initialRefresh.fulfill()
        }
        let navigation = SettingsNavigationModel()
        navigation.section = .general
        let cornerPreferences = GlobalWindowCornerPreferences(
            operations: GlobalWindowCornerPreferences.Operations(
                copyMultiple: { [:] },
                setMultiple: { _, _ in },
                synchronize: { true },
                isForced: { _ in false }
            )
        )
        let hostingView = NSHostingView(rootView: SettingsView(
            settings: settings,
            controller: controller,
            windowCornerPreferences: cornerPreferences,
            updateCoordinator: nil,
            navigation: navigation
        ))
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 760, height: 560),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        hostingView.layoutSubtreeIfNeeded()
        await fulfillment(of: [initialRefresh], timeout: failureBound)
        XCTAssertTrue(controller.diagnosticsIssues.contains { $0.id == initialIssueID })

        let issueID = "hotkey-sided-hyper:settings-reactivation"
        XCTAssertFalse(controller.diagnosticsIssues.contains { $0.id == issueID })

        settings.hotkeyBindings = [HotkeyBinding(
            id: "settings-reactivation",
            command: .focusNavigation(.previous),
            binding: sidedHyper
        )]
        XCTAssertFalse(controller.diagnosticsIssues.contains { $0.id == issueID })

        let reactivationRefresh = expectation(description: "Reactivated hosted diagnostics publication")
        withObservationTracking {
            _ = controller.diagnosticsIssues
        } onChange: {
            reactivationRefresh.fulfill()
        }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        await fulfillment(of: [reactivationRefresh], timeout: failureBound)

        XCTAssertTrue(controller.diagnosticsIssues.contains { $0.id == issueID })
        withExtendedLifetime(window) {}
    }
}
