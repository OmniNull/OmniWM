// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreText
@testable import OmniWM
import OmniWMScriptHost
import OmniWMShellCore
import QuartzCore
import XCTest

@MainActor
final class ShellShapedTextStoreTests: XCTestCase {
    private struct Label {
        let text: String
        var content: Content
        var number: UInt32 = 0

        init(_ text: String, id: Int, lines: UInt8) {
            self.text = text
            content = Content()
            content.text = UInt32(id)
            content.wraps = true
            content.lines = lines
        }
    }

    private struct Shown: Equatable {
        let starts: [Int]
        let cut: Bool
    }

    private static let sentence = "Every window keeps its place while the text beside it finds new line ends"

    private func store(_ labels: [Label]) -> ShellTextStore {
        let store = ShellTextStore()
        for label in labels {
            var record = omni_wire_string(id: label.content.text, length: UInt32(label.text.utf8.count))
            store.ingest(withUnsafeBytes(of: &record) { Array($0) } + Array(label.text.utf8), count: 1)
        }
        return store
    }

    @discardableResult
    private func shape(_ label: inout Label, in store: ShellTextStore, room: Float) -> Size2 {
        var width: Float = 0
        var height: Float = 0
        shellShapeText(
            UnsafeMutableRawPointer(store.table), &label.number, label.content.text, label.content.style,
            label.content.letterSpacing, label.content.lineHeight, room, label.content.lines, &width, &height
        )
        return Size2(width: width, height: height)
    }

    private func living(_ store: ShellTextStore) -> Int {
        store.entries.count { $0 != nil }
    }

    private func tree(width: CGFloat, _ edit: (inout omni_wire_node) -> Void) -> [UInt8] {
        var node = ShellBackingScaleFixture.node(.label, size: CGSize(width: width, height: 40))
        node.text = 1
        node.subtree_end = 1
        edit(&node)
        var header = omni_wire_header()
        header.magic = UInt32(OMNI_WIRE_MAGIC)
        header.node_count = 1
        return withUnsafeBytes(of: &header) { Array($0) } + withUnsafeBytes(of: &node) { Array($0) }
    }

    private func commands(_ surface: ShellWidgetSurface, _ text: ShellTextStore) -> [ShellTextPicture] {
        surface.commands(text: text).compactMap {
            if case let .shapedText(_, picture, _, _, _) = $0 { picture } else { nil }
        }
    }

    func testManyWidthsShapeNothingNewAndRedrawOnlyWhatLooksDifferent() throws {
        let widths = 240
        let words = Self.sentence.split(separator: " ")
        var labels = (1 ... 12).map { index in
            Label(words.prefix(index).joined(separator: " "), id: index, lines: UInt8(index % 4))
        }
        let store = store(labels)
        let font = store.font(0)
        let widest = labels.indices.reduce(Float(0)) { max($0, shape(&labels[$1], in: store, room: .infinity).width) }
        let shaped = store.entries.map { $0?.text }
        XCTAssertEqual(living(store), labels.count)
        XCTAssertEqual(Set(labels.map(\.number)).count, labels.count)
        var shown = [Shown?](repeating: nil, count: labels.count)
        var pictures = 0
        for step in 0 ..< widths {
            let room = widest * Float(abs(widths / 2 - step)) / Float(widths / 2) + 1
            for index in labels.indices {
                shape(&labels[index], in: store, room: room)
                let ends = ShellTextMeasureTests.lineEnds(
                    ShellTextMeasureTests.attributed(labels[index].text, font), room: room,
                    limit: Int(labels[index].content.lines)
                )
                let next = Shown(starts: ends.starts, cut: ends.cut)
                let picture = store.picture(labels[index].number, of: labels[index].content, in: room)
                XCTAssertEqual(picture != nil, next.cut || next != shown[index], "\(labels[index].text) in \(room)")
                if let picture {
                    XCTAssertTrue(picture.text === shaped[Int(labels[index].number) - 1])
                    XCTAssertEqual(picture.layout.starts, next.starts)
                    pictures += 1
                }
                shown[index] = next
            }
        }
        XCTAssertLessThan(pictures, widths * labels.count / 2)
        XCTAssertEqual(living(store), labels.count)
        for (entry, text) in zip(store.entries, shaped) { XCTAssertTrue(entry?.text === text) }

        let numbers = labels.map(\.number)
        for number in numbers.dropFirst(3) { store.release(number) }
        XCTAssertEqual(living(store), 3)
        var next = labels[5]
        next.number = 0
        shape(&next, in: store, room: .infinity)
        XCTAssertTrue(numbers.dropFirst(3).contains(next.number))
        XCTAssertEqual(store.entries.count, labels.count)
        XCTAssertEqual(living(store), 4)
    }

