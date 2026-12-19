// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import OmniWMAutomation
import OmniWMIPC
import OmniWMScriptHost
import XCTest

private extension ShellWidgetPackage {
    var logSample: (window: ContinuousClock.Instant, lines: Int) {
        (logWindowStart, logsInWindow + droppedLogs)
    }
}

extension ShellSurfaceDesktopTests {
    struct Commands {
        static let flexDenied = "omniwm.invokeFlexCommand requires a mouse click on an OmniShell surface that allows Flex commands"

        let monitor = "scratchpad toggle \(ScratchpadIndex.range.lowerBound)"
        let unknown = "unrecognized-surface-command-\(UUID())"
        let flex = "Surface Flex \(UUID())"
        let failure = Self.staleWindowAction()
        let retiredSource = Self.staleWindowAction()

        private static func staleWindowAction() -> String {
            let id = IPCWindowOpaqueID.encode(
                pid: getpid(), windowId: Int(CGWindowID.max), sessionToken: UUID().uuidString
            )
            return "window focus \(id)"
        }

        func functions(clipboardText: String) -> String {
            """
            local function clipboard(done)
                return function()
                    assert(omniwm.clipboard.copy("\(clipboardText)", done))
                end
            end
            local flexAttempts = 0
            local function invokeFlex()
                flexAttempts += 1
                local accepted, problem = pcall(omniwm.invokeFlexCommand, "\(flex)")
                if not accepted then
                    assert(string.find(tostring(problem), "\(Commands.flexDenied)", 1, true))
                end
                status = "flex-" .. tostring(flexAttempts) .. "-" .. tostring(accepted)
            end
            local function run(command, nextStatus)
                return function()
                    omniwm.run(command)
                    status = nextStatus
                end
            end
            """
        }

        var controls: String {
            """
            ui.row {
                action("monitor", run("\(monitor)", "monitor")),
                action("unknown", run("\(unknown)", "unknown")),
            },
            ui.row {
                action("failed", run("\(failure)", "failed")),
                ui.text {
                    key = "flex", text = "flex", w = 160, h = 26,
                    focusable = true, keys = { "return" }, onClick = invokeFlex, onKey = invokeFlex,
                },
            },
            ui.row {
                action("retired", run("\(retiredSource)", "retired")),
                action("clipboard-command", clipboard(function(result)
                    assert(result.ok)
                    omniwm.run("\(monitor)")
                    status = "clipboard-command"
                end)),
            },
            ui.row {
                action("workspace-next", run("switch-workspace next", "workspace-next")),
                action("flex-click", invokeFlex),
            },
            """
        }

        static func flexStatus(attempt: Int, accepted: Bool) -> String {
            "flex-\(attempt)-\(accepted)"
        }
    }

    @MainActor
    private final class CommandIntake: EventIntakeSink {
        let controller: WMController
        let received: XCTestExpectation
        private var pending: StampedIntakeEvent?
        private var result: ExternalCommandResult?

        init(controller: WMController, received: XCTestExpectation) {
            self.controller = controller
            self.received = received
        }

        func handleIntakeEvent(_ stamped: StampedIntakeEvent) {
            guard case .ipcCommand = stamped.event else {
                controller.eventInterpreter.handleIntakeEvent(stamped)
                return
            }
            XCTAssertNil(pending, "Expected exactly one command for this click")
            pending = stamped
            received.fulfill()
        }

        func forward() throws -> ExternalCommandResult {
            let stamped = try XCTUnwrap(pending)
            guard case let .ipcCommand(intake) = stamped.event else { throw ShellResourceFailure("missing_command") }
            pending = nil
            let traced = IPCCommandIntake(perform: intake.perform) { [self] outcome in
                result = outcome
                intake.completion(outcome)
            }
            controller.eventInterpreter.handleIntakeEvent(stamped.replacingEvent(with: .ipcCommand(traced)))
            return try XCTUnwrap(result)
        }
    }

    func exerciseCommands(
        _ commands: Commands, on surface: Surface, controller: WMController,
        monitor: Monitor.ID, testsKeyboard: Bool = false, flexButton: String = "flex"
    ) async throws {
        try setCommandMonitors(controller.workspaceManager, origin: monitor, window: surface.window)
        try await expectPackageCommandLog(on: surface) {
            try await rendered("monitor", on: surface) { try surface.click("monitor") }
        }
        XCTAssertEqual(controller.workspaceManager.interactionMonitorId, monitor)

        try await expectPackageCommandLog(on: surface) {
            try await rendered("unknown", on: surface) { try surface.click("unknown") }
        }

        try await expectPackageCommandLog(on: surface) {
            let queued = try await captureCommand("failed", on: surface, controller: controller)
            XCTAssertEqual(try queued.forward(), .staleWindowId)
        }
        try await exerciseFlex(
            commands.flex,
            on: surface,
            controller: controller,
            button: flexButton,
            testsKeyboard: testsKeyboard
        )
    }

