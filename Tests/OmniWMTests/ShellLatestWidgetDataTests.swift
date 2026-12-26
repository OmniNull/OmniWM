// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMScriptHost
import XCTest

private struct ShellLatestDataOutput: Sendable {
    let width: Float
    let demand: UInt64
    let action: UInt32
    let sequence: Int
}

private extension ShellWidgetPackage {
    func adoptedBar(_ key: ShellBarKey) -> ShellBarData? {
        states[.bar(key)]?.bar
    }

    func latestDataOutput(_ key: ShellBarKey, view: ShellWidgetView = .bar) -> ShellLatestDataOutput? {
        guard let script, let instance = script.instances[.bar(key)], let state = states[.bar(key)] else { return nil }
        var count = 0
        guard let pointer = omni_instance_output(instance, view.wire, &count),
              count >= MemoryLayout<omni_wire_header>.stride + MemoryLayout<omni_wire_node>.stride else { return nil }
        let node = UnsafeRawPointer(pointer).loadUnaligned(
            fromByteOffset: MemoryLayout<omni_wire_header>.stride,
            as: omni_wire_node.self
        )
        let header = UnsafeRawPointer(pointer).loadUnaligned(as: omni_wire_header.self)
        return ShellLatestDataOutput(
            width: node.width,
            demand: header.deps,
            action: node.action,
            sequence: state.sequences[view.rawValue]
        )
    }
}

@MainActor
final class ShellLatestWidgetDataTests: XCTestCase {
    private let key = ShellBarKey(monitor: .init(displayId: 95201))

    func testSnapshotRevisionChangesOnlyForNewValuesAndReadKeepsCapturedValue() throws {
        let latest = ShellLatestWidgetData()
        XCTAssertNil(latest.read(after: 0))
        var data = ShellWidgetData()
        data.seconds = 10
        XCTAssertEqual(latest.publish(data), ShellDataKey.seconds.bit)
        let first = try XCTUnwrap(latest.read(after: 0))
        XCTAssertEqual(first.revision, 1)
        XCTAssertEqual(latest.publish(data), 0)
        XCTAssertNil(latest.read(after: first.revision))
        data.seconds = 11
        data.vars = ["value": "current"]
        XCTAssertEqual(latest.publish(data), ShellDataKey.seconds.bit | ShellDataKey.vars.bit)
        let next = try XCTUnwrap(latest.read(after: first.revision))
        XCTAssertEqual(next.revision, 2)
        XCTAssertEqual(first.data.seconds, 10)
        XCTAssertTrue(first.data.vars.isEmpty)
        XCTAssertEqual(next.data.seconds, 11)
        XCTAssertEqual(next.data.vars["value"], "current")
    }

    func testStaticPackageReceivesZeroFeedMessagesWhileClockPackageIsActive() async {
        let host = host()
        let (fixed, fixedMessages) = attach("fixed", deps: 0, to: host)
        let (clock, clockMessages) = attach("clock", deps: ShellDataKey.seconds.bit, to: host)
        for value in 1 ... 8 {
            var data = ShellWidgetData()
            data.seconds = Double(value)
            host.broadcast(data)
        }
        fixed.mailbox?.finish()
        clock.mailbox?.finish()
        let fixedCount = await countDataMessages(fixedMessages)
        let clockCount = await countDataMessages(clockMessages)
        XCTAssertEqual(fixedCount, 0)
        XCTAssertEqual(clockCount, 8)
        XCTAssertEqual(host.latestData.read(after: 0)?.data.seconds, 8)
        await fixed.package?.close()
        await clock.package?.close()
    }

    func testNewDemandGetsCatchUpWithoutChangingTheGlobalDemand() async {
        let host = host()
        let (fixed, messages) = attach("fixed", deps: 0, to: host)
        let (clock, clockMessages) = attach("clock", deps: ShellDataKey.seconds.bit, to: host)
        var data = ShellWidgetData()
        data.seconds = 42
        host.broadcast(data)
        let previousGlobal = host.dataDemand
        var delivery = ShellWidgetDelivery(generation: fixed.generation)
        delivery.backgroundDemand = ShellDataKey.seconds.bit
        host.receive([fixed.name: delivery])
        XCTAssertEqual(host.dataDemand, previousGlobal)
        host.receive([fixed.name: delivery])
        fixed.mailbox?.finish()
        clock.mailbox?.finish()
        let count = await countDataMessages(messages)
        XCTAssertEqual(count, 1)
        _ = await countDataMessages(clockMessages)
        await fixed.package?.close()
        await clock.package?.close()
    }

