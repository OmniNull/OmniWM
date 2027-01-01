// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMScriptHost
import OmniWMShellCore
import XCTest

@MainActor
final class ShellTextSizerTests: XCTestCase {
    private typealias Script = ShellScriptHostTests.Script

    private static let paragraph = "A paragraph with enough words to need several lines in a narrow card"
    private static let key = ShellTreeKey(bar: ShellBarKey(monitor: .fallback), view: .bar)

    private static func sizes(_ output: [UInt8]) -> [ShellTextSize] {
        var sizer = ShellTextSizer()
        var shaped: ShellShapedTexts?
        return output.withUnsafeBytes { sizer.sizes(ofNewTextIn: $0, shaped: &shaped) }
    }

    private static func shaped(_ output: [UInt8]) -> ShellShapedTexts? {
        var sizer = ShellTextSizer()
        var shaped: ShellShapedTexts?
        output.withUnsafeBytes { _ = sizer.sizes(ofNewTextIn: $0, shaped: &shaped) }
        return shaped
    }

    private static func key(_ content: Content) -> ShellTextKey {
        let id = content.reserve != 0 ? content.reserve : content.text
        return content.lines > 1 && content.maxWidth > 0
            ? ShellTextKey(id: id, style: content.style, width: content.maxWidth, lines: UInt32(content.lines))
            : ShellTextKey(id: id, style: content.style)
    }

    private static func measured(_ key: ShellTextKey, in store: ShellTextStore) -> Size2 {
        key.lines > 1 ? store.measureWrapped(key.id, style: key.style, width: key.width, lines: UInt8(key.lines))
            : store.measureMiss(key.id, style: key.style)
    }

    private func labels(_ output: [UInt8]) -> [Content] {
        ShellScriptHostTests().decode(output, capacity: 512).filter { $0.kind == .label }.map(\.content)
    }

    private func deliver(_ outputs: [[UInt8]], sized: Bool = true) async throws -> ShellWidgetDelivery {
        let delivered = expectation(description: "one delivery")
        var received: ShellWidgetDelivery?
        let outbox = ShellWidgetOutbox { batch in
            received = batch["text"]
            delivered.fulfill()
        }
        for (sequence, output) in outputs.enumerated() {
            let sizes = sized ? Self.sizes(output) : []
            let shaped = sized ? Self.shaped(output) : nil
            output.withUnsafeBytes { output in
                sizes.withUnsafeBytes { sizes in
                    outbox.publish(
                        name: "text", generation: 1, key: Self.key, sequence: sequence, output: output,
                        textSizes: sizes, shaped: shaped
                    )
                }
            }
        }
        await fulfillment(of: [delivered], timeout: failureBound)
        return try XCTUnwrap(received)
    }

    private func store(_ delivery: ShellWidgetDelivery) -> ShellTextStore {
        let store = ShellTextStore()
        store.ingest(delivery.strings, count: delivery.stringCount, shaped: delivery.shaped)
        return store
    }

    private func frames(_ layout: ShellWidgetLayout) -> [Rect] {
        layout.core.elements { _ in true }.map { layout.core.absoluteFrame(of: $0) }
    }

    func testSizesMatchWhatTheStoreWouldMeasure() throws {
        let script = try Script("""
        function render(ctx)
            return ui.column{
                ui.text{ text = "Title", size = 15, weight = "semibold" },
                ui.text{ text = "Title", size = 11 },
                ui.text{ text = "Title", size = 11, maxWidth = 5 },
                ui.text{ text = "Title", font = "\(ShellFontFixture.family)", size = 20 },
                ui.text{ text = "42%", reserve = "100%", style = "mono" },
                ui.text{ text = "Quarter turn", rotate = 90 },
                ui.text{ text = "\(Self.paragraph)", maxWidth = 120, lines = 3 },
                ui.text{ text = "\(Self.paragraph)", maxWidth = 160, lines = 3 },
                ui.text{ text = "👩‍👩‍👧 مرحبا 日本語" },
                ui.text{ text = "", size = 13 },
                ui.symbol{ name = "cpu" } }
        end
        """, fonts: ShellFontFixture.fonts())
        XCTAssertEqual(script.render(budget: 100_000_000).status, OMNI_OK, script.message)
        let labels = labels(script.output)
        let sizes = Self.sizes(script.output)
        let store = ShellScriptHostTests().strings(script.output)
        XCTAssertEqual(sizes.count, Set(labels.map(Self.key)).count)
        XCTAssertEqual(Set(sizes.map(\.key)), Set(labels.map(Self.key)))
        for sent in sizes {
            XCTAssertEqual(sent.size, Self.measured(sent.key, in: store), store.string(sent.key.id))
        }
    }

