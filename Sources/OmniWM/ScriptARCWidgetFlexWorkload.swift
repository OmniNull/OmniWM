// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ScriptARCCounters

@MainActor
func measureWidgetFlex(in directory: URL) async throws {
    let fixture = try ScriptARCFixture(directory: directory, snapshotRows: 1)
    defer { fixture.script.stop() }
    let queue = try await fixture.acceptTitleScript("""
    omniwm.command("\(ScriptARCWidgetInput.command)", function() end, { fromWidgets = true })
    """)
    await queue.waitForAuditPark()
    for report in [false, true] {
        try await measurePaletteFlexControl(fixture, report: report)
        for route in ScriptARCWidgetInput.Route.allCases {
            let input = ScriptARCWidgetInput(directory: directory, route: route)
            do {
                try await input.exercise(fixture, queue: queue, route: route, report: report)
            } catch {
                await input.close()
                throw error
            }
            await input.close()
        }
    }
}

@MainActor
private func measurePaletteFlexControl(_ fixture: ScriptARCFixture, report: Bool) async throws {
    guard let command = fixture.script.acceptedCommands.first else {
        throw ScriptARCError("Missing palette callback")
    }
    script_arc_begin()
    let result = fixture.controller.enqueueConfigFunction(command.function)
    script_arc_end()
    precondition(result == .executed)
    try await fixture.finishWorker(seed: false)
    if report { script_arc_report("palette/flex-control", "native", 1) }
}

extension ShellWidgetPackage {
    fileprivate func measureWidgetMessage(_ message: ShellWidgetMessage) async {
        let counted = DispatchSemaphore(value: 0)
        DispatchQueue.main.async { counted.wait() }
        defer { counted.signal() }
        script_arc_follow_timer()
        await receive(message)
        script_arc_finish()
    }
}

@MainActor
private final class ScriptARCWidgetInput {
    enum Route: String, CaseIterable {
        case plainClick = "plain-click"
        case plainGesture = "plain-gesture"
        case flexClick = "flex-click"
        case flexFull = "flex-full"
        case flexFailedHandler = "flex-failed-handler"
        case flexRetired = "flex-retired"

        var proposesCommand: Bool {
            self != .plainClick && self != .plainGesture
        }
    }

    @MainActor
    private final class Submission {
        var result: ConfigScriptWidgetCommandAdmission?
        var count = 0
    }

    static let command = "Focus left from OmniShell"
    private static let widget = "flex-click-audit"
    private static let deliberateFailure = "flex click audit handler failed"
    private static let extent = CGSize(width: 40, height: 20)
    private static let bar = ShellBarKey(monitor: .init(displayId: 1))
    private static let key = ShellTreeKey(bar: bar, view: .bar)
    private typealias Deliveries = AsyncStream<[String: ShellWidgetDelivery]>
    private typealias Messages = AsyncStream<ShellWidgetMessage>

    private let host: ShellWidgetHost
    private let state: ShellWidgetHost.WidgetState
    private let package: ShellWidgetPackage
    private let deliveries: Deliveries
    private let source: ShellWidgetSource

    init(directory: URL, route: Route) {
        let root = directory.appendingPathComponent("widget-audit-" + route.rawValue)
        let resourceStore = ShellResourceStore(directory: root.appendingPathComponent("resources"))
        let (deliveries, collector) = Deliveries.makeStream()
        self.deliveries = deliveries
        let outbox = ShellWidgetOutbox { batch in collector.yield(batch) }
        host = ShellWidgetHost(
            configDirectory: root,
            resources: ShellResources(motion: MotionPolicy(animationsEnabled: false)),
            resourceStore: resourceStore,
            world: { ShellWorldData() },
            vars: { [:] },
            bars: { [Self.bar: ShellBarData()] },
            onLayoutChange: {}, onCommand: { _, _ in },
            onMenu: { _ in }, onPreview: { _ in }, onDrag: { _ in },
            onPopoutChange: {}, onTitleDemandChange: { _ in }
        )
        state = ShellWidgetHost.WidgetState(name: Self.widget, sourceURL: root.appendingPathComponent("init.luau"))
        package = ShellWidgetPackage(
            name: Self.widget, generation: state.generation, outbox: outbox,
            store: ShellStore(directoryURL: root.appendingPathComponent("store")),
            resourceStore: resourceStore
        )
        state.package = package
        state.instances[Self.bar] = ShellWidgetHost.InstanceState()
        host.bars[Self.bar] = ShellBarData()
        host.widgets[Self.widget] = state
        source = Self.widgetSource(route)
    }