    func testMenuAppChangesWakeOnlySubscribedPackages() async {
        let host = host()
        let (menu, menuMessages) = attach("app-menu", deps: ShellDataKey.menuApp.bit, to: host)
        let (active, activeMessages) = attach(
            "active-window", deps: ShellDataKey.app.bit | ShellDataKey.bundle.bit, to: host
        )
        var data = ShellWidgetData()
        data.world.menuApp = ShellMenuApp(pid: 42, name: "Editor", bundle: "com.example.editor")
        host.broadcast(data)
        data.world.menuApp = ShellMenuApp(pid: 43, name: "Terminal", bundle: "com.example.terminal")
        host.broadcast(data)
        host.broadcast(data)
        menu.mailbox?.finish()
        active.mailbox?.finish()
        let menuCount = await countDataMessages(menuMessages)
        let activeCount = await countDataMessages(activeMessages)
        XCTAssertEqual(menuCount, 2)
        XCTAssertEqual(activeCount, 0)
        XCTAssertEqual(host.latestData.read(after: 0)?.data.world.menuApp, data.world.menuApp)
        await menu.package?.close()
        await active.package?.close()
    }

    func testMenuAppMapHydratesAndDemandsOnlyItsOwnKey() async throws {
        let package = ShellWidgetPackage(name: "menu-map", generation: 1, outbox: ShellWidgetOutbox { _ in })
        let failure = await package.load(source: """
        function render(ctx)
            local app = ctx.data.menuApp
            if app then
                assert(app.name == "Editor" and app.bundle == "com.example.editor")
            end
            return ui.box{w=app and app.pid or 1,h=10}
        end
        """)
        XCTAssertNil(failure)
        await package.receive(.bars([key: ShellBarData()]))
        let empty = await package.latestDataOutput(key)
        XCTAssertEqual(empty?.width, 1)
        XCTAssertEqual(empty?.demand, ShellDataKey.menuApp.bit)
        var data = ShellWidgetData()
        data.world.menuApp = ShellMenuApp(pid: 42, name: "Editor", bundle: "com.example.editor")
        await package.receive(.update(data))
        let app = await package.latestDataOutput(key)
        XCTAssertEqual(app?.width, 42)
        XCTAssertEqual(app?.demand, ShellDataKey.menuApp.bit)
        data.world.menuApp = nil
        await package.receive(.update(data))
        let cleared = await package.latestDataOutput(key)
        XCTAssertEqual(cleared?.width, 1)
        XCTAssertEqual(cleared?.demand, ShellDataKey.menuApp.bit)
        await package.close()
    }

    func testLaterHandlerReadsLatestUnobservedDataBeforeTheFirstNewSubscription() async throws {
        var vars = ShellWidgetData()
        vars.vars = ["value": "73"]
        var editor = ShellWidgetData()
        editor.world.menuApp = ShellMenuApp(pid: 42, name: "Editor", bundle: "com.example.editor")
        var terminal = ShellWidgetData()
        terminal.world.menuApp = ShellMenuApp(pid: 43, name: "Terminal", bundle: "com.example.terminal")
        let cases: [(String, String, [ShellWidgetData], Float)] = [
            ("latest", """
            function render(ctx)
                return ui.box{w=ctx.state.seen or 1,h=10,onClick=function(next)
                    next.state.seen=tonumber(next.data.vars.value)
                end}
            end
            """, [vars], 73),
            ("latest-menu", """
            function render(ctx)
                return ui.box{w=ctx.state.seen or 1,h=10,onClick=function(next)
                    local app = next.data.menuApp
                    assert(app.name == "Terminal" and app.bundle == "com.example.terminal")
                    next.state.seen = app.pid
                end}
            end
            """, [editor, terminal], 43)
        ]
        for (name, source, updates, expected) in cases {
            let latest = ShellLatestWidgetData()
            let package = ShellWidgetPackage(
                name: name,
                generation: 1,
                outbox: ShellWidgetOutbox { _ in },
                latestData: latest
            )
            addTeardownBlock { await package.close() }
            let failure = await package.load(source: source)
            XCTAssertNil(failure)
            await package.receive(.bars([key: ShellBarData()]))
            let beforeValue = await package.latestDataOutput(key)
            let before = try XCTUnwrap(beforeValue)
            for data in updates { latest.publish(data) }
            await package.receive(.invoke(
                key,
                .bar,
                action: before.action,
                sequence: before.sequence,
                event: ShellEvent()
            ))
            let afterValue = await package.latestDataOutput(key)
            let after = try XCTUnwrap(afterValue)
            XCTAssertEqual(after.width, expected, name)
            await package.close()
        }
    }