    func testDeliveredTextIsNotMeasuredAgain() async throws {
        let script = try Script("""
        function render(ctx)
            local rows = { gap = 2 }
            for index = 1, 300 do rows[index] = ui.text{ text = "Row " .. index, size = 11 + index % 3 } end
            rows[301] = ui.text{ text = "\(Self.paragraph)", maxWidth = 120, lines = 3 }
            return ui.column(rows)
        end
        """)
        XCTAssertEqual(script.render(budget: 100_000_000).status, OMNI_OK, script.message)
        let sent = store(try await deliver([script.output]))
        let known = sent.table.pointee.count
        XCTAssertEqual(known, Self.sizes(script.output).count { $0.key.lines == 1 })
        let layout = ShellWidgetLayout()
        XCTAssertTrue(layout.apply(script.output, text: sent))
        XCTAssertEqual(sent.table.pointee.count, known, "the main thread measured text the script had sent")

        let bare = store(try await deliver([script.output], sized: false))
        XCTAssertEqual(bare.strings, sent.strings)
        let reference = ShellWidgetLayout()
        XCTAssertTrue(reference.apply(script.output, text: bare))
        XCTAssertEqual(layout.size, reference.size)
        XCTAssertEqual(frames(layout), frames(reference))
    }

    func testKnownTextInANewStyleIsStillMeasuredByTheStore() async throws {
        let script = try Script("""
        function render(ctx)
            return ui.text{ text = "Selected", weight = ctx.data.seconds == 1 and "bold" or "regular" }
        end
        """)
        XCTAssertEqual(script.render().status, OMNI_OK, script.message)
        let store = store(try await deliver([script.output]))
        let layout = ShellWidgetLayout()
        XCTAssertTrue(layout.apply(script.output, text: store))
        let regular = store.table.pointee.count

        XCTAssertEqual(omni_instance_set_number(script.instance, "seconds", 1), OMNI_OK)
        XCTAssertEqual(script.render().status, OMNI_OK, script.message)
        XCTAssertTrue(Self.sizes(script.output).isEmpty)
        let bold = try await deliver([script.output])
        store.ingest(bold.strings, count: bold.stringCount)
        XCTAssertTrue(layout.apply(script.output, text: store))
        XCTAssertEqual(store.table.pointee.count, regular + 1)
        let label = try XCTUnwrap(labels(script.output).first)
        XCTAssertEqual(layout.size.width, CGFloat(ShellTextMeasurer.measure("Selected", style: label.style).width))
    }

    func testCoalescedOutputsKeepTheirSizesUntilTheStringsRestart() async throws {
        let script = try Script("function render(ctx) return ui.text{ text = \"Value \" .. ctx.data.seconds } end")
        var outputs: [[UInt8]] = []
        for value in 1 ... 2 {
            XCTAssertEqual(omni_instance_set_number(script.instance, "seconds", Double(value)), OMNI_OK)
            XCTAssertEqual(script.render().status, OMNI_OK, script.message)
            outputs.append(script.output)
        }
        let both = store(try await deliver(outputs))
        XCTAssertEqual(both.table.pointee.count, outputs.count)
        XCTAssertEqual(both.strings.suffix(outputs.count), ["Value 1", "Value 2"])

        omni_vm_reset_strings(script.vm)
        XCTAssertEqual(script.render().status, OMNI_OK, script.message)
        let restarted = store(try await deliver(outputs + [script.output]))
        XCTAssertEqual(restarted.table.pointee.count, 1)
        XCTAssertEqual(restarted.strings, ["", "Value 2"])
    }

