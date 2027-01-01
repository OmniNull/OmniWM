// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWMShellCore
import XCTest

private enum StandInText {
    static let letterWidth: Float = 10
    static let lineHeight: Float = 12

    static func size(_ letters: UInt32, in room: Float = .infinity, lines: UInt8 = 0) -> Size2 {
        let fitting = room.isFinite ? max(1, (room / letterWidth).rounded(.down)) : Float(letters)
        let needed = (Float(letters) / fitting).rounded(.up)
        return Size2(
            width: min(Float(letters), fitting) * letterWidth,
            height: (lines == 0 ? needed : min(needed, Float(lines))) * lineHeight
        )
    }

    static let measure: MeasureText = { _, letters, _, _, _, width, height in
        let size = StandInText.size(letters)
        width.pointee = size.width
        height.pointee = size.height
    }

    static let shape: ShapeText = { calls, entry, letters, _, _, _, room, lines, width, height in
        calls?.assumingMemoryBound(to: Int.self).pointee += 1
        entry?.pointee = letters
        let size = StandInText.size(letters, in: room, lines: lines)
        width.pointee = size.width
        height.pointee = size.height
    }
}

private struct Element {
    var node: TreeNode
    var children: [Element] = []

    static func text(
        _ key: UInt64, _ letters: UInt32, lines: UInt8 = 0, wraps: Bool = true, maxWidth: Float = 0,
        color: Color = .clear, _ layout: LayoutStyle = LayoutStyle()
    ) -> Element {
        var content = Content(text: letters, color: color, maxWidth: maxWidth, lines: lines)
        content.wraps = wraps
        return Element(node: TreeNode(kind: .label, subtreeEnd: 0, key: key, layout: layout, content: content))
    }

    static func box(_ key: UInt64, _ width: Float, _ height: Float) -> Element {
        Element(node: TreeNode(
            kind: .box, subtreeEnd: 0, key: key, layout: LayoutStyle(width: width, height: height)
        ))
    }

    static func container(
        _ key: UInt64, _ layout: LayoutStyle, scrolls: Bool = false, _ children: Element...
    ) -> Element {
        Element(
            node: TreeNode(
                kind: .group, subtreeEnd: 0, key: key, layout: layout, content: Content(scrolls: scrolls)
            ),
            children: children
        )
    }

    func nodes(from index: Int = 0) -> [TreeNode] {
        var nodes = [node]
        for child in children { nodes += child.nodes(from: index + nodes.count) }
        nodes[0].subtreeEnd = Int32(index + nodes.count)
        return nodes
    }
}

private final class FittedTree {
    private(set) var core = SurfaceCore(capacity: 16)
    private var patches = PatchBuffer(capacity: 64)
    private let calls = UnsafeMutablePointer<Int>.allocate(capacity: 1)
    private static let host: UInt64 = 1000

    init(fillsWindow: Bool = false, _ tree: Element? = nil, window: Size2? = nil) {
        calls.initialize(to: 0)
        core.rootFillsLimit = fillsWindow
        if let window { resize(window.width, window.height) }
        if let tree { apply(tree) }
    }

    deinit {
        calls.deallocate()
    }

    @discardableResult
    func apply(_ tree: Element) -> Int {
        calls.pointee = 0
        patches.removeAll()
        let tree = core.rootFillsLimit ? .container(Self.host, LayoutStyle(axis: .overlay), tree) : tree
        tree.nodes().withUnsafeBufferPointer {
            core.apply($0, measure: StandInText.measure, shape: StandInText.shape, context: calls, into: &patches)
        }
        return calls.pointee
    }

    @discardableResult
    func resize(_ width: Float, _ height: Float = .infinity) -> Int {
        calls.pointee = 0
        patches.removeAll()
        core.setRootLimit(Size2(width: width, height: height), into: &patches)
        return calls.pointee
    }

    var patchCount: Int {
        patches.count
    }

    var sentText: [UInt64] {
        (0 ..< patches.count).compactMap { index in
            guard case let .setShapedText(handle) = patches.op(at: index) else { return nil }
            return core.key(of: handle)
        }.sorted()
    }

    func patch(_ index: Int) -> PatchOp {
        patches.op(at: index)
    }

    func handle(_ key: UInt64) -> ElementHandle {
        core.firstHandle(withKey: key) ?? .none
    }

    func frame(_ key: UInt64) -> Rect {
        core.layoutFrame(of: handle(key))
    }

