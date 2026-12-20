// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ShellFlexCommandTests: XCTestCase {
    private let command = "Focus left"
    private let handlerFailure = "handler rejected the click"
    private let renderFailure = "render failed after the click"

    private var widgetSource: String {
        """
        function render(ctx)
            if ctx.state.broken then error("\(renderFailure)") end
            return ui.box{w=48,h=24,onClick=function(root, event)
                omniwm.invokeFlexCommand("\(command)")
                if event.shift then error("\(handlerFailure)") end
                if event.command then omniwm.invokeFlexCommand("\(command)") end
                if event.option then root.state.broken=true end
            end}
        end
        function trigger(ctx)
            omniwm.invokeFlexCommand("\(command)")
        end
        """
    }

    func testMouseAndKeyboardUseTheSameHandlerAndTheMouseAcknowledgementDoesNotWaitForFlex() async throws {
        let flex = try ConfigScriptCallbackQueueTests.Fixture(test: self)
        let blockedExecutor = DispatchQueue(label: "test.flex-command.executor")
        let generation = ConfigScriptGeneration(
            queue: DispatchSerialQueue(label: "test.flex-command.generation", target: blockedExecutor),
            store: ConfigScriptStore()
        )
        let mask = flex.controller.settings.hyperKeyModifiers.carbonMask
        let evaluation = try await generation.evaluate(Data("""
        omniwm.command("\(command)", function()
            omniwm.dispatch(omniwm.cmd.switchWorkspace("\(flex.destination)"))
        end, { fromWidgets = true })
        """.utf8), hyperMask: mask)
        flex.apply(.init(versions: [:], result: .success(evaluation)))
        let queue = try XCTUnwrap(flex.script.callbackQueue)
        await queue.waitUntilParked()

        let shell = Fixture(test: self)
        try await shell.load(widgetSource)
        shell.host.onFlexCommand = { flex.controller.enqueueWidgetFlexCommand($0) }
        let initialEntries = omni_config_vm_entry_count()
        let mouse: Fixture.Invocation
        do {
            blockedExecutor.suspend()
            defer { blockedExecutor.resume() }
            mouse = try await shell.mouse()
            XCTAssertTrue(mouse.event.grantsFlexCommand)
            XCTAssertEqual(mouse.delivery.flexCommands.map(\.name), [command])
            XCTAssertEqual(mouse.delivery.acknowledgements[shell.treeKey]?.failed, false)
            shell.host.receive(mouse.batch)
            XCTAssertTrue(queue.hasPendingWork)
            XCTAssertEqual(omni_config_vm_entry_count(), initialEntries)
            XCTAssertEqual(flex.controller.activeWorkspace()?.name, flex.origin)
        }
        await queue.waitUntilParked()
        XCTAssertEqual(flex.controller.activeWorkspace()?.name, flex.destination)
        assertConfigVMEntries(UInt64(mouse.delivery.flexCommands.count), since: initialEntries)

        let keyboard = try await shell.keyboard()
        XCTAssertEqual(keyboard.action, mouse.action)
        XCTAssertFalse(keyboard.event.grantsFlexCommand)
        XCTAssertTrue(keyboard.delivery.flexCommands.isEmpty)
        XCTAssertEqual(keyboard.delivery.acknowledgements[shell.treeKey]?.failed, true)
        XCTAssertTrue(try XCTUnwrap(keyboard.delivery.failure?.message).contains("requires a mouse click"))
    }

    func testFailedAndDuplicateHandlersDiscardTheRequestAndLaterRenderFailureKeepsIt() async throws {
        let shell = Fixture(test: self)
        try await shell.load(widgetSource)
        for (modifier, expected) in [
            (NSEvent.ModifierFlags.shift, handlerFailure),
            (.command, "at most one Flex command")
        ] {
            let result = try await shell.mouse(modifiers: modifier)
            XCTAssertEqual(result.delivery.acknowledgements[shell.treeKey]?.failed, true)
            XCTAssertTrue(try XCTUnwrap(result.delivery.failure?.message).contains(expected))
            XCTAssertTrue(result.delivery.flexCommands.isEmpty)
        }

        let result = try await shell.mouse(modifiers: .option)
        XCTAssertTrue(try XCTUnwrap(result.delivery.failure?.message).contains(renderFailure))
        XCTAssertEqual(result.delivery.flexCommands.map(\.name), [command])
        var accepted: [String] = []
        shell.host.onFlexCommand = { name in
            accepted.append(name)
            return .accepted
        }
        shell.host.receive(result.batch)
        XCTAssertEqual(accepted, [command])
    }

    func testTriggerRenderAndMouseOnAnUnlistedSurfaceCannotSubmit() async throws {
        let shell = Fixture(test: self, placement: .island)
        try await shell.load(widgetSource)
        let islandClick = try await shell.mouse()
        XCTAssertFalse(islandClick.event.grantsFlexCommand)
        XCTAssertTrue(islandClick.delivery.flexCommands.isEmpty)
        XCTAssertTrue(try XCTUnwrap(islandClick.delivery.failure?.message).contains("requires a mouse click"))

        await shell.package.receive(.trigger(name: command, value: nil))
        let trigger = try await shell.nextFailure()
        XCTAssertTrue(try XCTUnwrap(trigger.failure?.message).contains("requires a mouse click"))
        XCTAssertTrue(trigger.flexCommands.isEmpty)

        let render = Fixture(test: self)
        try await render.start("""
        function render(ctx)
            omniwm.invokeFlexCommand("\(command)")
            return ui.box{w=48,h=24}
        end
        """)
        let renderResult = try await render.nextFailure()
        XCTAssertTrue(try XCTUnwrap(renderResult.failure?.message).contains("requires a mouse click"))
        XCTAssertTrue(renderResult.flexCommands.isEmpty)
    }

    func testPausedAndRefusedSubmissionsLogWithoutIncrementingFailuresAndRetiredWidgetWorkDrops() async throws {
        let shell = Fixture(test: self)
        try await shell.load(widgetSource)
        var submitted: [String] = []
        shell.host.onFlexCommand = { name in
            submitted.append(name)
            return .notExported
        }

        let paused = try await shell.mouse()
        shell.host.setLocked(true)
        shell.host.receive(paused.batch)
        let pauseLog = try await shell.nextLog()
        XCTAssertTrue(pauseLog.contains("OmniShell is paused"))
        XCTAssertEqual(shell.state.failures, 0)
        XCTAssertTrue(submitted.isEmpty)
        shell.host.setLocked(false)

        let refusal = try await shell.mouse()
        shell.host.receive(refusal.batch)
        let refusalLog = try await shell.nextLog()
        XCTAssertTrue(refusalLog.contains(command))
        XCTAssertTrue(refusalLog.contains(try XCTUnwrap(ConfigScriptWidgetCommandAdmission.notExported.refusalReason)))
        XCTAssertEqual(shell.state.failures, 0)
        XCTAssertEqual(submitted, [command])

        let retired = try await shell.mouse()
        shell.state.generation += 1
        shell.host.receive(retired.batch)
        XCTAssertEqual(submitted, [command])
        XCTAssertEqual(shell.state.failures, 0)
    }

    func testUndeliveredMouseRequestResolvesAgainstTheCurrentFlexGeneration() async throws {
        let flex = try ConfigScriptCallbackQueueTests.Fixture(test: self)
        defer { flex.controller.stopConfigScript() }
        flex.apply(try await flex.load([
            "omniwm.command('\(command)', function() error('retired command ran') end, { fromWidgets = true })"
        ]))
        let old = try XCTUnwrap(flex.script.callbackQueue)
        await old.waitUntilParked()

        let shell = Fixture(test: self)
        try await shell.load(widgetSource)
        shell.host.onFlexCommand = { flex.controller.enqueueWidgetFlexCommand($0) }
        let posted = try await shell.mouse()
        XCTAssertEqual(posted.delivery.flexCommands.map(\.name), [command])
        XCTAssertFalse(old.hasPendingWork)

        flex.apply(try await flex.load([
            "omniwm.command('\(command)', function()",
            "    omniwm.dispatch(omniwm.cmd.switchWorkspace('\(flex.destination)'))",
            "end, { fromWidgets = true })"
        ]))
        let current = try XCTUnwrap(flex.script.callbackQueue)
        await current.waitUntilParked()
        XCTAssertTrue(old.isRetired)
        let initialEntries = omni_config_vm_entry_count()
        shell.host.receive(posted.batch)
        await current.waitUntilParked()
        assertConfigVMEntries(UInt64(posted.delivery.flexCommands.count), since: initialEntries)
        XCTAssertEqual(flex.controller.activeWorkspace()?.name, flex.destination)
        XCTAssertNil(flex.script.diagnostic)
    }

    func testOutboxEnforcesThePerWidgetPendingBoundary() async throws {
        let received = AsyncStream<[String: ShellWidgetDelivery]>.makeStream()
        let outbox = ShellWidgetOutbox { received.continuation.yield($0) }
        defer { received.continuation.finish() }
        let widget = "pending"
        let generation = 1
        let bar = ShellBarKey(monitor: .init(displayId: 95601))
        let key = ShellTreeKey(bar: bar, view: .bar)
        let commands = (0 ..< ShellWidgetOutbox.flexCommandLimit)
            .map { ShellWidgetFlexCommand(name: "\(command) \($0)") }
        for (index, command) in commands.enumerated() {
            outbox.beginInvoke(name: widget, generation: generation)
            XCTAssertTrue(outbox.canStageFlexCommand(name: widget, generation: generation))
            outbox.stageFlexCommand(
                command,
                source: .init(instance: key.instance, view: key.view),
                name: widget,
                generation: generation
            )
            outbox.finishInvoke(
                name: widget, generation: generation, key: key,
                invocationID: UInt64(index + 1), failed: false
            )
        }
        XCTAssertFalse(outbox.canStageFlexCommand(name: widget, generation: generation))
        XCTAssertTrue(outbox.canStageFlexCommand(name: "other widget", generation: generation))
        let batch = try await Fixture.next(from: received.stream) { $0[widget] != nil }
        XCTAssertEqual(batch[widget]?.flexCommands, commands)
        XCTAssertTrue(outbox.canStageFlexCommand(name: widget, generation: generation))
    }
}