    func testTriggerAndPopoutUseTheLatestSnapshotWithoutADataWake() async throws {
        let latest = ShellLatestWidgetData()
        let package = ShellWidgetPackage(
            name: "latest",
            generation: 1,
            outbox: ShellWidgetOutbox { _ in },
            latestData: latest
        )
        let failure = await package.load(source: """
        function render(ctx) return ui.box{w=ctx.state.seen or 1,h=10} end
        function trigger(ctx,event) ctx.state.seen=ctx.data.seconds end
        function popout(ctx) return ui.box{w=ctx.data.seconds,h=10} end
        """)
        XCTAssertNil(failure)
        await package.receive(.bars([key: ShellBarData()]))
        var data = ShellWidgetData()
        data.seconds = 19
        latest.publish(data)
        await package.receive(.trigger(name: "read", value: nil))
        let triggered = await package.latestDataOutput(key)
        XCTAssertEqual(triggered?.width, 19)
        data.seconds = 23
        latest.publish(data)
        await package.receive(.popout(key, true))
        let popout = await package.latestDataOutput(key, view: .popout)
        XCTAssertEqual(popout?.width, 23)
        await package.receive(.popout(key, false))
        data.seconds = 31
        latest.publish(data)
        await package.receive(.dataChanged)
        await package.receive(.popout(key, true))
        let reopened = await package.latestDataOutput(key, view: .popout)
        XCTAssertEqual(reopened?.width, 31)
        XCTAssertEqual(reopened?.sequence, (popout?.sequence ?? 0) + 1)
        await package.close()
    }

    func testQueuedDataHintsConsumeLatestAndExplicitUpdateRetainsItsPayloadSemantics() async throws {
        let latest = ShellLatestWidgetData()
        var shared = ShellWidgetData()
        shared.seconds = 7
        latest.publish(shared)
        let package = ShellWidgetPackage(
            name: "latest",
            generation: 1,
            outbox: ShellWidgetOutbox { _ in },
            latestData: latest
        )
        let failure = await package.load(source: "function render(ctx) return ui.box{w=ctx.data.seconds,h=10} end")
        XCTAssertNil(failure)
        var explicit = ShellWidgetData()
        explicit.seconds = 99
        await package.receive(.update(explicit))
        await package.receive(.bars([key: ShellBarData()]))
        let direct = await package.latestDataOutput(key)
        XCTAssertEqual(direct?.width, 99)
        shared.seconds = 8
        latest.publish(shared)
        shared.seconds = 9
        latest.publish(shared)
        await package.receive(.dataChanged)
        let first = await package.latestDataOutput(key)
        XCTAssertEqual(first?.width, 9)
        await package.receive(.dataChanged)
        let redundant = await package.latestDataOutput(key)
        XCTAssertEqual(redundant?.sequence, first?.sequence)
        await package.close()
    }

    func testBarContentWakesOnlyWidgetsThatReadItAndRestylingReachesAll() async {
        let host = host()
        let (look, lookMessages) = attach("look", deps: OMNI_DEPS_BAR_STYLE, to: host)
        let (spaces, spacesMessages) = attach("spaces", deps: ShellDataKey.bar.bit, to: host)
        host.config.leading = [look.name, spaces.name]
        var bar = ShellBarData()
        host.syncBars([key: bar])
        bar.workspaces = workspaces(2)
        host.syncBars([key: bar])
        host.syncBars([key: bar])
        bar.style.height += 1
        host.syncBars([key: bar])
        look.mailbox?.finish()
        spaces.mailbox?.finish()
        let lookKinds = await kinds(lookMessages)
        let spacesKinds = await kinds(spacesMessages)
        XCTAssertEqual(lookKinds, ["bars", "bars"])
        XCTAssertEqual(spacesKinds, ["bars", "data", "bars"])
        XCTAssertEqual(host.latestData.bars(after: 0)?.data, [key: bar])
        await look.package?.close()
        await spaces.package?.close()
    }