    func testShapedTextIsMadeByTheScriptQueueAndOnlyTakenByTheStore() async throws {
        let script = try Script("""
        function render(ctx)
            return ui.column{
                ui.text{ text = "Title", size = 15, letterSpacing = -0.4 },
                ui.text{ text = "Title", size = 11, letterSpacing = -0.4 },
                ui.text{ text = "Title", size = 11, letterSpacing = -0.4 },
                ui.text{ text = "42%", reserve = "100%", letterSpacing = 1 },
                ui.text{ text = "\(Self.paragraph)", maxWidth = 120, lines = 3, lineHeight = 18 },
                ui.text{ text = "Plain" } }
        end
        """)
        XCTAssertEqual(script.render(budget: 100_000_000).status, OMNI_OK, script.message)
        let labels = labels(script.output).filter(\.isShaped)
        let delivery = try await deliver([script.output])
        let shaped = try XCTUnwrap(delivery.shaped)
        XCTAssertEqual(shaped.entries.count, Set(labels.map { [$0.text, $0.style] }).count)
        XCTAssertEqual(shaped.reserved.count, 1)
        XCTAssertEqual(Self.sizes(script.output).count, 1)

        let sent = store(delivery)
        XCTAssertEqual(sent.wrapped, shaped.reserved)
        let layout = ShellWidgetLayout()
        XCTAssertTrue(layout.apply(script.output, text: sent))
        XCTAssertEqual(sent.entries.count, labels.count)
        for entry in sent.entries.compactMap(\.self) {
            XCTAssertTrue(entry.text === shaped.entries[entry.key]?.text, "the main thread shaped a new text")
        }
        XCTAssertEqual(sent.wrapped, shaped.reserved, "the main thread measured a new reserved text")

        let bare = store(try await deliver([script.output], sized: false))
        let reference = ShellWidgetLayout()
        XCTAssertTrue(reference.apply(script.output, text: bare))
        XCTAssertEqual(layout.size, reference.size)
        XCTAssertEqual(frames(layout), frames(reference))

        sent.ingest([], count: 0)
        XCTAssertNil(sent.prepared)
    }

    func testCoalescedOutputsKeepTheirShapesUntilTheStringsRestart() async throws {
        let script = try Script("""
        function render(ctx)
            if ctx.data.seconds == 0 then return ui.text{ text = "Plain" } end
            return ui.text{ text = "Value " .. ctx.data.seconds, lineHeight = 20 }
        end
        """)
        var outputs: [[UInt8]] = []
        for value in 0 ... 2 {
            XCTAssertEqual(omni_instance_set_number(script.instance, "seconds", Double(value)), OMNI_OK)
            XCTAssertEqual(script.render().status, OMNI_OK, script.message)
            outputs.append(script.output)
        }
        XCTAssertNil(Self.shaped(outputs[0]))
        let plain = try await deliver([outputs[0]])
        XCTAssertNil(plain.shaped)
        let all = try await deliver(outputs)
        XCTAssertEqual(all.shaped?.entries.count, outputs.count - 1)

        omni_vm_reset_strings(script.vm)
        XCTAssertEqual(script.render().status, OMNI_OK, script.message)
        let restarted = try await deliver(outputs + [script.output])
        XCTAssertEqual(restarted.shaped?.entries.count, 1)
    }

    func testAPackageSendsSizesWithItsTree() async throws {
        let (changes, changed) = boundedChanges()
        var received: ShellWidgetDelivery?
        let outbox = ShellWidgetOutbox { batch in
            received = batch["sized"] ?? received
            changed.yield()
        }
        let package = ShellWidgetPackage(name: "sized", generation: 1, outbox: outbox)
        let failure = await package.load(source: """
        function render()
            return ui.row{ ui.text{ text = 'Sized', size = 14 }, ui.text{ text = 'Shaped', letterSpacing = 1 } }
        end
        """)
        XCTAssertNil(failure)
        await package.receive(.bars([ShellBarKey(monitor: .fallback): ShellBarData()]))
        await changes.wait { received?.trees.isEmpty == false }
        let store = store(try XCTUnwrap(received))
        XCTAssertTrue(store.strings.contains("Sized"))
        XCTAssertEqual(store.table.pointee.count, 1)
        XCTAssertEqual(store.prepared?.entries.count, 1)
        await package.close()
    }

    func testMotionRecipesKeepTheirMeaning() throws {
        guard case let .spring(spring) = ShellMotionRecipe("spring:0.31:0.22") else { return XCTFail("not a spring") }
        XCTAssertEqual(spring, .spring(response: 0.31, bounce: 0.22))
        guard case .spring(nil) = ShellMotionRecipe("spring:9:0.22") else { return XCTFail("an invalid spring moved") }
        guard case let .curve(curve) = ShellMotionRecipe("0.2,0,0,1") else { return XCTFail("not a curve") }
        XCTAssertEqual(curve, ShellCurve(wire: ShellCurve.custom, custom: "0.2,0,0,1"))
        XCTAssertNotNil(curve)
        guard case .curve(nil) = ShellMotionRecipe("") else { return XCTFail("an empty recipe moved") }
    }
}
