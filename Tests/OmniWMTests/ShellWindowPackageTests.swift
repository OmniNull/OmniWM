// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMScriptHost
import XCTest

private struct ShellWindowNodeSnapshot: Sendable {
    let width: Float
    let height: Float
    let action: UInt32
}

private struct ShellWindowPackageSnapshot: Sendable {
    let nodes: [ShellWindowNodeSnapshot]
    let sequence: Int
}

private extension ShellWidgetPackage {
    func windowSnapshot(_ id: UUID) -> ShellWindowPackageSnapshot? {
        let key = ShellInstanceKey.window(id)
        guard let instance = script?.instances[key], let state = states[key] else { return nil }
        var length = 0
        guard let pointer = omni_instance_output(instance, OMNI_VIEW_WINDOW, &length),
              length >= MemoryLayout<omni_wire_header>.stride else { return nil }
        let bytes = UnsafeRawBufferPointer(start: pointer, count: length)
        let header = bytes.loadUnaligned(as: omni_wire_header.self)
        let nodes = (0 ..< Int(header.node_count)).map { index in
            let node = bytes.loadUnaligned(
                fromByteOffset: MemoryLayout<omni_wire_header>.stride + index * MemoryLayout<omni_wire_node>.stride,
                as: omni_wire_node.self
            )
            return ShellWindowNodeSnapshot(width: node.width, height: node.height, action: node.action)
        }
        return ShellWindowPackageSnapshot(nodes: nodes, sequence: state.sequences[ShellWidgetView.window.rawValue])
    }

    func windowInstanceCount() -> Int {
        script?.instances.keys.filter { if case .window = $0 { true } else { false } }.count ?? 0
    }
}

@MainActor
final class ShellWindowPackageTests: XCTestCase {
    func testTheBundledExampleRendersItsNamedWindowViewAtTheOfferedContentSize() async throws {
        let definition = try XCTUnwrap(ShellAppDefinition.example)
        let package = makePackage(definition)
        let failure = await package.load(try definition.source())
        XCTAssertNil(failure)
        let context = context(size: definition.contentSize)

        await package.receive(.window(context))

        let value = await package.windowSnapshot(context.id)
        let snapshot = try XCTUnwrap(value)
        XCTAssertTrue(
            snapshot.nodes
                .contains { $0.width == Float(context.width) && $0.height == Float(context.height) }
        )
        XCTAssertTrue(snapshot.nodes.contains { $0.action != 0 })
        await package.close()
    }

    func testTheWindowRootReceivesItsOwnViewOfferWithoutADataKey() async throws {
        let definition = try XCTUnwrap(ShellAppDefinition.example)
        let package = makePackage(definition)
        let source = ShellWidgetSource(chunk: "=window-view", main: """
        function window(ctx)
            assert(ctx.view.name == "window")
            assert(table.isfrozen(ctx.view))
            assert(ctx.data.windowSize == nil)
            return ui.box{ w = ctx.view.w, h = ctx.view.h }
        end
        """, modules: [])
        let failure = await package.load(source)
        XCTAssertNil(failure)
        let original = context(size: definition.contentSize)
        await package.receive(.window(original))
        let initialValue = await package.windowSnapshot(original.id)
        let initial = try XCTUnwrap(initialValue)
        let resized = ShellWindowContext(
            id: original.id, width: definition.minimumContentSize.width,
            height: definition.minimumContentSize.height, visible: true
        )

        await package.receive(.window(resized))

        let resizedValue = await package.windowSnapshot(original.id)
        let snapshot = try XCTUnwrap(resizedValue)
        XCTAssertGreaterThan(snapshot.sequence, initial.sequence)
        XCTAssertTrue(
            snapshot.nodes
                .contains { $0.width == Float(resized.width) && $0.height == Float(resized.height) }
        )
        await package.close()
    }