extension ShellFlexCommandTests {
    func testBluetoothDeviceRowRequiresNativeClickAndWaitsForObservedState() async throws {
        for connected in [false, true] {
            let device = ShellBluetoothDevice(
                id: "A0-B1-C2-D3-E4-F5", name: "Pods", kind: "headphones", connected: connected
            )
            let snapshot = ShellBluetooth(power: true, access: "granted", devices: [device])
            let attempted = expectation(description: "one Bluetooth operation")
            let monitor = SimulatedBluetoothMonitor(value: snapshot) { id, connect in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(id, device.id)
                XCTAssertEqual(connect, !connected)
                attempted.fulfill()
            }
            let shell = Fixture(test: self, devices: ShellDevices(bluetooth: monitor))
            try await shell.load("""
            function render(ctx)
                local device = ctx.data.bluetooth.devices[1]
                return ui.text{
                    text = device.name,
                    onClick = (if device.connected then "bluetooth disconnect " else "bluetooth connect ") .. device.id
                }
            end
            """)
            let surface = try XCTUnwrap(shell.state.instances[shell.key]?.surface)
            surface.focusAxis = .horizontal
            surface.focused = surface.layout.core.rootHandle
            XCTAssertTrue(surface.handleKey(UInt16(kVK_Return), shift: false))
            let point = CGPoint(x: surface.view.bounds.midX, y: surface.view.bounds.midY)
            surface.press(at: point)
            surface.release(at: point)
            XCTAssertFalse(monitor.changingConnection)
            try shell.clickMouse()
            XCTAssertTrue(monitor.changingConnection)
            try shell.clickMouse()
            let finished = expectation(description: "connection completion delivered")
            BluetoothMonitor.radio.async {
                DispatchQueue.main.async { finished.fulfill() }
            }
            await fulfillment(of: [attempted, finished], timeout: failureBound, enforceOrder: true)
            XCTAssertFalse(monitor.changingConnection)
            XCTAssertEqual(monitor.value, snapshot)
        }
    }