    func testANewTextOrStyleReplacesTheShapeUnderTheSameNumber() throws {
        var labels = [Label("First", id: 1, lines: 0), Label("Second text", id: 2, lines: 0)]
        let store = store(labels)
        let first = shape(&labels[0], in: store, room: .infinity)
        let number = labels[0].number
        for change in [
            { (content: inout Content) in content.text = 2 },
            { $0.style = 3 },
            { $0.letterSpacing = 200 },
            { $0.lineHeight = 4000 }
        ] {
            let previous = try XCTUnwrap(store.entries[Int(number) - 1]?.text)
            change(&labels[0].content)
            XCTAssertNotEqual(shape(&labels[0], in: store, room: .infinity), first)
            XCTAssertEqual(labels[0].number, number)
            XCTAssertFalse(store.entries[Int(number) - 1]?.text === previous)
            XCTAssertNotNil(store.picture(number, of: labels[0].content, in: .infinity))
        }
        XCTAssertEqual(store.entries.count, 1)
    }

    func testReservedTextIsMeasuredOnceAndKeepsNoEntry() {
        var label = Label("100%", id: 1, lines: 1)
        let store = store([label])
        label.content.letterSpacing = 150
        var sizes: [Size2] = []
        for _ in 0 ..< 2 {
            var width: Float = 0
            var height: Float = 0
            shellShapeText(
                UnsafeMutableRawPointer(store.table), nil, label.content.text, label.content.style,
                label.content.letterSpacing, label.content.lineHeight, .infinity, label.content.lines, &width, &height
            )
            sizes.append(Size2(width: width, height: height))
        }
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(store.wrapped.count, 1)
        XCTAssertEqual(sizes[0], sizes[1])
        XCTAssertEqual(sizes[0], shape(&label, in: store, room: .infinity))
    }

    func testEntriesFollowTheLabelsOfALayoutAndGoBackToTheirStore() throws {
        let widget = try ShellRenderedWidget(name: "shaped", source: """
        function render(ctx)
            local rows = {}
            for index = 1, ctx.data.seconds do
                rows[index] = ui.text{ key = tostring(index), text = "Row " .. index, letterSpacing = ctx.data.cpu }
            end
            return ui.column(rows)
        end
        """)
        func render(rows: Int, spacing: Double) {
            widget.set("seconds") { $0.number(Double(rows)) }
            widget.set("cpu") { $0.number(spacing) }
            widget.render(ShellBarData())
        }
        for (rows, spacing) in [(4, 1.0), (6, 1.0), (2, 1.0), (2, 0.5), (2, 0), (5, 0.5)] {
            render(rows: rows, spacing: spacing)
            XCTAssertEqual(living(widget.text), spacing == 0 ? 0 : rows, "\(rows) rows")
        }
        XCTAssertEqual(widget.text.entries.count, 6)

        let nodes = widget.output()
        let other = ShellTextStore()
        for id in 1 ..< widget.text.strings.count {
            let string = widget.text.strings[id]
            var record = omni_wire_string(id: UInt32(id), length: UInt32(string.utf8.count))
            other.ingest(withUnsafeBytes(of: &record) { Array($0) } + Array(string.utf8), count: 1)
        }
        let size = widget.surface.size
        XCTAssertTrue(widget.surface.apply(nodes, text: other))
        XCTAssertEqual(living(widget.text), 0)
        XCTAssertEqual(living(other), 5)
        XCTAssertEqual(widget.surface.size, size)

        widget.surface.reset(text: widget.text)
        XCTAssertEqual(living(other), 0)

        var layout: ShellWidgetLayout? = ShellWidgetLayout()
        XCTAssertEqual(layout?.apply(nodes, text: other), true)
        XCTAssertEqual(living(other), 5)
        layout = nil
        XCTAssertEqual(living(other), 0)
        XCTAssertEqual(other.freeNumbers.count, other.entries.count)
    }

