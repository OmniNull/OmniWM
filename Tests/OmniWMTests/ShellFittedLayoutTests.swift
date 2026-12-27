// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMScriptHost
import OmniWMShellCore
import XCTest

@MainActor
final class ShellFittedLayoutTests: XCTestCase {
    private typealias Script = ShellScriptHostTests.Script

    private static let story = "A paragraph with enough words to need several lines in a popout, in a small window "
        + "and even in a window that is twice as wide"

    private func render(_ element: String) throws -> Script {
        let script = try Script("function render(ctx) return \(element) end")
        XCTAssertEqual(script.render().status, OMNI_OK, "\(element): \(script.message)")
        return script
    }

    private func root(_ element: String) throws -> TreeNode {
        try XCTUnwrap(ShellScriptHostTests().decode(render(element).output).first, element)
    }

    private func refusal(_ element: String) throws -> String {
        let script = try Script("function render(ctx) return \(element) end")
        XCTAssertEqual(script.render().status, OMNI_ERR_RUNTIME, element)
        return script.message
    }

    private func height(ofStoryIn width: CGFloat) -> CGFloat {
        CGFloat(ShellTextMeasurer.measure(Self.story, style: 0, width: Float(width), lines: .max).height)
    }

    func testPadTakesOneNumberOrItsSides() throws {
        for (pad, padding) in [
            ("7.3", Insets(left: 7.3, top: 7.3, right: 7.3, bottom: 7.3)),
            ("{ x = 16, top = 12, bottom = 18 }", Insets(left: 16, top: 12, right: 16, bottom: 18)),
            ("{ x = 16, y = 5, left = 2, bottom = 0 }", Insets(left: 2, top: 5, right: 16)),
            ("{ left = 1, top = 2, right = 3, bottom = 4 }", Insets(left: 1, top: 2, right: 3, bottom: 4)),
            ("{ y = 9 }", Insets(top: 9, bottom: 9)),
            ("{}", Insets())
        ] {
            for element in ["row", "column", "box", "stack", "glass"] {
                XCTAssertEqual(try root("ui.\(element){ pad = \(pad) }").layout.padding, padding, "\(element) \(pad)")
            }
        }
        let number = try render("ui.row{ pad = 7.3 }").output
        for sides in ["x = 7.3, y = 7.3", "left = 7.3, top = 7.3, right = 7.3, bottom = 7.3"] {
            XCTAssertEqual(try render("ui.row{ pad = { \(sides) } }").output, number, sides)
        }
    }

    func testAWrongSideOfThePaddingIsRefusedByName() throws {
        for (pad, name) in [
            ("{ lefft = 4 }", "\"lefft\""), ("{ x = 4, horizontal = 4 }", "\"horizontal\""), ("{ 4, 8 }", "\"1\""),
            ("{ [true] = 4 }", "\"boolean\"")
        ] {
            for element in ["row", "stack", "glass"] {
                XCTAssertEqual(
                    try refusal("ui.\(element){ pad = \(pad) }").components(separatedBy: ": ").last,
                    "pad contains an unsupported field \(name)"
                )
            }
        }
        for side in ["x", "y", "left", "top", "right", "bottom"] {
            for value in ["'4'", "0 / 0", "{}"] {
                XCTAssertTrue(
                    try refusal("ui.row{ pad = { \(side) = \(value) } }").contains("\(side) must be a finite number")
                )
            }
        }
    }

    func testWrapIsReadOnTextAndIgnoredWithReserveOrAQuarterTurn() throws {
        for (properties, wraps) in [
            ("wrap = true", true), ("wrap = true, lines = 2", true), ("wrap = true, rotate = 45", true),
            ("wrap = true, rotate = 180", true), ("wrap = false", false), ("lines = 2", false),
            ("wrap = true, reserve = \"Hello\"", false), ("reserve = \"Hello\", wrap = true", false),
            ("wrap = true, rotate = 90", false), ("rotate = -270, wrap = true", false)
        ] {
            XCTAssertEqual(try root("ui.text{ text = \"Hi\", \(properties) }").content.wraps, wraps, properties)
        }
        XCTAssertEqual(try root("ui.text{ text = \"Hi\", wrap = true }").content.lines, 0)
        XCTAssertEqual(
            try render("ui.text{ text = \"Hi\", wrap = false }").output, try render("ui.text{ text = \"Hi\" }").output
        )
        XCTAssertFalse(try root("ui.input{ key = \"field\", wrap = true }").content.wraps)
        for element in ["ui.row{ wrap = false }", "ui.symbol{ name = \"clock\", wrap = false }"] {
            XCTAssertTrue(try refusal(element).contains("wrap requires ui.input or ui.text"))
        }
    }