    func testResizeReusesTheComponentStateAndUpdatesBothViewDimensions() async throws {
        let definition = try XCTUnwrap(ShellAppDefinition.example)
        let package = makePackage(definition)
        let failure = await package.load(try measuringSource(definition))
        XCTAssertNil(failure)
        let original = context(size: definition.contentSize)
        await package.receive(.window(original))
        let initialValue = await package.windowSnapshot(original.id)
        let initial = try XCTUnwrap(initialValue)
        let action = try XCTUnwrap(initial.nodes.first { $0.action != 0 }?.action)
        await package.receive(.invoke(
            .window(original.id), .window, action: action, sequence: initial.sequence, event: ShellEvent()
        ))
        let resized = ShellWindowContext(
            id: original.id, width: definition.minimumContentSize.width,
            height: definition.minimumContentSize.height, visible: true
        )

        await package.receive(.window(resized))

        let value = await package.windowSnapshot(original.id)
        let snapshot = try XCTUnwrap(value)
        XCTAssertTrue(
            snapshot.nodes
                .contains { $0.width == Float(resized.width) && $0.height == Float(resized.height) }
        )
        XCTAssertTrue(snapshot.nodes.contains {
            $0.width == Float(original.width) && $0.height == Float(resized.height / 2)
        })
        XCTAssertGreaterThan(snapshot.sequence, initial.sequence)
        let count = await package.windowInstanceCount()
        XCTAssertEqual(count, [original.id].count)
        await package.close()
    }

    func testRemovingTheWindowDestroysItsStateAndClosingRejectsLateMessages() async throws {
        let definition = try XCTUnwrap(ShellAppDefinition.example)
        let package = makePackage(definition)
        let failure = await package.load(try measuringSource(definition))
        XCTAssertNil(failure)
        let original = context(size: definition.contentSize)
        await package.receive(.window(original))
        let initialValue = await package.windowSnapshot(original.id)
        let initial = try XCTUnwrap(initialValue)
        let action = try XCTUnwrap(initial.nodes.first { $0.action != 0 }?.action)
        await package.receive(.invoke(
            .window(original.id), .window, action: action, sequence: initial.sequence, event: ShellEvent()
        ))

        await package.receive(.removeWindow(original.id))
        let removed = await package.windowSnapshot(original.id)
        XCTAssertNil(removed)
        await package.receive(.window(original))
        let reopenedValue = await package.windowSnapshot(original.id)
        let reopened = try XCTUnwrap(reopenedValue)
        XCTAssertTrue(reopened.nodes.contains {
            $0.width == Float(original.width / 2) && $0.height == Float(original.height / 2)
        })
        await package.close()
        await package.receive(.window(original))
        let closed = await package.windowSnapshot(original.id)
        XCTAssertNil(closed)
        let count = await package.windowInstanceCount()
        XCTAssertEqual(count, Set<UUID>().count)
    }

    private func makePackage(_ definition: ShellAppDefinition) -> ShellWidgetPackage {
        ShellWidgetPackage(name: definition.id, generation: 1, outbox: ShellWidgetOutbox { deliveries in
            XCTAssertNil(deliveries[definition.id]?.failure)
        })
    }

    private func context(size: CGSize) -> ShellWindowContext {
        ShellWindowContext(id: UUID(), width: size.width, height: size.height, visible: true)
    }

    private func measuringSource(_ definition: ShellAppDefinition) throws -> ShellWidgetSource {
        var source = try definition.source()
        source = ShellWidgetSource(
            chunk: source.chunk, main: source.main,
            modules: [.init(path: source.modules[0].path, source: """
            return { views = { window = function(ctx)
                return ui.box{ w = ctx.view.w, h = ctx.view.h,
                    onClick = function(next) next.state.value = next.view.w end,
                    ui.box{ w = ctx.state.value or ctx.view.w / 2, h = ctx.view.h / 2 } }
            end } }
            """)], components: source.components, componentDescriptors: source.componentDescriptors,
            assetPackages: source.assetPackages, profile: source.profile, principal: source.principal
        )
        return source
    }
}

private extension ShellWindowPackageTests {
    @MainActor
    final class BusyApp {
        let sizes = ShellAppAuthoringFixture()
        let runtime: ShellAppRuntime
        let child = UUID()
        private let queue: DispatchSerialQueue
        private let renders: AsyncStream<Void>