    func testANewTextTableRedrawsATextThatTookAnOldNumber() throws {
        for spacing: Int16 in [0, 100] {
            let surface = ShellBackingScaleFixture(scale: 2).surface
            let tree = tree(width: 60) { $0.letter_spacing = spacing }
            var drawn: [String] = []
            for text in ["Open", "Quit", "Quit"] {
                let store = store([Label(text, id: 1, lines: 1)])
                XCTAssertTrue(surface.layout.apply(tree, text: store))
                for command in surface.commands(text: store) {
                    switch command {
                    case let .text(_, text, _, _, _, _, _, _):
                        drawn.append(text)
                    case let .shapedText(_, picture, _, _, _):
                        XCTAssertTrue(picture.text === store.entries.first??.text)
                        drawn.append(text)
                    default:
                        continue
                    }
                }
            }
            XCTAssertEqual(drawn, ["Open", "Quit", "Quit"])
        }
    }

    func testANewColorKeepsTheShapeAndNothingNewDrawsNothing() throws {
        let widget = try ShellRenderedWidget(name: "colors", source: """
        function render(ctx)
            return ui.text{ text = "Title", letterSpacing = 1, color = ctx.data.cpu == 1 and "accent" or "error" }
        end
        """)
        widget.set("cpu") { $0.number(0) }
        XCTAssertTrue(widget.surface.layout.apply(widget.barTree(), text: widget.text))
        let first = try XCTUnwrap(commands(widget.surface, widget.text).first)
        XCTAssertTrue(commands(widget.surface, widget.text).isEmpty)
        widget.set("cpu") { $0.number(1) }
        XCTAssertTrue(widget.surface.layout.apply(widget.barTree(), text: widget.text))
        let second = try XCTUnwrap(commands(widget.surface, widget.text).first)
        XCTAssertTrue(first.text === second.text)
    }

    func testAWrappedLabelIsRedrawnForItsFinalWidthOnlyWhenItLooksDifferent() throws {
        let surface = ShellBackingScaleFixture(scale: 2).surface
        let store = store([Label(Self.sentence, id: 1, lines: 0)])
        func pictures(width: CGFloat, lines: UInt8) -> [ShellTextPicture] {
            let tree = tree(width: width) {
                $0.lines = lines
                $0.behavior_flags = UInt32(OMNI_NODE_BEHAVIOR_WRAP)
            }
            XCTAssertTrue(surface.layout.apply(tree, text: store))
            let patched = commands(surface, store)
            guard case let .shapedText(_, picture, _, _, _)? = surface
                .shapedTextCommand(surface.layout.core.rootHandle, text: store) else { return patched }
            return patched + [picture]
        }
        let text = ShellTextMeasureTests.attributed(Self.sentence, store.font(0))
        let widest = CGFloat(ShellTextMeasurer.measure(Self.sentence, style: 0).width)
        let rooms = stride(from: widest, to: widest / 4, by: -5)
        var shown: [Int]?
        for room in rooms {
            let starts = ShellTextMeasureTests.lineEnds(text, room: Float(room), limit: 0).starts
            let drawn = pictures(width: room, lines: 0).map(\.layout.starts)
            XCTAssertEqual(drawn, starts == shown ? [] : [starts], "\(room)")
            shown = starts
        }
        for room in rooms {
            let drawn = pictures(width: room, lines: 1)
            XCTAssertEqual(drawn.map(\.layout.cut), [room < widest], "\(room)")
        }
    }

    func testAWiderFrameThanMaxWidthIsDrawnWithTheLinesTheLayoutCounted() throws {
        let widget = try ShellRenderedWidget(name: "narrow", source: """
        function render()
            return ui.column{ w = 400, stretch = true, ui.text{ text = "\(Self.sentence)", wrap = true, maxWidth = 120 } }
        end
        """)
        let layout = widget.surface.layout
        XCTAssertTrue(layout.apply(widget.barTree(), text: widget.text))
        let label = try XCTUnwrap(layout.core.elements { $0.isShaped }.first)
        let picture = try XCTUnwrap(commands(widget.surface, widget.text).first)
        XCTAssertGreaterThan(layout.core.layoutFrame(of: label).width, layout.core.content(of: label).maxWidth)
        XCTAssertEqual(picture.layout.size.height, layout.core.layoutFrame(of: label).height)
    }