    var frames: [UInt64: Rect] {
        let elements = core.elements(matching: { _ in true })
        return Dictionary(uniqueKeysWithValues: elements.map { (core.key(of: $0), core.layoutFrame(of: $0)) })
    }

    func releasedText() -> [UInt32] {
        var released: [UInt32] = []
        core.takeReleasedText { released.append($0) }
        return released
    }
}

private extension Rect {
    var bits: [UInt32] {
        [x, y, width, height].map(\.bitPattern)
    }
}

extension ShellSurfaceCoreTests {
    func testATitleGivesWayAndTheButtonKeepsItsWidth() {
        let letters: UInt32 = 20
        let title = StandInText.size(letters)
        let button = Size2(width: 60, height: 20)
        let gap: Float = 8
        let tree = FittedTree(.container(
            1, LayoutStyle(gap: gap),
            .text(2, letters, lines: 1, LayoutStyle(grow: 1)), .box(3, button.width, button.height)
        ))
        let whole = title.width + gap + button.width
        for window in [whole * 2, whole, whole / 2, gap + button.width + 1, button.width] {
            tree.resize(window)
            let room = max(0, min(title.width, window - gap - button.width))
            XCTAssertEqual(tree.frame(2), Rect(
                x: 0, y: (button.height - title.height) / 2, width: room, height: title.height
            ), "\(window)")
            XCTAssertEqual(tree.frame(3), Rect(
                x: room + gap, y: 0, width: button.width, height: button.height
            ), "\(window)")
        }
    }

    func testCardsInAStretchedRowAreAsHighAsTheHighest() {
        let padding = Insets(left: 16, top: 14, right: 12, bottom: 18)
        let gap: Float = 10
        let badge: Float = 5
        let texts: [UInt64: UInt32] = [4: 3, 6: 70]
        func card(_ key: UInt64, _ text: UInt64) -> Element {
            .container(
                key, LayoutStyle(axis: .column, width: 0, grow: 1, padding: padding, stretch: true),
                .text(text, texts[text]!)
            )
        }
        let row = Element.container(
            2, LayoutStyle(gap: gap, centerCross: false, stretch: true), card(3, 4), card(5, 6), .box(7, badge, badge)
        )
        let tree = FittedTree(
            fillsWindow: true, .container(1, LayoutStyle(axis: .column, grow: 1, stretch: true), row),
            window: Size2(width: 500, height: 400)
        )
        for window in [500, 300, 221.5, 100] as [Float] {
            tree.resize(window, 400)
            let card = (window - gap * 2 - badge) / 2
            let room = card - padding.left - padding.right
            let highest = texts.values.map { StandInText.size($0, in: room).height }.max()!
                + padding.top + padding.bottom
            XCTAssertEqual(tree.frame(2), Rect(x: 0, y: 0, width: window, height: highest), "\(window)")
            XCTAssertEqual(tree.frame(3), Rect(x: 0, y: 0, width: card, height: highest), "\(window)")
            XCTAssertEqual(tree.frame(5), Rect(x: card + gap, y: 0, width: card, height: highest), "\(window)")
            XCTAssertEqual(tree.frame(7), Rect(
                x: card * 2 + gap * 2, y: 0, width: badge, height: badge
            ), "\(window)")
            for (key, letters) in texts {
                XCTAssertEqual(tree.frame(key), Rect(
                    x: padding.left, y: padding.top, width: room, height: StandInText.size(letters, in: room).height
                ), "\(window)")
            }
        }
    }

    private func page(letters: UInt32 = 40, color: Color = .clear) -> Element {
        .container(
            1, LayoutStyle(axis: .column, grow: 1, gap: 6, padding: Insets(left: 7.3, right: 4.1), stretch: true),
            .container(2, LayoutStyle(gap: 5), .text(3, 12, lines: 1, LayoutStyle(grow: 1)), .box(4, 50, 20)),
            .text(5, letters, color: color), .text(11, 26),
            .container(
                6, LayoutStyle(gap: 5, stretch: true),
                .container(7, LayoutStyle(axis: .column, width: 0, grow: 1, stretch: true), .text(8, 9)),
                .container(9, LayoutStyle(axis: .column, width: 0, grow: 1, stretch: true), .text(10, 33))
            )
        )
    }