    func testBluetoothCommandFromAClickHandlerOrSurfaceScriptCannotConnect() async throws {
        let device = ShellBluetoothDevice(id: "A0-B1-C2-D3-E4-F5", name: "Pods", kind: "headphones", connected: false)
        let snapshot = ShellBluetooth(power: true, access: "granted", devices: [device])
        let monitor = SimulatedBluetoothMonitor(value: snapshot) { _, _ in
            XCTFail("Script reached the Bluetooth radio")
        }
        let shell = Fixture(test: self, devices: ShellDevices(bluetooth: monitor))
        let action = "bluetooth connect \(device.id)"
        try await shell.load("""
        function render(ctx)
            return ui.text{text = "Connect", onClick = function() omniwm.run("\(action)") end}
        end
        """)
        let click = try await shell.mouse()
        XCTAssertTrue(click.event.mouseClick)
        XCTAssertEqual(click.delivery.requests.map(\.text), [action])
        shell.host.receive(click.batch)
        XCTAssertFalse(monitor.changingConnection)
        let manager = WorkspaceBarManager(
            configDirectory: FileManager.default.temporaryDirectory, motionPolicy: shell.host.resources.motion
        )
        manager.deliverSurfaceCommands(
            click.delivery.requests, widget: Fixture.name, mailbox: nil, resources: shell.host.resources,
            resolve: { _, _ in ShellCommandOrigin(monitor: shell.key.monitor, event: click.event) }
        )
        XCTAssertFalse(monitor.changingConnection)
    }