    func testADisplayChangeDrawsShapedTextAgainAlsoBeforeItsFirstPicture() async throws {
        let widget = try ShellRenderedWidget(name: "display", source: """
        function render() return ui.text{ text = "Title", letterSpacing = 1, lineHeight = 24 } end
        """, scale: 1)
        let surface = widget.surface
        XCTAssertTrue(surface.layout.apply(widget.barTree(), text: widget.text))
        XCTAssertTrue(surface.updateDisplayContext(scale: 2))
        let commands = surface.commands(text: widget.text)
        await ShellBackingScaleFixture.submit(commands, to: surface.scene)
        let slot = surface.layout.core.rootHandle.slot
        func height() throws -> Int {
            try ShellLayerScene.engineQueue.sync {
                (try XCTUnwrap(surface.scene.layers[slot]?.contents) as! CGImage).height
            }
        }
        XCTAssertEqual(try height(), 24 * 2)
        for scale: CGFloat in [1, 2] {
            XCTAssertTrue(surface.updateDisplayContext(scale: scale))
            XCTAssertEqual(try height(), Int(24 * scale))
        }
    }

    func testALabelInsideAnElementThatMeasuresNoChildrenIsDrawnToo() throws {
        let widget = try ShellRenderedWidget(name: "badge", source: """
        function render() return ui.symbol{ name = "bell", ui.text{ text = "3", letterSpacing = 1 } } end
        """)
        XCTAssertTrue(widget.surface.layout.apply(widget.barTree(), text: widget.text))
        XCTAssertEqual(commands(widget.surface, widget.text).count, 1)
        XCTAssertEqual(living(widget.text), widget.surface.layout.core.elements {
            $0.isShaped
        }.count { widget.surface.layout.core.shapedText(of: $0) != 0 })
    }

    func testOnlyTextTakesTheShapeNames() throws {
        for (element, kind) in [
            ("ui.symbol{ name = 'cpu', letterSpacing = 1, lineHeight = 20 }", ElementKind.symbol),
            ("ui.input{ key = 'field', text = 'a', letterSpacing = 1, lineHeight = 20 }", .input),
            ("ui.text{ letterSpacing = 1, lineHeight = 20 }", .label)
        ] {
            let script = try ShellScriptHostTests.Script("function render() return \(element) end")
            XCTAssertEqual(script.render().status, OMNI_OK, script.message)
            let node = try XCTUnwrap(ShellScriptHostTests().decode(script.output).first)
            XCTAssertEqual(node.kind, kind)
            XCTAssertFalse(node.content.isShaped, element)
        }
    }

    func testSpacingAndLineHeightStayWithinTheirLimits() throws {
        let spacing = 100.0
        let heights = 1.0 ... 655.0
        for (value, sent) in [
            ("-0.4", -0.4), ("500", spacing), ("-500", -spacing), ("math.huge", 0), ("0/0", 0), ("'wide'", 0)
        ] {
            let script = try ShellScriptHostTests.Script(
                "function render() return ui.text{ text = 'a', letterSpacing = \(value) } end"
            )
            XCTAssertEqual(script.render().status, OMNI_OK, script.message)
            let node = try XCTUnwrap(ShellScriptHostTests().decode(script.output).first)
            XCTAssertEqual(Double(node.content.letterSpacing), (sent * 100).rounded(), value)
            XCTAssertEqual(ShellVM.problems(in: script.vm).count, sent == 0 ? 1 : 0, value)
        }
        for (value, sent, problems) in [
            ("17.5", 17.5, 0), ("9999", heights.upperBound, 0), ("0.25", heights.lowerBound, 0), ("0", 0, 0),
            ("-3", 0, 1), ("'tall'", 0, 1)
        ] {
            let script = try ShellScriptHostTests.Script(
                "function render() return ui.text{ text = 'a', lineHeight = \(value) } end"
            )
            XCTAssertEqual(script.render().status, OMNI_OK, script.message)
            let node = try XCTUnwrap(ShellScriptHostTests().decode(script.output).first)
            XCTAssertEqual(Double(node.content.lineHeight), sent * 100, value)
            XCTAssertEqual(ShellVM.problems(in: script.vm).count, problems, value)
        }
    }
}