    private static func widgetSource(_ route: Route) -> ShellWidgetSource {
        var body = route.proposesCommand ? "omniwm.invokeFlexCommand(\"\(command)\")" : "assert(event.button == 'left')"
        if route == .flexFailedHandler { body += "; error(\"\(deliberateFailure)\")" }
        let main = """
        local function click(_, event)
            \(body)
        end
        local function scroll(_, event)
            assert(event.dy > 0)
        end
        function render(ctx)
            local width = ctx.data.vars.wide and \(extent.width * 2) or \(extent.width)
            return ui.box{w = width, h = \(extent.height), onClick = click, onScroll = scroll}
        end
        """
        return ShellWidgetSource(chunk: "=flex-click-audit", main: main, modules: [])
    }

    func close() async {
        state.mailbox?.finish()
        state.mailbox = nil
        await package.close()
    }

    func exercise(
        _ fixture: ScriptARCFixture, queue: ConfigScriptCallbackQueue, route: Route, report: Bool
    ) async throws {
        if let error = await package.load(source) { throw ScriptARCError(error.message) }
        var deliveries = deliveries.makeAsyncIterator()
        await package.receive(.bars([Self.bar: ShellBarData()]))
        try await applyRenderedTree(from: &deliveries)
        if route == .plainClick { try await measureRender(from: &deliveries, report: report) }
        if route == .flexFull { await fillQueue(fixture, queue: queue) }
        do {
            try await exerciseInput(fixture, queue: queue, from: &deliveries, route: route, report: report)
        } catch {
            if route == .flexFull { await drainFullQueue(queue) }
            throw error
        }
        if route == .flexFull { await drainFullQueue(queue) }
    }

    private func exerciseInput(
        _ fixture: ScriptARCFixture, queue: ConfigScriptCallbackQueue, from deliveries: inout Deliveries.Iterator,
        route: Route, report: Bool
    ) async throws {
        let invocation = try await invokeInput(route: route, report: report)
        let batch = try await widgetDelivery(from: &deliveries, expectedInvocation: invocation)
        try validate(batch, route: route)
        guard route.proposesCommand else { return }
        if route == .flexRetired { state.generation += 1 }
        let submission = Submission()
        observeSubmission(in: fixture.controller, submission: submission)
        let logs = deliver(batch)
        try await checkSubmission(submission, fixture: fixture, queue: queue, route: route, report: report)
        try await checkWidgetLog(logs, route: route)
    }

    private func applyRenderedTree(
        from deliveries: inout Deliveries.Iterator, measureDelivery: Bool = false
    ) async throws {
        while let batch = await deliveries.next(isolation: #isolation) {
            guard let tree = batch[Self.widget]?.trees[Self.key] else {
                host.receive(batch)
                continue
            }
            if measureDelivery {
                precondition(state.instances[Self.bar]?.surface == nil)
                script_arc_begin()
            }
            host.receive(batch)
            if measureDelivery { script_arc_end() }
            precondition(state.instances[Self.bar]?.sequences[ShellWidgetView.bar.rawValue] == tree.sequence)
            return
        }
        throw ScriptARCError("Missing widget audit render")
    }

    private func measureRender(from deliveries: inout Deliveries.Iterator, report: Bool) async throws {
        await package.receive(.update(ShellWidgetData(vars: ["wide": "yes"])))
        try await applyRenderedTree(from: &deliveries)
        await package.measureWidgetMessage(.update(ShellWidgetData()))
        if report { script_arc_report("widget/plain-render", "native", 0) }
        try await applyRenderedTree(from: &deliveries, measureDelivery: true)
        if report { script_arc_report("widget/plain-delivery", "native", 0) }
        precondition(state.instances[Self.bar]?.size == Self.extent)
    }

    private func invokeInput(route: Route, report: Bool) async throws -> UInt64? {
        guard let view = host.surfaceView(widget: Self.widget, key: Self.bar, scale: 1) as? ShellSurfaceView,
              let surface = view.surface, let original = surface.onAction
        else { throw ScriptARCError("Missing widget audit surface") }
        let (messages, mailbox) = Messages.makeStream()
        state.mailbox = mailbox
        view.frame = CGRect(origin: .zero, size: Self.extent)
        let point = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        precondition(surface.hasAction(at: point))
        surface.onAction = { click in
            script_arc_begin()
            original(click)
            script_arc_end()
        }
        if route == .plainGesture {
            var event = ShellEvent(button: .none)
            event.dy = Double(Self.extent.height)
            precondition(surface.scroll(at: point, event: event, timestamp: 0))
        } else {
            try Self.mouseClick(in: view, at: point)
        }
        if report, route == .plainClick || route == .plainGesture {
            script_arc_report(route == .plainClick ? "widget/ingress-click" : "widget/ingress-gesture", "native", 0)
        }
        state.instances[Self.bar]?.surface = nil
        mailbox.finish()
        var traffic = messages.makeAsyncIterator()
        guard let action = await traffic.next() else {
            throw ScriptARCError("Missing widget " + route.rawValue + " input")
        }
        guard await traffic.next() == nil else {
            throw ScriptARCError("More than one widget " + route.rawValue + " input")
        }
        let invocation: UInt64?
        if route == .plainGesture {
            guard case .gesture = action else { throw ScriptARCError("Missing widget gesture") }
            invocation = nil
        } else {
            guard case let .invoke(_, _, _, _, event) = action, let id = event.invocationID else {
                throw ScriptARCError("Missing widget click")
            }
            invocation = id
        }
        await package.measureWidgetMessage(action)
        if report {
            let phase = route.proposesCommand ? "widget/worker-" : "widget/"
            script_arc_report(phase + route.rawValue, "widget/plain-click", 0)
        }
        return invocation
    }