    func testScriptsReadTheLatestBarThatNoMessageCarried() async throws {
        let (package, latest) = try await barPackage("""
        function render(ctx)
            local count = if ctx.data.clock ~= "" then #ctx.data.bar.workspaces else ctx.state.seen
            return ui.box{w=count or ctx.select("bar", "style", "height"),h=10,onClick=function(next)
                next.state.seen = #next.data.bar.workspaces
            end}
        end
        """)
        var bar = ShellBarData()
        await package.receive(.bars([key: bar]))
        let beforeValue = await package.latestDataOutput(key)
        let before = try XCTUnwrap(beforeValue)
        XCTAssertEqual(before.width, Float(bar.style.height))
        XCTAssertEqual(before.demand, OMNI_DEPS_BAR_STYLE | ShellDataKey.clock.bit)

        bar.workspaces = workspaces(3)
        latest.setBars([key: bar])
        await package.receive(.dataChanged)
        let unread = await package.latestDataOutput(key)
        XCTAssertEqual(unread?.sequence, before.sequence)
        await package.receive(.invoke(
            key, .bar, action: before.action, sequence: before.sequence, event: ShellEvent()
        ))
        let clicked = await package.latestDataOutput(key)
        XCTAssertEqual(clicked?.width, Float(bar.workspaces.count))

        bar.workspaces = workspaces(5)
        latest.setBars([key: bar])
        var data = ShellWidgetData()
        data.clock = "12:00"
        latest.publish(data)
        await package.receive(.dataChanged)
        let started = await package.latestDataOutput(key)
        XCTAssertEqual(started?.width, Float(bar.workspaces.count))
        XCTAssertNotEqual((started?.demand ?? 0) & ShellDataKey.bar.bit, 0)
    }

    func testAnOlderBarMessageKeepsNewerContentAndPlaceholdersStayTheirOwn() async throws {
        let (package, latest) = try await barPackage(
            "function render(ctx) return ui.box{w=1 + #ctx.data.bar.workspaces,h=10} end"
        )
        var older = ShellBarData(monitorId: key.monitor.displayIdentifier)
        await package.receive(.bars([key: older]))
        older.workspaces = workspaces(2)
        var newer = older
        newer.workspaces = workspaces(4)
        latest.setBars([key: newer])
        await package.receive(.interval(nil))
        await package.receive(.bars([key: older]))
        let kept = await package.latestDataOutput(key)
        XCTAssertEqual(kept?.width, Float(1 + newer.workspaces.count))

        await package.receive(.bars([key: ShellBarData()]))
        let placeholder = await package.latestDataOutput(key)
        XCTAssertEqual(placeholder?.width, 1)
    }

    func testAMessageBeforeADisplayChangeDoesNotSwallowItsTriggerOrStyle() async throws {
        let (package, latest) = try await barPackage("""
        function render(ctx)
            return ui.box{w=(ctx.state.changes or 0) * 100 + ctx.select("bar", "style", "offsetX"),h=10}
        end
        function trigger(ctx, event)
            if event.name == "displayChanged" then ctx.state.changes = (ctx.state.changes or 0) + 1 end
        end
        """)
        var bar = ShellBarData(monitorId: key.monitor.displayIdentifier)
        bar.style.offsetX = 1
        await package.receive(.bars([key: bar]))
        bar.style.offsetX = 2
        latest.setBars([key: bar])
        await package.receive(.interval(nil))
        await package.receive(.bars([key: bar]))
        let styled = await package.latestDataOutput(key)
        XCTAssertEqual(styled?.width, Float(bar.style.offsetX))

        bar.scale += 1
        latest.setBars([key: bar])
        await package.receive(.interval(nil))
        await package.receive(.bars([key: bar]))
        let changed = await package.latestDataOutput(key)
        XCTAssertEqual(changed?.width, 100 + Float(bar.style.offsetX))
    }

    func testEveryQueuedDisplayChangeReachesTheScript() async throws {
        let (package, latest) = try await barPackage("""
        function render(ctx) return ui.box{w=ctx.state.changes or 0,h=10} end
        function trigger(ctx, event)
            if event.name == "displayChanged" then ctx.state.changes = (ctx.state.changes or 0) + 1 end
        end
        """)
        let bar = ShellBarData(monitorId: key.monitor.displayIdentifier)
        var taller = bar
        taller.style.height += 8
        await package.receive(.bars([key: bar]))
        latest.setBars([key: bar])
        let queued = [taller, bar]
        for bar in queued { await package.receive(.bars([key: bar])) }
        let output = await package.latestDataOutput(key)
        XCTAssertEqual(output?.width, Float(queued.count))
    }