    func testReturningToAWidthRestoresItsFrames() {
        let narrow = Size2(width: 173, height: 400)
        let wide = Size2(width: 420, height: 400)
        let tree = FittedTree(fillsWindow: true, page(), window: narrow)
        let first = tree.frames
        tree.resize(wide.width, wide.height)
        XCTAssertNotEqual(tree.frames, first)
        XCTAssertEqual(tree.frames, FittedTree(fillsWindow: true, page(), window: wide).frames)
        tree.resize(narrow.width, narrow.height)
        XCTAssertEqual(tree.frames, first)
        XCTAssertEqual(tree.resize(narrow.width, narrow.height), 0)
        XCTAssertEqual(tree.patchCount, 0)
        XCTAssertEqual(tree.apply(page()), 0)
        XCTAssertEqual(tree.patchCount, 0)
    }

    func testOnlyAChangedTextIsMeasuredAgain() {
        let window = Size2(width: 173, height: 400)
        let short: UInt32 = 40
        let long: UInt32 = 90
        let tree = FittedTree(fillsWindow: true, page(letters: short), window: window)
        let first = tree.frames
        let alone = FittedTree(fillsWindow: true, window: window)
        let once = alone.apply(.text(5, long, LayoutStyle(grow: 1)))
        XCTAssertGreaterThan(once, 0)
        XCTAssertEqual(tree.apply(page(letters: long)), once)
        XCTAssertEqual(tree.sentText, [5])
        let room = first[5]!.width
        let lower = StandInText.size(long, in: room).height - StandInText.size(short, in: room).height
        XCTAssertGreaterThan(lower, 0)
        XCTAssertEqual(tree.frame(5).height, first[5]!.height + lower)
        XCTAssertEqual(tree.frame(6).y, first[6]!.y + lower)

        XCTAssertEqual(tree.apply(page(letters: long, color: Color(packed: 0xFF00_00FF))), 0)
        XCTAssertEqual(tree.sentText, [5])
        XCTAssertEqual(tree.patchCount, 1)
    }

    func testWrappingTextIsSentOnceForEveryNewWidth() {
        let texts: [UInt64] = [3, 5, 8, 10, 11]
        let tree = FittedTree(fillsWindow: true, page(), window: Size2(width: 173, height: 400))
        XCTAssertEqual(tree.sentText, texts)
        tree.resize(190, 400)
        XCTAssertEqual(tree.sentText, texts)
        tree.resize(190, 300)
        XCTAssertEqual(tree.sentText, [])
        var wider = page(letters: 41, color: Color(packed: 0xFF00_00FF))
        wider.node.layout.padding.left += 8
        tree.apply(wider)
        XCTAssertEqual(tree.sentText, texts)

        var spaced = Element.text(2, 9, wraps: false, LayoutStyle(grow: 1))
        spaced.node.content.letterSpacing = 1
        let row = FittedTree(
            fillsWindow: true, .container(1, LayoutStyle(grow: 1), spaced), window: Size2(width: 200, height: 40)
        )
        XCTAssertEqual(row.sentText, [2])
        row.resize(300, 40)
        XCTAssertEqual(row.frame(2).width, 300)
        XCTAssertEqual(row.sentText, [])
    }

    func testAScrollingRowKeepsItsTextOnOneLine() {
        let letters: UInt32 = 30
        let line = StandInText.size(letters)
        let window = line.width / 3
        func row(scrolls: Bool) -> Element {
            .container(1, LayoutStyle(), scrolls: scrolls, .text(2, letters))
        }
        let tree = FittedTree(row(scrolls: true), window: Size2(width: window, height: .infinity))
        XCTAssertEqual(tree.frame(1), Rect(x: 0, y: 0, width: window, height: line.height))
        XCTAssertEqual(tree.frame(2), Rect(x: 0, y: 0, width: line.width, height: line.height))
        XCTAssertEqual(tree.core.scrollLimit(of: tree.handle(1)), line.width - window)

        tree.apply(row(scrolls: false))
        let wrapped = StandInText.size(letters, in: window).height
        XCTAssertGreaterThan(wrapped, line.height)
        XCTAssertEqual(tree.frame(2), Rect(x: 0, y: 0, width: window, height: wrapped))
        tree.apply(row(scrolls: true))
        XCTAssertEqual(tree.frame(2).width, line.width)
    }

