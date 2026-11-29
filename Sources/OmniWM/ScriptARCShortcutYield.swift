// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import ScriptARCCounters

@MainActor
func measureShortcutYield(in directory: URL) throws {
    let fixture = try ScriptARCFixture(directory: directory.appendingPathComponent("shortcut-yield"))
    try ScriptARCShortcutYield(fixture: fixture).run()
}

@MainActor
private struct ScriptARCShortcutYield {
    private struct Windows {
        let matching: [WindowToken]
        let unmatched: WindowToken
        let workspace: WorkspaceDescriptor.ID
    }

    private struct Route {
        let token: WindowToken
        let name: String
        var registered = 0
        var unregistered = 0
    }

    private static let yieldedChords = ["Option+H", "Option+L"]
    private static let keptChord = "Option+J"
    private static let bundle = "test.omniwm.shortcut-yield"

    let fixture: ScriptARCFixture

    private var controller: WMController {
        fixture.controller
    }

    private var hotkeys: HotkeyCenter {
        controller.hotkeys
    }

    private var registry: CarbonHotkeyRegistration {
        hotkeys.carbonRegistrations
    }

    func run() throws {
        let bindings = try bindings()
        let kept = Set(bindings.dropFirst(Self.yieldedChords.count).map(\.command))
        let all = Set(bindings.map(\.command))
        let windows = try prepareWindows()
        controller.focusNotificationDispatcher.notifyFocusChangesIfNeeded()

        registry.syntheticRegistrationCounts = .init()
        hotkeys.updateBindings(bindings, systemHyperTrigger: .none)
        hotkeys.start()
        defer { hotkeys.stop() }
        measureDormant(windows: windows)

        controller.windowRuleEngine.rebuild(rules: [
            AppRule(bundleId: Self.bundle, passThrough: try AppRuleShortcutPassThrough(Self.yieldedChords))
        ])
        controller.reloadRuleShortcutYields()
        precondition(registry.registeredCommands == all)

        let routes = [
            Route(token: windows.matching[0], name: "yield/focus-enter", unregistered: Self.yieldedChords.count),
            Route(token: windows.matching[1], name: "yield/focus-unchanged"),
            Route(token: windows.unmatched, name: "yield/focus-leave", registered: Self.yieldedChords.count)
        ]
        print("shortcut-yield-expect yielded=\(Self.yieldedChords.count) kept=\(kept.count)")
        for report in [false, true] {
            for route in routes {
                precondition(controller.workspaceManager.setManagedFocus(route.token, in: windows.workspace))
                registry.syntheticRegistrationCounts = .init()
                measureFocusYield(controller, token: route.token)
                if report { script_arc_report(route.name, "native/focus", 0) }
                checkRegistry(
                    route.name,
                    registered: route.registered,
                    unregistered: route.unregistered,
                    report: report
                )
                precondition(registry.registeredCommands == (route.token == windows.unmatched ? all : kept))
            }
        }
        checkRestoration(windows: windows, bindings: bindings, all: all, kept: kept)
    }

    private func prepareWindows() throws -> Windows {
        let manager = controller.workspaceManager
        let matching = [fixture.token, fixture.otherWindow]
        let unmatched = WindowToken(pid: fixture.token.pid, windowId: fixture.token.windowId + matching.count)
        guard let workspace = manager.workspace(for: fixture.token),
              matching.allSatisfy({ manager.workspace(for: $0) == workspace }),
              manager.workspace(for: unmatched) == workspace
        else {
            throw ScriptARCError("Shortcut yield needs three windows on one workspace")
        }
        for token in matching {
            precondition(manager.setManagedReplacementMetadata(
                .init(bundleId: Self.bundle, workspaceId: workspace, mode: .tiling), for: token
            ))
        }
        precondition(manager.setManagedFocus(unmatched, in: workspace))
        return Windows(matching: matching, unmatched: unmatched, workspace: workspace)
    }

    private func measureDormant(windows: Windows) {
        let manager = controller.workspaceManager
        let route = "yield/focus-dormant"
        for report in [false, true] {
            precondition(manager.setManagedFocus(windows.matching[0], in: windows.workspace))
            registry.syntheticRegistrationCounts = .init()
            measureFocusYield(controller, token: windows.matching[0])
            if report { script_arc_report(route, "native/focus", 0) }
            checkRegistry(route, registered: 0, unregistered: 0, report: report)
            precondition(manager.setManagedFocus(windows.unmatched, in: windows.workspace))
        }
    }

    private func bindings() throws -> [HotkeyBinding] {
        let commands: [HotkeyCommand] = [.focus(.left), .focus(.right), .focus(.down)]
        return try zip(Self.yieldedChords + [Self.keptChord], commands).map { text, command in
            let binding = try ScriptARCFixture.chord(text, mask: controller.settings.hyperKeyModifiers.carbonMask)
            return HotkeyBinding(id: text, command: command, binding: binding)
        }
    }

    private func checkRestoration(
        windows: Windows,
        bindings: [HotkeyBinding], all: Set<HotkeyCommand>, kept: Set<HotkeyCommand>
    ) {
        let manager = controller.workspaceManager
        let dispatcher = controller.focusNotificationDispatcher
        precondition(manager.setManagedFocus(windows.matching[0], in: windows.workspace))
        registry.syntheticRegistrationCounts = .init()
        precondition(dispatcher.notifyFocusChangesIfNeeded().focusChanged)
        checkRegistry("yield/published-enter", registered: 0, unregistered: Self.yieldedChords.count)
        precondition(registry.registeredCommands == kept)

        registry.syntheticRegistrationCounts = .init()
        hotkeys.updateBindings(bindings, systemHyperTrigger: .none, force: true)
        checkRegistry("yield/rebuild", registered: kept.count, unregistered: kept.count)
        precondition(registry.registeredCommands == kept)

        precondition(hotkeys.performKeyboardModeCommand(.togglePause))
        precondition(registry.registeredCommands.isEmpty)
        registry.syntheticRegistrationCounts = .init()
        precondition(hotkeys.performKeyboardModeCommand(.togglePause))
        checkRegistry("yield/resume", registered: kept.count, unregistered: 0)
        precondition(registry.registeredCommands == kept)

        precondition(manager.setManagedFocus(windows.unmatched, in: windows.workspace))
        registry.syntheticRegistrationCounts = .init()
        precondition(dispatcher.notifyFocusChangesIfNeeded().focusChanged)
        checkRegistry("yield/published-leave", registered: Self.yieldedChords.count, unregistered: 0)
        precondition(registry.registeredCommands == all)
    }

    private func checkRegistry(_ route: String, registered: Int, unregistered: Int, report: Bool = true) {
        let counts = registry.syntheticRegistrationCounts!
        precondition(counts.registered == registered && counts.unregistered == unregistered)
        if report {
            print("registrations/\(route) registered=\(counts.registered) unregistered=\(counts.unregistered)")
        }
    }

    @inline(never)
    private func measureFocusYield(_ controller: WMController, token: WindowToken) {
        script_arc_begin()
        controller.refreshFocusedRuleShortcutYield(for: token)
        script_arc_end()
    }
}