        init() async throws {
            try sizes.write(source: """
            local views = { main = {}, confirm = {} }
            local runs = {}
            local function view(ctx)
                local seen = views[ctx.view.name]
                table.insert(seen, ctx.view.w)
                table.insert(runs, ctx.view.name .. ctx.view.w)
                return ui.stack{ w = ctx.view.w, h = ctx.view.h,
                    onClick = function(_, event)
                        table.insert(seen, "click")
                        if event.shift then
                            omniwm.windows.open("confirm", function() table.insert(seen, "opened") end)
                        end
                    end,
                    ui.text{ text = table.concat(seen, ",") .. ";" .. table.concat(runs, ",") } }
            end
            return { views = { main = view, confirm = view, preferences = view } }
            """)
            let resources = ShellResources(motion: MotionPolicy(animationsEnabled: false))
            runtime = ShellAppRuntime(
                definition: try ShellAppDefinition.load(id: sizes.id, folder: sizes.folder),
                window: Self.window(sizes.preferred), resources: resources
            )
            runtime.addRoot(
                id: child, viewName: "confirm", window: Self.window(sizes.childPreferred), resources: resources
            )
            queue = await runtime.package.queue
            let (renders, rendered) = boundedChanges()
            self.renders = renders
            runtime.onRender = { rendered.yield() }
            runtime.start()
            await wait { !self.seen().isEmpty && !self.seen(self.child).isEmpty }
        }

        func seen(_ root: UUID? = nil) -> [String] {
            label(root, part: 0)
        }

        func runsOfBothWindows() -> [String] {
            label(nil, part: 1)
        }

        private func label(_ root: UUID?, part: Int) -> [String] {
            guard let surface = runtime.slots[root ?? runtime.id]?.surface, let text = surface.text,
                  let label = surface.layout.core.elements(matching: { $0.text != 0 }).first else { return [] }
            return text.string(surface.layout.core.content(of: label).text).components(separatedBy: ";")[part]
                .components(separatedBy: ",")
        }

        func wait(until condition: () -> Bool) async {
            await renders.wait(until: condition)
            XCTAssertNil(runtime.failure)
        }

        func holdScript() -> DispatchSemaphore {
            let release = DispatchSemaphore(value: 0)
            queue.async { release.wait() }
            return release
        }

        func click(_ event: ShellEvent = ShellEvent()) {
            let point = CGPoint(x: sizes.childMinimum.width / 2, y: sizes.childMinimum.height / 2)
            runtime.surface.press(at: point, event: event)
            runtime.surface.release(at: point, event: event)
        }

        func close() async throws {
            runtime.close()
            await ShellWidgetHost.flushRetiredWork()
            try sizes.remove()
        }

        private static func window(_ size: CGSize) -> NSWindow {
            NSWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: true
            )
        }
    }

    func width(_ size: CGSize) -> String {
        String(Int(size.width))
    }
}

extension ShellWindowPackageTests {
    func testSizesThatWaitForTheScriptGiveOneRunWithTheLastSize() async throws {
        let app = try await BusyApp()
        let sizes = app.sizes
        var drawn = sizes.preferred
        var expected = [width(drawn)]
        for burst in [[sizes.childPreferred, sizes.minimum, sizes.childMinimum], [sizes.minimum, sizes.preferred]] {
            let release = app.holdScript()
            for size in burst {
                app.runtime.resize(size)
                XCTAssertEqual(
                    app.runtime.surface.size,
                    CGSize(width: min(drawn.width, size.width), height: min(drawn.height, size.height))
                )
            }
            release.signal()
            drawn = burst[burst.count - 1]
            expected.append(width(drawn))
            await app.wait { app.seen().last == width(drawn) }
            XCTAssertEqual(app.seen(), expected)
        }
        try await app.close()
    }

    func testTheLastSizeArrivesWhileTheScriptKeepsRunning() async throws {
        let app = try await BusyApp()
        let widths = Array(stride(from: app.sizes.preferred.width, through: app.sizes.minimum.width, by: -1))
        for width in widths { app.runtime.resize(CGSize(width: width, height: app.sizes.preferred.height)) }
        await app.wait { app.seen().last == width(app.sizes.minimum) }
        let seen = app.seen().compactMap(Double.init)
        XCTAssertEqual(seen, seen.sorted(by: >))
        try await app.close()
    }

    func testHidingAndShowingKeepTheirPlaceBetweenSizes() async throws {
        let app = try await BusyApp()
        let sizes = app.sizes
        let release = app.holdScript()
        app.runtime.resize(sizes.childPreferred)
        app.runtime.setVisible(false)
        app.runtime.resize(sizes.childMinimum)
        app.runtime.setVisible(true)
        app.runtime.resize(sizes.minimum)
        release.signal()
        await app.wait { app.seen().last == width(sizes.minimum) }
        XCTAssertEqual(
            app.seen(), [sizes.preferred, sizes.childPreferred, sizes.childMinimum, sizes.minimum].map(width)
        )
        try await app.close()
    }