    func testSizesOfTheirOwnWin() {
        let own: Float = 90
        let window: Float = 60
        let letters: UInt32 = 25
        for stretch in [false, true] {
            let tree = FittedTree(
                .container(
                    1, LayoutStyle(axis: .column, centerCross: false, stretch: stretch),
                    .text(2, letters, LayoutStyle(width: own)),
                    .text(3, letters, LayoutStyle(height: own)),
                    .container(4, LayoutStyle(axis: .column, width: own, height: own), .text(5, letters)),
                    .container(6, LayoutStyle(gap: 5), .text(7, letters, LayoutStyle(width: own)), .text(8, letters))
                ), window: Size2(width: window, height: .infinity)
            )
            XCTAssertEqual(tree.frame(2).width, own)
            XCTAssertEqual(tree.frame(2).height, StandInText.size(letters, in: own).height)
            XCTAssertEqual(tree.frame(3).width, window)
            XCTAssertEqual(tree.frame(3).height, own)
            XCTAssertEqual(tree.frame(4).width, own)
            XCTAssertEqual(tree.frame(4).height, own)
            XCTAssertEqual(tree.frame(5).width, own)
            XCTAssertEqual(tree.frame(5).height, StandInText.size(letters, in: own).height)
            XCTAssertEqual(tree.frame(7).width, own)
            XCTAssertEqual(tree.frame(8).width, 0)
        }
    }

    func testMaxWidthLimitsWrappingTextInAWiderFrame() {
        let letters: UInt32 = 35
        let maxWidth: Float = 100
        for stretch in [false, true] {
            let tree = FittedTree(.container(
                1, LayoutStyle(axis: .column, width: maxWidth * 3, centerCross: false, stretch: stretch),
                .text(2, letters, maxWidth: maxWidth)
            ))
            let limited = StandInText.size(letters, in: maxWidth)
            XCTAssertEqual(tree.frame(2), Rect(
                x: 0, y: 0, width: stretch ? maxWidth * 3 : limited.width, height: limited.height
            ))
        }
        let narrow = maxWidth / 2
        let tree = FittedTree(
            .container(1, LayoutStyle(axis: .column), .text(2, letters, maxWidth: maxWidth)),
            window: Size2(width: narrow, height: .infinity)
        )
        XCTAssertEqual(tree.frame(2).width, narrow)
        XCTAssertEqual(tree.frame(2).height, StandInText.size(letters, in: narrow).height)
    }

    func testAStackIsAsHighAsItsTextAndADrawingFillsIt() {
        let letters: UInt32 = 25
        let padding = Insets(left: 6, top: 4, right: 9, bottom: 7)
        let box = Size2(width: 30, height: StandInText.lineHeight / 2)
        let shader = Element(node: TreeNode(kind: .shader, subtreeEnd: 0, key: 2))
        XCTAssertGreaterThan(SurfaceCore.autoShaderSize, StandInText.lineHeight)
        var text = Element.text(3, letters)
        text.node.layout.align = 5
        let tree = FittedTree(.container(
            1, LayoutStyle(axis: .overlay, padding: padding), shader, text, .box(4, box.width, box.height)
        ))
        for room in [StandInText.size(letters).width, 120, box.width] {
            tree.resize(padding.left + room + padding.right)
            let height = StandInText.size(letters, in: room).height
            let whole = Rect(
                x: 0, y: 0, width: padding.left + room + padding.right,
                height: max(height, box.height) + padding.top + padding.bottom
            )
            XCTAssertEqual(tree.frame(1), whole)
            XCTAssertEqual(tree.frame(2), whole)
            XCTAssertEqual(tree.frame(3), Rect(x: padding.left, y: padding.top, width: room, height: height))
        }
    }

    func testAScrollingRowInAStackFitsItsTextToTheRoomItGets() {
        let window: Float = 100
        let badge: Float = 40
        let tree = FittedTree(
            .container(
                1, LayoutStyle(axis: .overlay, width: window),
                .container(
                    2, LayoutStyle(width: window * 3), .text(3, 60),
                    .container(4, LayoutStyle(), scrolls: true, .box(5, badge, 10))
                )
            )
        )
        XCTAssertEqual(tree.frame(2).width, window)
        XCTAssertEqual(tree.frame(3).width, window - badge)
        XCTAssertEqual(tree.frame(3).height, StandInText.size(60, in: window - badge).height)
        XCTAssertEqual(tree.frame(4).width, badge)
    }