    func testTimersProgramsFilesAndDropsPickUpTheNewestBarFirst() async throws {
        let owner = ShellServiceID(owner: ShellServiceOwner(generation: 1, owner: 0, epoch: 1), request: 1)
        let authority = ShellDropAuthority(handle: .none, sequence: 0, action: 0, accepts: 0)
        for (name, message) in [("timer", .services), ("program", .providers), ("file", .resources), ("drop", nil)]
            as [(String, ShellWidgetMessage?)]
        {
            let (package, latest) = try await barPackage("function render() return ui.box{w=1,h=10} end")
            let bar = ShellBarData(monitorId: key.monitor.displayIdentifier)
            await package.receive(.bars([key: bar]))
            var newer = bar
            newer.workspaces = workspaces(3)
            latest.setBars([key: newer])
            if let message {
                await package.receive(message)
            } else {
                _ = await withCheckedContinuation { completion in
                    Task {
                        await package.receive(.nativeInput(ShellNativeInput(
                            event: .finishDrop(ShellDropReservation(id: owner, authority: authority)),
                            completion: completion
                        )))
                    }
                }
            }
            let adopted = await package.adoptedBar(key)
            XCTAssertEqual(adopted, newer, name)
        }
    }

    func testADrawingAfterATimerShowsTheNewestBar() async throws {
        let (changes, changed) = boundedChanges()
        let (package, latest) = try await barPackage("""
        local done = false
        assert(omniwm.after(0.01, function() done = true end))
        function render(ctx) return ui.box{w=if done then #ctx.data.bar.workspaces else 100,h=10} end
        """) { changed.yield() }
        var bar = ShellBarData(monitorId: key.monitor.displayIdentifier)
        await package.receive(.bars([key: bar]))
        bar.workspaces = workspaces(3)
        latest.setBars([key: bar])
        package.services.attachWake { Task { await package.receive(.services) } }
        var width: Float?
        for await _ in changes {
            width = await package.latestDataOutput(key)?.width
            if width == Float(bar.workspaces.count) { break }
        }
        XCTAssertEqual(width, Float(bar.workspaces.count))
    }

    private func barPackage(
        _ source: String, onDelivery: @escaping @MainActor @Sendable () -> Void = {}
    ) async throws -> (ShellWidgetPackage, ShellLatestWidgetData) {
        let latest = ShellLatestWidgetData()
        let package = ShellWidgetPackage(
            name: "bar", generation: 1, outbox: ShellWidgetOutbox { _ in onDelivery() }, latestData: latest
        )
        addTeardownBlock { await package.close() }
        let failure = await package.load(source: source)
        XCTAssertNil(failure)
        return (package, latest)
    }

    private func workspaces(_ count: Int) -> [ShellBarWorkspace] {
        (1 ... count).map { ShellBarWorkspace(id: "\($0)", name: "\($0)", focused: $0 == 1, windows: []) }
    }

    private func kinds(_ messages: AsyncStream<ShellWidgetMessage>) async -> [String] {
        var kinds: [String] = []
        for await message in messages {
            switch message {
            case .bars: kinds.append("bars")
            case .dataChanged: kinds.append("data")
            default: XCTFail("Unexpected message")
            }
        }
        return kinds
    }

    func testHostStopResetsTheSnapshotWithoutReusingAnOldRevision() throws {
        let host = host()
        var data = ShellWidgetData()
        data.vars = ["private": "previous session"]
        host.broadcast(data)
        let old = try XCTUnwrap(host.latestData.read(after: 0))
        host.stop()
        let reset = try XCTUnwrap(host.latestData.read(after: old.revision))
        XCTAssertTrue(reset.data.vars.isEmpty)
        XCTAssertGreaterThan(reset.revision, old.revision)
    }