    func testDesktopSubmissionMarksNativeClicksOnBarsAndIslandsOnly() async throws {
        let url = "https://example.test/click-provenance"
        let source = """
        function render()
            return ui.box{w=48,h=24,onClick=function(_, event)
                assert(event.mouseClick == nil)
                assert(omniwm.open("\(url)"))
            end}
        end
        """
        for placement in [ShellPlacement.bar, .island] {
            let shell = Fixture(test: self, placement: placement)
            try await shell.load(source)
            let mouse = try await shell.mouse()
            let keyboard = try await shell.keyboard()
            let synthetic = try await shell.syntheticClick()
            XCTAssertEqual([mouse.event.mouseClick, keyboard.event.mouseClick, synthetic.event.mouseClick], [
                true, false, false
            ])
            for (invocation, clicked) in [(mouse, true), (keyboard, false), (synthetic, false)] {
                let request = try XCTUnwrap(invocation.delivery.serviceEffects?.desktop.first)
                guard case let .openURL(destination) = request.request.action else {
                    return XCTFail("Expected the handler's URL request")
                }
                XCTAssertEqual(destination.absoluteString, url)
                XCTAssertEqual(request.clicked, clicked)
            }
        }
    }
}

extension ShellFlexCommandTests {
    @MainActor
    private final class Fixture {
        struct Invocation {
            let batch: [String: ShellWidgetDelivery]
            let delivery: ShellWidgetDelivery
            let action: UInt32
            let event: ShellEvent
        }

        private enum FixtureError: Error {
            case unexpectedMessage
        }

        static let name = "flex-click"
        let host: ShellWidgetHost
        let state: ShellWidgetHost.WidgetState
        let package: ShellWidgetPackage
        let key: ShellBarKey
        let mailbox = AsyncStream<ShellWidgetMessage>.makeStream()
        let deliveries = AsyncStream<[String: ShellWidgetDelivery]>.makeStream()

        var treeKey: ShellTreeKey {
            ShellTreeKey(bar: key, view: .bar)
        }

        init(test: XCTestCase, placement: ShellPlacement = .bar, devices: ShellDevices = ShellDevices()) {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            key = ShellBarKey(monitor: .init(displayId: 95601), placement: placement)
            host = ShellWidgetHost(
                configDirectory: directory,
                resources: ShellResources(motion: MotionPolicy(animationsEnabled: false), devices: devices),
                resourceStore: ShellResourceStore(directory: directory.appendingPathComponent("resources")),
                world: { ShellWorldData() }, vars: { [:] }, bars: { [:] }, onLayoutChange: {}, onCommand: { _, _ in },
                onMenu: { _ in }, onPreview: { _ in }, onDrag: { _ in }, onPopoutChange: {},
                onTitleDemandChange: { _ in }
            )
            let continuation = deliveries.continuation
            package = ShellWidgetPackage(
                name: Self.name,
                generation: 1,
                outbox: ShellWidgetOutbox { continuation.yield($0) },
                store: ShellStore(directoryURL: directory.appendingPathComponent("state"))
            )
            state = ShellWidgetHost.WidgetState(
                name: Self.name,
                sourceURL: directory.appendingPathComponent("init.luau")
            )
            host.widgets[Self.name] = state
            state.package = package
            state.generation = package.generation
            state.renderedGeneration = package.generation
            state.mailbox = mailbox.continuation
            state.instances[key] = ShellWidgetHost.InstanceState()
            test.addTeardownBlock { @MainActor [package, mailbox, deliveries] in
                mailbox.continuation.finish()
                deliveries.continuation.finish()
                await package.close()
                if FileManager.default.fileExists(atPath: directory.path) {
                    try FileManager.default.removeItem(at: directory)
                }
            }
        }