    func exerciseCallbackCommand(on surface: Surface, controller: WMController) async throws {
        let monitor = try surface.screenMonitor()
        try setCommandMonitors(controller.workspaceManager, origin: monitor, window: surface.window)
        try await expectPackageCommandLog(on: surface) {
            try await rendered("clipboard-command", on: surface) { try surface.click("clipboard-command") }
        }
        XCTAssertEqual(controller.workspaceManager.interactionMonitorId, monitor)
    }

    func exerciseQueuedWorkspaceCommand(on surface: Surface, fixture: HostedManagementFixture) async throws {
        let controller = fixture.controller
        let world = fixture.world
        let originID = try surface.screenMonitor()
        let origin = try XCTUnwrap(world.monitor(byId: originID))
        let fallback = fixture.sourceMonitor.id
        XCTAssertNotEqual(originID, fallback)
        let settings = controller.settings
        settings.workspaceBar.hideEmptyWorkspaces = false
        settings.workspaces.switchWrapAround = false
        settings.slideWorkspaceSwitches = false

        let knownNames = world.workspaces.map(\.name) + settings.workspaces.configurations.map(\.name)
        let first = (knownNames.compactMap(WorkspaceIDPolicy.workspaceNumber(from:)).max() ?? 0) + 1
        let startName = String(first)
        let targetName = String(first + 1)
        settings.workspaces.configurations += [startName, targetName].map { name in
            WorkspaceConfiguration(
                name: name, monitorAssignment: .specificDisplay(OutputId(from: origin)), layoutType: .dwindle
            )
        }
        world.applySettings()
        let start = try XCTUnwrap(world.workspaceId(named: startName))
        let target = try XCTUnwrap(world.workspaceId(named: targetName))

        _ = world.setActiveWorkspace(start, on: originID)
        _ = world.setActiveWorkspace(fixture.source, on: fallback)
        _ = world.setInteractionMonitor(fallback)
        XCTAssertEqual(world.interactionMonitorId, fallback)
        XCTAssertEqual(Array(world.workspaces(on: originID).suffix(2).map(\.id)), [start, target])
        XCTAssertEqual(Array(world.workspaces(on: fallback).prefix(2).map(\.id)), [fixture.source, fixture.sourceOther])
        XCTAssertEqual(world.activeWorkspace(on: originID)?.id, start)
        XCTAssertEqual(world.activeWorkspace(on: fallback)?.id, fixture.source)

        let queued = try await captureCommand("workspace-next", on: surface, controller: controller)
        _ = world.setInteractionMonitor(fallback)
        XCTAssertEqual(world.interactionMonitorId, fallback)
        XCTAssertEqual(try queued.forward(), .executed)
        XCTAssertEqual(world.activeWorkspace(on: originID)?.id, target)
        XCTAssertEqual(world.activeWorkspace(on: fallback)?.id, fixture.source)
    }

    func expectRetiredCommand(
        on surface: Surface, controller: WMController, retire: () -> Void
    ) async throws {
        let queued = try await captureCommand("retired", on: surface, controller: controller)
        try await expectPackageCommandLog(on: surface) {
            retire()
            XCTAssertEqual(try queued.forward(), .notFound)
        }
    }

    private func captureCommand(
        _ action: String, on surface: Surface, controller: WMController
    ) async throws -> CommandIntake {
        let received = expectation(description: "The WM intake receives \(action)")
        let sink = CommandIntake(controller: controller, received: received)
        controller.eventIntake.open(sink: sink)
        defer { controller.eventIntake.close() }
        try await rendered(action, on: surface) { try surface.click(action) }
        await fulfillment(of: [received], timeout: failureBound)
        return sink
    }

    private func expectPackageCommandLog(on surface: Surface, perform: () async throws -> Void) async throws {
        let package = surface.package
        let before = await package.logSample
        try await perform()
        let id = ShellInvocation.next()
        let context = ShellFrameTraceContext(capture: id, id: id, widget: package.name, generation: package.generation)
        let begin = package.capture.request(context, .begin(joined: false))
        guard await begin.wait() else { throw ShellResourceFailure("The package mailbox closed before the log") }
        let after = await package.logSample
        let end = package.capture.request(context, .end(retired: false))
        let ended = await end.wait()
        XCTAssertTrue(ended)
        XCTAssertEqual(after.lines - (after.window == before.window ? before.lines : 0), 1, package.name)
    }

