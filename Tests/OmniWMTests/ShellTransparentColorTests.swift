// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMShellCore
import XCTest

@MainActor
final class ShellTransparentColorTests: XCTestCase {
    private func widget(_ element: String) throws -> ShellRenderedWidget {
        let resources = ShellResources(motion: MotionPolicy(animationsEnabled: false), windowIcon: { name in
            guard name != "missing" else { return nil }
            let icon = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { @Sendable rect in
                NSColor.black.setFill()
                rect.fill()
                return true
            }
            icon.isTemplate = name == "template"
            return icon
        })
        let widget = try ShellRenderedWidget(
            name: "color", source: "function render(ctx) return \(element) end", resources: resources
        )
        widget.render(ShellBarData())
        return widget
    }

    private func pixels(_ element: String) throws -> [UInt8] {
        let widget = try widget(element)
        let crop = CGRect(origin: .zero, size: widget.surface.size).integral
        return try VitreusFixture.pixels(widget, crop: crop, scale: Int(widget.surface.scale))
    }

    func testAFullyTransparentColorDrawsNothingAndAnUnsetOneDrawsTheDefault() throws {
        for (element, role) in [
            ("ui.text{ text = \"Text\"", "foreground"),
            ("ui.symbol{ name = \"circle.fill\"", "foreground"),
            ("ui.icon{ window = \"template\"", "foreground"),
            ("ui.icon{ window = \"missing\", placeholder = \"circle.fill\"", "foreground"),
            ("ui.progress{ value = 1", "accent")
        ] {
            let standard = try pixels("\(element), color = \"\(role)\" }")
            XCTAssertTrue(standard.contains { $0 != 0 }, element)
            for unset in ["nil", "false"] {
                XCTAssertEqual(try pixels("\(element), color = \(unset) }"), standard, "\(element) \(unset)")
            }
            for transparent in ["\"#FFFFFF00\"", "\"#00000000\"", "0", "\"\(role)/0\""] {
                let drawn = try pixels("\(element), color = \(transparent) }")
                XCTAssertFalse(drawn.contains { $0 != 0 }, "\(element) \(transparent)")
            }
        }
        XCTAssertEqual(
            try pixels("ui.icon{ window = \"plain\", color = 0 }"), try pixels("ui.icon{ window = \"plain\" }")
        )
        let box = "ui.box{ w = 8, h = 8, fill = 0, border = \"#FFFFFF00\", shadow = 0, hover = \"#00000000\" }"
        let node = try XCTUnwrap(widget(box).tree().first)
        for color in [node.paint.fill, node.paint.stroke, node.paint.shadow, node.content.hover] {
            XCTAssertFalse(color.isVisible)
        }
    }
}