    func testAClickBetweenTwoSizesComesAfterTheFirst() async throws {
        let app = try await BusyApp()
        let first = width(app.sizes.minimum), second = width(app.sizes.childPreferred)
        let release = app.holdScript()
        app.runtime.resize(app.sizes.minimum)
        app.click()
        app.runtime.resize(app.sizes.childPreferred)
        release.signal()
        await app.wait { app.seen().last == second }
        XCTAssertEqual(app.seen(), [width(app.sizes.preferred), first, "click", first, second])
        try await app.close()
    }

    func testAResultBetweenTwoSizesComesAfterTheFirst() async throws {
        let app = try await BusyApp()
        let original = width(app.sizes.preferred), first = width(app.sizes.minimum)
        let second = width(app.sizes.childPreferred)
        var release: DispatchSemaphore?
        app.runtime.onWindowRequest = { _ in
            release = app.holdScript()
            app.runtime.resize(app.sizes.minimum)
            return nil
        }
        var event = ShellEvent()
        event.shift = true
        app.click(event)
        await app.wait { release != nil }
        app.runtime.resize(app.sizes.childPreferred)
        release?.signal()
        await app.wait { app.seen().last == second }
        XCTAssertEqual(app.seen(), [original, "click", original, first, "opened", first, second])
        try await app.close()
    }

    func testTwoWindowsOfOneAppKeepTheirOwnLastSize() async throws {
        let app = try await BusyApp()
        let sizes = app.sizes
        let release = app.holdScript()
        app.runtime.resize(sizes.childMinimum)
        app.runtime.resize(sizes.minimum, rootID: app.child)
        app.runtime.resize(sizes.childPreferred)
        app.runtime.resize(sizes.preferred, rootID: app.child)
        release.signal()
        await app.wait {
            app.seen().last == width(sizes.childPreferred) && app.seen(app.child).last == width(sizes.preferred)
        }
        XCTAssertEqual(app.seen(), [sizes.preferred, sizes.childPreferred].map(width))
        XCTAssertEqual(app.seen(app.child), [sizes.childPreferred, sizes.preferred].map(width))
        try await app.close()
    }

    func testASizeComesAfterTheSizesOfOtherWindowsThatWereThereBefore() async throws {
        let app = try await BusyApp()
        let sizes = app.sizes
        let release = app.holdScript()
        app.runtime.resize(sizes.childMinimum)
        app.runtime.resize(sizes.minimum, rootID: app.child)
        app.runtime.resize(sizes.childPreferred)
        release.signal()
        await app.wait { app.seen().last == width(sizes.childPreferred) }
        XCTAssertEqual(
            app.runsOfBothWindows().dropFirst(2),
            ["confirm" + width(sizes.minimum), "main" + width(sizes.childPreferred)]
        )
        let offers = app.runtime.slots.mapValues(\.offer)
        for root in [app.child, app.runtime.id, app.child] {
            let next = app.runtime.slots[root]?.surface.size == sizes.preferred ? sizes.minimum : sizes.preferred
            app.runtime.resize(next, rootID: root)
            await app.wait { app.seen(root).last == width(next) }
            XCTAssertTrue(app.runtime.slots[root]?.offer === offers[root]!)
        }
        try await app.close()
    }

    func testRemovingAWindowWhoseSizeWaitsLeavesTheOtherWindowRunning() async throws {
        let app = try await BusyApp()
        let sizes = app.sizes
        let release = app.holdScript()
        app.runtime.resize(sizes.minimum, rootID: app.child)
        app.runtime.removeRoot(app.child)
        app.runtime.resize(sizes.childMinimum, rootID: app.child)
        app.runtime.resize(sizes.minimum)
        release.signal()
        await app.wait { app.seen().last == width(sizes.minimum) }
        XCTAssertEqual(app.seen(), [sizes.preferred, sizes.minimum].map(width))
        let windows = await app.runtime.package.windowInstanceCount()
        XCTAssertEqual(windows, app.runtime.slots.count)
        try await app.close()
    }
}