    func testAScrollingColumnGivesWayByTheHeightOfItsWrappedText() {
        let letters: UInt32 = 50
        let header: Float = 20
        let window = Size2(width: 100, height: 45)
        let tree = FittedTree(
            .container(
                1, LayoutStyle(axis: .column, stretch: true), .box(2, 10, header),
                .container(3, LayoutStyle(axis: .column, stretch: true), scrolls: true, .text(4, letters))
            ), window: window
        )
        let text = StandInText.size(letters, in: window.width).height
        XCTAssertGreaterThan(text, window.height - header)
        XCTAssertEqual(tree.frame(3), Rect(
            x: 0, y: header, width: window.width, height: window.height - header
        ))
        XCTAssertEqual(tree.frame(4), Rect(x: 0, y: 0, width: window.width, height: text))
        XCTAssertEqual(tree.core.scrollLimit(of: tree.handle(3)), text - (window.height - header))
    }

    func testFreeWidthIsHandedOutOnce() {
        let text = StandInText.size(5)
        let box: Float = 30
        let free: Float = 90
        let grows: [UInt64: Float] = [2: 1, 3: 2]
        let total = grows.values.reduce(0, +)
        var spacer = Element.box(3, box, 10)
        spacer.node.layout.grow = grows[3]!
        let tree = FittedTree(fillsWindow: true, .container(
            1, LayoutStyle(grow: 1), .container(2, LayoutStyle(grow: grows[2]!), .text(4, 5)), spacer
        ), window: Size2(width: text.width + box + free, height: 40))
        XCTAssertEqual(tree.frame(2).width, text.width + free * grows[2]! / total)
        XCTAssertEqual(tree.frame(3).width, box + free * grows[3]! / total)
    }

    func testMissingWidthIsTakenInProportionToTheText() {
        let letters: [UInt64: UInt32] = [2: 30, 3: 10]
        let button: Float = 50
        let tree = FittedTree(.container(
            1, LayoutStyle(), .text(2, letters[2]!), .text(3, letters[3]!), .box(4, button, 10)
        ))
        let natural = letters.mapValues { StandInText.size($0).width }
        let text = natural.values.reduce(0, +)
        for room in [text, text / 2, text / 4, 0] {
            tree.resize(room + button)
            for (key, width) in natural {
                XCTAssertEqual(tree.frame(key).width, width * room / text, "\(room)")
                XCTAssertEqual(tree.frame(key).height, StandInText.size(letters[key]!, in: width * room / text).height)
            }
            XCTAssertEqual(tree.frame(4).width, button)
        }
    }

    func testTextWithEnoughRoomLeavesTheLayoutAsItWas() {
        func tree(wraps: Bool, _ padding: Float) -> Element {
            let inset = Insets(left: padding, top: padding, right: padding / 3, bottom: padding)
            return .container(
                1, LayoutStyle(axis: .column, gap: padding, padding: inset),
                .container(
                    2, LayoutStyle(gap: padding, padding: inset),
                    .text(3, 7, wraps: wraps), .box(4, 11.7, 9), .text(5, 23, wraps: wraps, LayoutStyle(grow: 2))
                ),
                .container(6, LayoutStyle(axis: .overlay, padding: inset), .text(7, 41, wraps: wraps), .box(8, 4, 4)),
                .container(9, LayoutStyle(width: 300.1, padding: inset), .text(10, 4, wraps: wraps), .box(11, 6, 6))
            )
        }
        for step in 0 ..< 200 {
            let padding = Float(step) * 0.173
            let plain = FittedTree(tree(wraps: false, padding)).frames
            let wrapping = FittedTree(tree(wraps: true, padding))
            for (key, frame) in plain {
                let fitted = wrapping.frame(key)
                XCTAssertEqual(fitted.height, frame.height, "\(key) with \(padding)")
                XCTAssertEqual(
                    fitted.width, frame.width, accuracy: SurfaceCore.widthRounding, "\(key) with \(padding)"
                )
            }
        }
    }