    private static func mouseClick(in view: ShellSurfaceView, at point: CGPoint) throws {
        let location = view.convert(point, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { throw ScriptARCError("Could not construct native widget click") }
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
    }

    private func widgetDelivery(
        from deliveries: inout Deliveries.Iterator, expectedInvocation: UInt64?
    ) async throws -> [String: ShellWidgetDelivery] {
        while let batch = await deliveries.next(isolation: #isolation) {
            if let ack = batch[Self.widget]?.acknowledgements[Self.key],
               expectedInvocation == nil || ack.invocationID == expectedInvocation
            {
                return batch
            }
            host.receive(batch)
        }
        throw ScriptARCError("Missing widget acknowledgement")
    }

    private func validate(_ batch: [String: ShellWidgetDelivery], route: Route) throws {
        guard let result = batch[Self.widget], let ack = result.acknowledgements[Self.key] else {
            throw ScriptARCError("Missing widget acknowledgement")
        }
        let failed = route == .flexFailedHandler
        precondition(ack.failed == failed)
        precondition(result.failure?.message.contains(Self.deliberateFailure) == (failed ? true : nil))
        let commands = route.proposesCommand && !failed ? [Self.command] : []
        precondition(result.flexCommands.map(\.name) == commands)
    }

    private func fillQueue(_ fixture: ScriptARCFixture, queue: ConfigScriptCallbackQueue) async {
        await fixture.holdInFlight(Self.command)
        while queue.hasCapacity { fixture.enqueue(Self.command) }
        precondition(queue.hasPendingWork && !queue.isParked)
    }

    private func drainFullQueue(_ queue: ConfigScriptCallbackQueue) async {
        script_arc_release_entry()
        await queue.waitForAuditPark()
        script_arc_finish_entry()
    }

    private func deliver(_ batch: [String: ShellWidgetDelivery]) -> Messages {
        let (messages, mailbox) = Messages.makeStream()
        state.mailbox = mailbox
        host.receive(batch)
        mailbox.finish()
        return messages
    }

    private func checkWidgetLog(_ messages: Messages, route: Route) async throws {
        var iterator = messages.makeAsyncIterator()
        let message = await iterator.next()
        if route == .flexFull {
            guard case let .log(line)? = message else {
                throw ScriptARCError("Missing full-queue widget log")
            }
            let extra = await iterator.next()
            precondition(line.contains(Self.command) && extra == nil)
            precondition(state.failures == 0 && state.lastFailure == nil)
        } else {
            precondition(message == nil)
        }
    }

    private func observeSubmission(in controller: WMController, submission: Submission) {
        script_arc_begin()
        script_arc_end()
        host.onFlexCommand = { [weak controller] name in
            script_arc_begin()
            let outcome = controller?.enqueueWidgetFlexCommand(name) ?? .unavailable
            script_arc_end()
            submission.count += 1
            submission.result = outcome
            return outcome
        }
    }

    private func checkSubmission(
        _ submission: Submission, fixture: ScriptARCFixture, queue: ConfigScriptCallbackQueue, route: Route,
        report: Bool
    ) async throws {
        let accepted = route == .flexClick
        switch route {
        case .flexClick:
            precondition(submission.count == 1 && submission.result == .accepted && queue.hasPendingWork)
            try await fixture.finishWorker(seed: false)
        case .flexFull:
            precondition(submission.count == 1 && submission.result == .queueFull && !queue.hasCapacity)
        case .flexFailedHandler,
             .flexRetired:
            precondition(submission.result == nil && queue.isParked && !queue.hasPendingWork)
        case .plainClick,
             .plainGesture:
            preconditionFailure("Plain widget input has no Flex request")
        }
        if report { script_arc_report("widget/" + route.rawValue, "palette/flex-control", accepted ? 1 : 0) }
    }
}