    func testStateOnlyOneShotCallbackWhileHiddenRendersOnReveal() async throws {
        let package = ShellWidgetPackage(name: "hidden-state", generation: 1, outbox: ShellWidgetOutbox { _ in })
        let failure = await package.load(source: """
        function render(ctx) return ui.box{w=ctx.state.seen or 1,h=10} end
        function trigger(ctx,event)
            if event.name == "arm" then
                omniwm.after(0.01, function() ctx.state.seen=77 end)
            end
        end
        """)
        XCTAssertNil(failure)
        let monitor = Monitor(
            id: key.monitor,
            displayId: key.monitor.displayId,
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 868),
            hasNotch: false,
            name: "Snapshot test"
        )
        func bar(_ visible: Bool) -> ShellBarData {
            ShellBarData(surface: ShellIslandData(
                monitor: monitor,
                geometry: ShellIslandGeometry(
                    monitor: monitor,
                    size: CGSize(width: 300, height: 150)
                ),
                visible: visible,
                fullscreen: !visible
            ))
        }
        await package.receive(.bars([key: bar(true)]))
        let before = await package.latestDataOutput(key)
        XCTAssertEqual(before?.width, 1)
        await package.receive(.bars([key: bar(false)]))
        let ready = expectation(description: "one-shot callback completion admitted")
        package.services.attachWake { ready.fulfill() }
        await package.receive(.trigger(name: "arm", value: nil))
        await fulfillment(of: [ready], timeout: failureBound)
        await package.receive(.services)
        let hidden = await package.latestDataOutput(key)
        XCTAssertEqual(hidden?.sequence, before?.sequence)
        await package.receive(.bars([key: bar(true)]))
        let shown = await package.latestDataOutput(key)
        XCTAssertEqual(shown?.width, 77)
        XCTAssertEqual(shown?.sequence, (before?.sequence ?? 0) + 1)
        await package.close()
    }

    func testReplacementGenerationClearsPreviousBackgroundDemand() async {
        let host = host()
        let (state, messages) = attach("fixed", deps: 0, to: host)
        state.backgroundDemand = ShellDataKey.seconds.bit
        let previous = state.package
        await previous?.close()
        state.package = nil
        let replacement = ShellWidgetPackage(
            name: state.name,
            generation: 2,
            outbox: ShellWidgetOutbox { _ in },
            latestData: host.latestData
        )
        let source = ShellWidgetSource(
            chunk: "=fixed",
            main: "function render(ctx) return ui.box{w=10,h=10} end",
            modules: []
        )
        let failure = await replacement.load(source)
        XCTAssertNil(failure)
        state.loadingGeneration = 2
        let declaration = await replacement.declaration
        host.finishLoad(state: state, package: replacement, source: source, failure: failure, declaration: declaration)
        XCTAssertEqual(state.generation, 2)
        XCTAssertEqual(state.backgroundDemand, 0)
        XCTAssertEqual(host.dataDemand & ShellDataKey.seconds.bit, 0)
        _ = await countDataMessages(messages)
        host.stop()
        await replacement.close()
    }

    private func attach(
        _ name: String,
        deps: UInt64,
        to host: ShellWidgetHost
    ) -> (ShellWidgetHost.WidgetState, AsyncStream<ShellWidgetMessage>) {
        let state = ShellWidgetHost.WidgetState(name: name, sourceURL: URL(fileURLWithPath: "/unused/\(name)"))
        state.package = ShellWidgetPackage(
            name: name,
            generation: 1,
            outbox: ShellWidgetOutbox { _ in },
            latestData: host.latestData
        )
        state.generation = 1
        let instance = ShellWidgetHost.InstanceState()
        instance.deps = deps
        state.instances[key] = instance
        let (messages, mailbox) = AsyncStream.makeStream(of: ShellWidgetMessage.self)
        state.mailbox = mailbox
        host.widgets[name] = state
        return (state, messages)
    }

    private func countDataMessages(_ messages: AsyncStream<ShellWidgetMessage>) async -> Int {
        var count = 0
        for await message in messages {
            if case .dataChanged = message { count += 1 } else { XCTFail("Unexpected feed message") }
        }
        return count
    }

    private func host() -> ShellWidgetHost {
        ShellWidgetHost(
            configDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            resources: ShellResources(motion: MotionPolicy(animationsEnabled: false)),
            world: { ShellWorldData() },
            vars: { [:] },
            bars: { [:] },
            onLayoutChange: {},
            onCommand: { _, _ in },
            onMenu: { _ in },
            onPreview: { _ in },
            onDrag: { _ in },
            onPopoutChange: {},
            onTitleDemandChange: { _ in }
        )
    }
}