    func testATreeWithoutWrappingTextIsLaidOutOnce() {
        let padding: Float = 3.3
        let gap: Float = 1.7
        let letters: UInt32 = 6
        let label = StandInText.size(letters)
        let box = Size2(width: 20.9, height: 31.1)
        let tree = FittedTree()
        let inset = Insets(left: padding, top: padding, right: padding, bottom: padding)
        XCTAssertEqual(tree.apply(.container(
            1, LayoutStyle(gap: gap, padding: inset),
            .text(2, letters, wraps: false), .box(3, box.width, box.height)
        )), 0)
        let height = box.height + padding * 2
        let expected: [UInt64: Rect] = [
            1: Rect(x: 0, y: 0, width: label.width + box.width + gap + padding * 2, height: height),
            2: Rect(x: padding, y: (height - label.height) / 2, width: label.width, height: label.height),
            3: Rect(
                x: padding + (label.width + gap), y: (height - box.height) / 2, width: box.width, height: box.height
            )
        ]
        var frames: [UInt64: Rect] = [:]
        var texts: [UInt32] = []
        for index in 0 ..< tree.patchCount {
            switch tree.patch(index) {
            case let .setFrame(handle, rect): frames[tree.core.key(of: handle)] = rect
            case let .setText(_, text, _, _, _, _, _): texts.append(text)
            case .insert,
                 .setPaint: break
            default: XCTFail("\(tree.patch(index))")
            }
        }
        XCTAssertEqual(frames.mapValues(\.bits), expected.mapValues(\.bits))
        XCTAssertEqual(texts, [letters])
        XCTAssertEqual(tree.sentText, [])
    }

    func testPaddingKeepsChildrenOffEachSide() {
        let padding = Insets(left: 3, top: 5, right: 11, bottom: 17)
        let child = Size2(width: 20, height: 10)
        let size = Size2(width: 100, height: 80)
        let inner = Rect(
            x: padding.left, y: padding.top,
            width: size.width - padding.left - padding.right, height: size.height - padding.top - padding.bottom
        )
        func frame(_ axis: Axis, center: Bool = true, align: UInt8 = 0, stretch: Bool = false) -> Rect {
            var element = Element.box(2, child.width, child.height)
            element.node.layout.align = align
            if stretch {
                element.node.layout.width = -1
                element.node.layout.height = -1
            }
            return FittedTree(.container(1, LayoutStyle(
                axis: axis, width: size.width, height: size.height, padding: padding, centerCross: center,
                stretch: stretch
            ), element)).frame(2)
        }
        let middle = (x: inner.x + (inner.width - child.width) / 2, y: inner.y + (inner.height - child.height) / 2)
        let far = (x: inner.x + inner.width - child.width, y: inner.y + inner.height - child.height)
        for (rect, x, y) in [
            (frame(.row), inner.x, middle.y), (frame(.row, center: false), inner.x, inner.y),
            (frame(.column), middle.x, inner.y), (frame(.column, center: false), inner.x, inner.y),
            (frame(.overlay), middle.x, middle.y), (frame(.overlay, align: 5), inner.x, inner.y),
            (frame(.overlay, align: 10), far.x, far.y)
        ] {
            XCTAssertEqual(rect, Rect(x: x, y: y, width: child.width, height: child.height))
        }
        for center in [false, true] {
            XCTAssertEqual(
                frame(.row, center: center, stretch: true), Rect(x: inner.x, y: inner.y, width: 0, height: inner.height)
            )
            XCTAssertEqual(
                frame(.column, center: center, stretch: true),
                Rect(x: inner.x, y: inner.y, width: inner.width, height: 0)
            )
        }
        for axis in [Axis.row, .column, .overlay] {
            let tree = FittedTree(.container(
                1, LayoutStyle(axis: axis, padding: padding), .box(2, child.width, child.height)
            ))
            XCTAssertEqual(tree.core.rootSize, Size2(
                width: child.width + padding.left + padding.right, height: child.height + padding.top + padding.bottom
            ))
        }
    }

    func testAStackSmallerThanItsPaddingLeavesAScrollingChildNoRoom() {
        let tree = FittedTree(
            .container(
                1, LayoutStyle(axis: .overlay, padding: Insets(left: 30, top: 30, right: 30, bottom: 30)),
                .container(2, LayoutStyle(), scrolls: true, .box(3, 80, 10)),
                .container(4, LayoutStyle(axis: .column), scrolls: true, .box(5, 10, 80))
            ), window: Size2(width: 40, height: 40)
        )
        XCTAssertEqual(tree.frame(2).width, 0)
        XCTAssertEqual(tree.frame(4).height, 0)
    }