    private func exerciseFlex(
        _ command: String, on surface: Surface, controller: WMController, button: String, testsKeyboard: Bool
    ) async throws {
        defer { controller.stopConfigScript() }
        let queue = try await installFlexCommand(command, controller: controller)
        await queue.waitUntilParked()

        let initialEntries = omni_config_vm_entry_count()
        let nativeAttempt = 1
        try await rendered(Commands.flexStatus(attempt: nativeAttempt, accepted: true), on: surface) {
            try surface.click(button)
        }
        await queue.waitUntilParked()
        assertConfigVMEntries(1, since: initialEntries)

        let afterClick = omni_config_vm_entry_count()
        let lockedAttempt = nativeAttempt + 1
        do {
            controller.isLockScreenActive = true
            defer { controller.isLockScreenActive = false }
            try await expectPackageCommandLog(on: surface) {
                try await rendered(Commands.flexStatus(attempt: lockedAttempt, accepted: true), on: surface) {
                    try surface.click(button)
                }
            }
            await queue.waitUntilParked()
            assertConfigVMEntries(0, since: afterClick)
        }
        guard testsKeyboard else { return }
        let asleepAttempt = lockedAttempt + 1
        try await exerciseSleepingFlex(on: surface, controller: controller, attempt: asleepAttempt)
        await queue.waitUntilParked()
        assertConfigVMEntries(0, since: afterClick)

        let keyboardAttempt = asleepAttempt + 1
        try await rendered(Commands.flexStatus(attempt: keyboardAttempt, accepted: false), on: surface) {
            try surface.pressReturn(on: "flex")
        }
        let syntheticAttempt = keyboardAttempt + 1
        try await rendered(Commands.flexStatus(attempt: syntheticAttempt, accepted: false), on: surface) {
            try surface.click("flex", native: false)
        }
        await queue.waitUntilParked()
        assertConfigVMEntries(0, since: afterClick)
    }

    private func installFlexCommand(
        _ command: String,
        controller: WMController
    ) async throws -> ConfigScriptCallbackQueue {
        let loader = ConfigScriptLoader()
        let settings = controller.settings
        let flex = ConfigScriptController(
            fileURL: settings.settingsFileURL.deletingLastPathComponent().appendingPathComponent("init.luau"),
            settings: settings, wmController: controller
        ) { _ in }
        controller.configScript = flex
        let hyperMask = settings.hyperKeyModifiers.carbonMask
        let code = "omniwm.command('\(command)', function() end, {fromWidgets = true})"
        let evaluation = try await loader.evaluate(Data(code.utf8), hyperMask: hyperMask)
        XCTAssertTrue(flex.apply(.init(versions: [:], result: .success(evaluation)), hyperMask: hyperMask))
        return try XCTUnwrap(flex.callbackQueue)
    }

    private func exerciseSleepingFlex(
        on surface: Surface, controller: WMController, attempt: Int
    ) async throws {
        XCTAssertNil(controller.workspaceBarManager.shellHost)
        XCTAssertFalse(controller.displaysAsleep)
        let slept = expectation(description: "Controller observed display sleep")
        let woke = expectation(description: "Controller observed display wake")
        let center = NSWorkspace.shared.notificationCenter
        let observation = DisplaySleepObservation { asleep in
            controller.displaysAsleep = asleep
            (asleep ? slept : woke).fulfill()
        }
        defer {
            if controller.displaysAsleep { center.post(name: NSWorkspace.screensDidWakeNotification, object: nil) }
            withExtendedLifetime(observation) {}
        }

        center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        await fulfillment(of: [slept], timeout: failureBound)
        XCTAssertTrue(controller.displaysAsleep)
        try await expectPackageCommandLog(on: surface) {
            try await rendered(Commands.flexStatus(attempt: attempt, accepted: true), on: surface) {
                try surface.click("flex")
            }
        }

        center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        await fulfillment(of: [woke], timeout: failureBound)
        XCTAssertFalse(controller.displaysAsleep)
    }

    static func unusedMonitor(in world: WorkspaceManager) -> Monitor.ID {
        let used = Set(world.monitors.map(\.id)).union(NSScreen.screens.compactMap {
            $0.displayId.map { Monitor.ID(displayId: $0) }
        })
        var displayID = CGDirectDisplayID.max
        while used.contains(Monitor.ID(displayId: displayID)) { displayID -= 1 }
        return Monitor.ID(displayId: displayID)
    }

    private func setCommandMonitors(_ world: WorkspaceManager, origin: Monitor.ID, window: NSWindow) throws {
        let screen = try XCTUnwrap(window.screen)
        var monitors = world.monitors
        let fallback = monitors.first(where: { $0.id != origin })?.id ?? Self.unusedMonitor(in: world)
        if !monitors.contains(where: { $0.id == origin }) {
            monitors.append(Monitor(
                id: origin, displayId: origin.displayId, frame: screen.frame, visibleFrame: screen.visibleFrame,
                hasNotch: false, name: "Surface under test"
            ))
        }
        if !monitors.contains(where: { $0.id == fallback }) {
            let frame = screen.frame.offsetBy(dx: screen.frame.width, dy: 0)
            monitors.append(Monitor(
                id: fallback, displayId: fallback.displayId, frame: frame, visibleFrame: frame,
                hasNotch: false, name: "Initial interaction display"
            ))
        }
        world.applyMonitorConfigurationChange(monitors)
        _ = world.setInteractionMonitor(fallback)
        XCTAssertEqual(world.interactionMonitorId, fallback)
    }
}

extension ShellSurfaceDesktopTests.Surface {
    func pressReturn(on key: String) throws {
        let handle = try XCTUnwrap(view.layout.handle(forKey: key))
        view.focusDeclared(handle)
        XCTAssertTrue(view.declaredFocus)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: UInt16(kVK_Return)
        ))
        XCTAssertTrue(view.handleDeclaredKey(event))
    }
}