    func testStretchIsReadOnContainersInALine() throws {
        for element in ["row", "column", "box"] {
            XCTAssertTrue(try root("ui.\(element){ stretch = true }").layout.stretch)
            XCTAssertFalse(try root("ui.\(element){ stretch = false }").layout.stretch)
            XCTAssertFalse(try root("ui.\(element){}").layout.stretch)
        }
    }

    func testAPopoutWiderThanTheScreenIsAsHighAsItsTextNeedsThere() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let room = screen.visibleFrame.insetBy(dx: 8, dy: 8).width
        let words = Int(room / CGFloat(ShellTextMeasurer.measure("word ", style: 0).width)) * 2
        let text = Array(repeating: "word", count: words).joined(separator: " ")
        let widget = try ShellRenderedWidget(name: "wide", source: """
        function render(ctx) return ui.box{ w = 1, h = 1 } end
        function popout(ctx) return ui.column{ ui.text{ text = "\(text)", wrap = true } } end
        """)
        _ = widget.renderPopout()
        let popout = popout(of: widget, on: screen)
        defer { popout.close(animated: false) }
        let height = CGFloat(ShellTextMeasurer.measure(text, style: 0, width: Float(room), lines: .max).height)
        XCTAssertGreaterThan(height, CGFloat(ShellTextMeasurer.measure(text, style: 0).height))
        for _ in 0 ..< 2 {
            XCTAssertTrue(popout.apply(widget.output(OMNI_VIEW_POPOUT), text: widget.text))
            XCTAssertEqual(popout.panel.frame.size, CGSize(width: room, height: height))
            XCTAssertEqual(popout.surface.size, popout.panel.frame.size)
        }
    }

    func testAPopoutThatWasTallerThanTheScreenIsAsHighAsItsNextText() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let line = CGFloat(ShellTextMeasurer.measure("word", style: 0).height)
        let lines = Int(screen.frame.height / line) * 2
        func widget(_ text: String) throws -> ShellRenderedWidget {
            let widget = try ShellRenderedWidget(name: "tall", source: """
            function render(ctx) return ui.box{ w = 1, h = 1 } end
            function popout(ctx) return ui.column{ ui.text{ text = "\(text)", wrap = true } } end
            """)
            _ = widget.renderPopout()
            return widget
        }
        let tall = try widget(Array(repeating: "word", count: lines).joined(separator: "\\n"))
        let sentence = "word word word word word word"
        let short = try widget(sentence)
        let popout = popout(of: tall, on: screen)
        defer { popout.close(animated: false) }
        XCTAssertTrue(popout.apply(tall.output(OMNI_VIEW_POPOUT), text: tall.text))
        XCTAssertLessThan(popout.panel.frame.height, popout.surface.naturalSize.height)

        XCTAssertTrue(popout.apply(short.output(OMNI_VIEW_POPOUT), text: short.text))

        let measured = ShellTextMeasurer.measure(sentence, style: 0)
        XCTAssertEqual(
            popout.panel.frame.size, CGSize(width: CGFloat(measured.width), height: CGFloat(measured.height))
        )
        XCTAssertEqual(popout.surface.size, popout.panel.frame.size)
    }

    func testAPopoutIsMeasuredAgainWhereItsTextFitsOnOneLine() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let line = ShellTextMeasurer.measure(Self.story, style: 0)
        let widget = try ShellRenderedWidget(name: "story", source: """
        function render(ctx) return ui.box{ w = 1, h = 1 } end
        function popout(ctx) return ui.column{ ui.text{ text = "\(Self.story)", wrap = true } } end
        """)
        _ = widget.renderPopout()
        let bar = NSPanel(
            contentRect: CGRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        bar.isReleasedWhenClosed = false
        bar.contentView?.addSubview(widget.surface.view)
        bar.orderFrontRegardless()
        defer { bar.close() }
        let popout = popout(
            of: widget, on: screen, source: ShellAnchorSource(surface: widget.surface, element: .none), edge: .right
        )
        defer { popout.close(animated: false) }
        func leave(_ room: CGFloat) {
            let available = PopupAttachment(sourceFrame: bar.frame, edge: .right)
                .availableSize(in: screen.visibleFrame).width
            bar.setFrameOrigin(CGPoint(x: bar.frame.minX + available - room, y: bar.frame.minY))
        }
        leave(CGFloat(line.width) / 2)
        XCTAssertTrue(popout.apply(widget.output(OMNI_VIEW_POPOUT), text: widget.text))
        XCTAssertGreaterThan(popout.panel.frame.height, CGFloat(line.height))

        leave(CGFloat(line.width) + bar.frame.width)
        popout.refreshAnchor()

        XCTAssertEqual(popout.panel.frame.size, CGSize(width: CGFloat(line.width), height: CGFloat(line.height)))
        XCTAssertEqual(popout.surface.size, popout.panel.frame.size)
    }

    private func popout(
        of widget: ShellRenderedWidget, on screen: NSScreen, source: ShellAnchorSource? = nil,
        edge: PopupAttachment.Edge? = nil
    ) -> ShellPopout {
        ShellPopout(
            widget: "story", key: ShellBarKey(monitor: Monitor.ID(displayId: screen.displayId ?? CGMainDisplayID())),
            anchor: ShellAnchor(
                frame: CGRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.maxY, width: 1, height: 1),
                level: .statusBar
            ),
            source: source, edge: edge, screen: screen, resources: widget.resources, directories: [],
            tracksDismissal: false, onDismiss: {}
        )
    }

    func testAPopoutWithWrappingTextOpensAtItsFullHeight() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let width: CGFloat = 300
        let padding = Insets(left: 16, top: 12, right: 14, bottom: 18)
        let widget = try ShellRenderedWidget(name: "story", source: """
        function render(ctx) return ui.box{ w = 1, h = 1 } end
        function popout(ctx)
            return ui.column{ w = \(width), stretch = true, pad = { left = \(padding.left), top = \(padding.top),
                right = \(padding.right), bottom = \(padding.bottom) }, ui.text{ text = "\(Self.story)", wrap = true } }
        end
        """)
        _ = widget.renderPopout()
        let popout = popout(of: widget, on: screen)
        defer { popout.close(animated: false) }
        XCTAssertTrue(popout.apply(widget.output(OMNI_VIEW_POPOUT), text: widget.text))
        let story = height(ofStoryIn: width - CGFloat(padding.left + padding.right))
        XCTAssertGreaterThan(story, height(ofStoryIn: 0))
        XCTAssertEqual(
            popout.panel.frame.size, CGSize(width: width, height: story + CGFloat(padding.top + padding.bottom))
        )
        XCTAssertEqual(popout.surface.size, popout.panel.frame.size)
    }

    func testAnAppWindowIsFilledAndFittedWithoutItsScript() throws {
        let content = CGSize(width: 480, height: 320)
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: content), styleMask: [.titled, .resizable], backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        let widget = try ShellRenderedWidget(name: "window", source: """
        function window(ctx)
            return ui.stack{ w = \(content.width), h = \(content.height),
                ui.column{ key = "page", grow = 1, stretch = true,
                    ui.text{ key = "story", text = "\(Self.story)", wrap = true } } }
        end
        """)
        _ = widget.renderWindow()
        let output = widget.output(OMNI_VIEW_WINDOW)
        let slot = ShellAppRuntime.Slot(
            id: UUID(), viewName: "window", window: window, resources: widget.resources,
            folder: FileManager.default.temporaryDirectory
        )
        XCTAssertTrue(slot.surface.apply(output, text: widget.text))
        let elsewhere = ShellWidgetSurface(scale: 2, resources: widget.resources, directories: [])
        elsewhere.setRootLimit(content)
        XCTAssertTrue(elsewhere.apply(output, text: widget.text))
        for (surface, fills) in [(slot.surface, true), (elsewhere, false)] {
            let page = try XCTUnwrap(surface.layout.handle(forKey: "page"))
            let story = try XCTUnwrap(surface.layout.handle(forKey: "story"))
            for size in [content, CGSize(width: content.width / 2, height: content.height), content] {
                surface.setRootLimit(size)
                XCTAssertEqual(surface.size, size)
                let height = height(ofStoryIn: size.width)
                let frame = CGRect(surface.layout.core.layoutFrame(of: page))
                XCTAssertEqual(frame.size, CGSize(width: size.width, height: fills ? size.height : height))
                XCTAssertEqual(
                    CGRect(surface.layout.core.layoutFrame(of: story)),
                    CGRect(x: 0, y: 0, width: size.width, height: height)
                )
            }
        }
    }
}