    func testOnlyAGrowingOuterElementOfAWindowTakesTheWindow() {
        let window = Size2(width: 300, height: 200)
        let letters: UInt32 = 45
        for fillsWindow in [false, true] {
            for grow in [0, 1] as [Float] {
                let tree = FittedTree(
                    fillsWindow: fillsWindow,
                    .container(1, LayoutStyle(axis: .column, grow: grow, stretch: true), .text(2, letters)),
                    window: window
                )
                let height = StandInText.size(letters, in: window.width).height
                let fills = fillsWindow && grow > 0
                XCTAssertEqual(tree.core.rootFrame, Rect(
                    x: 0, y: 0, width: window.width, height: fills ? window.height : height
                ))
                XCTAssertEqual(tree.frame(1), tree.core.rootFrame)
                tree.resize(window.width * 2, window.height)
                XCTAssertEqual(
                    tree.core.rootFrame.width, fills ? window.width * 2 : StandInText.size(letters).width
                )
                XCTAssertEqual(tree.frame(1), tree.core.rootFrame)
            }
        }
    }

    func testTextInAFillingGlassIsFittedToTheWidthOfTheGlass() {
        let letters: UInt32 = 45
        let width: Float = 200
        var glass = Element.container(2, LayoutStyle(), .text(3, letters))
        glass.node.kind = .glass
        let tree = FittedTree(.container(
            1, LayoutStyle(axis: .overlay, width: width, height: 300, padding: Insets(left: 15, right: 15)), glass
        ))
        XCTAssertEqual(tree.frame(2).width, width)
        XCTAssertEqual(tree.frame(3).width, width)
        XCTAssertEqual(tree.frame(3).height, StandInText.size(letters, in: width).height)
    }

    func testTheRootSizeIsTheWholeHeightOfItsText() {
        let letters: [UInt32] = [64, 23]
        let width: Float = 150
        let gap: Float = 7
        func whole(in width: Float) -> Float {
            letters.map { StandInText.size($0, in: width).height }.reduce(gap, +)
        }
        let height = whole(in: width)
        let tree = FittedTree(.container(
            1, LayoutStyle(axis: .column, width: width, gap: gap, stretch: true), .text(2, letters[0]), .text(
                3,
                letters[1]
            )
        ))
        XCTAssertEqual(tree.core.rootSize, Size2(width: width, height: height))
        tree.resize(.infinity, height / 2)
        XCTAssertEqual(tree.core.rootFrame.height, height / 2)
        XCTAssertEqual(tree.core.rootSize, Size2(width: width, height: height))
        tree.resize(width / 2)
        XCTAssertEqual(tree.core.rootFrame.width, width / 2)
        XCTAssertEqual(tree.core.rootSize, Size2(width: width, height: whole(in: width / 2)))
    }

    func testAnEmptiedTextGivesItsEntryBackAndKeepsItsReserve() {
        let letters: UInt32 = 8
        let reserve: UInt32 = 12
        func text(_ letters: UInt32) -> Element {
            var text = Element.text(1, letters, wraps: false)
            text.node.content.letterSpacing = 1
            text.node.content.reserve = reserve
            return text
        }
        let tree = FittedTree(text(letters))
        XCTAssertEqual(tree.core.shapedText(of: tree.handle(1)), letters)
        XCTAssertEqual(tree.sentText, [1])
        XCTAssertEqual(tree.core.rootSize, StandInText.size(reserve))
        tree.apply(text(0))
        XCTAssertEqual(tree.releasedText(), [letters])
        XCTAssertEqual(tree.core.shapedText(of: tree.handle(1)), 0)
        XCTAssertEqual(tree.sentText, [])
        XCTAssertEqual(tree.patchCount, 1)
        guard case .setText(_, text: 0, _, _, _, _, _) = tree.patch(0) else { return XCTFail("\(tree.patch(0))") }
        XCTAssertEqual(tree.core.rootSize, StandInText.size(reserve))
        XCTAssertEqual(FittedTree(text(0)).core.rootSize, StandInText.size(reserve))
    }

    func testTextInsideAnElementThatMeasuresNoChildrenIsStillSent() {
        for wraps in [false, true] {
            var text = Element.text(2, 8, wraps: wraps)
            text.node.content.letterSpacing = 1
            let symbol = TreeNode(kind: .symbol, subtreeEnd: 0, key: 1, layout: LayoutStyle(width: 14, height: 14))
            let tree = FittedTree(Element(node: symbol, children: [text]))
            XCTAssertEqual(tree.core.shapedText(of: tree.handle(2)), 0)
            XCTAssertEqual(tree.sentText, [2])
        }
    }
}