        func start(_ source: String) async throws {
            let failure = await package.load(source: source)
            XCTAssertNil(failure)
            if let failure { throw failure }
            if let bluetooth = host.resources.devices.bluetooth.value {
                await package.receive(.update(ShellWidgetData(bluetooth: bluetooth)))
            }
            await package.receive(.bars([key: ShellBarData()]))
        }

        func load(_ source: String) async throws {
            try await start(source)
            let key = treeKey
            let batch = try await Self.next(from: deliveries.stream) { $0[Self.name]?.trees[key] != nil }
            host.receive(batch)
            let view = try XCTUnwrap(host.surfaceView(widget: Self.name, key: self.key, scale: 1))
            view.frame = CGRect(origin: .zero, size: try XCTUnwrap(state.instances[self.key]).size)
        }

        func mouse(modifiers: NSEvent.ModifierFlags = []) async throws -> Invocation {
            try clickMouse(modifiers: modifiers)
            return try await invokeNext()
        }

        func clickMouse(modifiers: NSEvent.ModifierFlags = []) throws {
            let surface = try XCTUnwrap(state.instances[key]?.surface)
            let bounds = surface.view.bounds
            let point = surface.view.convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil)
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 0
                ))
            }
            surface.view.mouseDown(with: try event(.leftMouseDown))
            surface.view.mouseUp(with: try event(.leftMouseUp))
        }

        func keyboard() async throws -> Invocation {
            let surface = try XCTUnwrap(state.instances[key]?.surface)
            surface.focusAxis = .horizontal
            surface.focused = surface.layout.core.rootHandle
            XCTAssertTrue(surface.handleKey(UInt16(kVK_Return), shift: false))
            return try await invokeNext()
        }

        func syntheticClick() async throws -> Invocation {
            let surface = try XCTUnwrap(state.instances[key]?.surface)
            let bounds = surface.view.bounds
            let point = CGPoint(x: bounds.midX, y: bounds.midY)
            surface.press(at: point)
            surface.release(at: point)
            return try await invokeNext()
        }

        func nextFailure() async throws -> ShellWidgetDelivery {
            let batch = try await Self.next(from: deliveries.stream) { $0[Self.name]?.failure != nil }
            return try XCTUnwrap(batch[Self.name])
        }

        func nextLog() async throws -> String {
            let message = try await Self.next(from: mailbox.stream) {
                if case .log = $0 { return true }
                return false
            }
            guard case let .log(line) = message else { throw FixtureError.unexpectedMessage }
            return line
        }

        private func invokeNext() async throws -> Invocation {
            let message = try await Self.next(from: mailbox.stream) {
                if case .invoke = $0 { return true }
                return false
            }
            guard case let .invoke(_, _, action, _, event) = message else { throw FixtureError.unexpectedMessage }
            let id = try XCTUnwrap(event.invocationID)
            let key = treeKey
            await package.receive(message)
            let batch = try await Self.next(from: deliveries.stream) {
                $0[Self.name]?.acknowledgements[key]?.invocationID == id
            }
            return Invocation(batch: batch, delivery: try XCTUnwrap(batch[Self.name]), action: action, event: event)
        }

        static func next<Value: Sendable>(
            from stream: AsyncStream<Value>, matching: @escaping @MainActor (Value) -> Bool
        ) async throws -> Value {
            let received = XCTestExpectation(description: "Expected delivery")
            let worker = Task { @MainActor in
                for await value in stream where matching(value) {
                    received.fulfill()
                    return value as Value?
                }
                return nil as Value?
            }
            let result = await XCTWaiter.fulfillment(of: [received], timeout: failureBound)
            XCTAssertEqual(result, .completed)
            if result != .completed { worker.cancel() }
            let value = await worker.value
            return try XCTUnwrap(value)
        }
    }
}
