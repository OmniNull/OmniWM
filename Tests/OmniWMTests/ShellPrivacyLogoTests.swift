// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMShellCore
import XCTest

@MainActor
final class ShellPrivacyLogoTests: XCTestCase {
    @MainActor
    private struct Logo {
        let widget: ShellRenderedWidget
        let bar: ShellBarData

        func show(_ privacy: ShellPrivacy?) {
            widget.set("privacy") { writer in privacy.map { $0.write(into: &writer) } ?? writer.null() }
            widget.set("seconds") { $0.number(0) }
            widget.set("island") { VitreusFixture.island(VitreusFixture.monitor()).write(to: &$0) }
            widget.render(bar)
        }

        var colors: [Color] {
            widget.tree().filter { widget.text.string($0.content.text) == "apple.logo" }.map(\.content.color)
        }

        var button: Content {
            get throws {
                try XCTUnwrap(
                    widget.tree().first { widget.text.string($0.content.action) == "menu apple" }
                ).content
            }
        }

        var help: String {
            get throws { try widget.text.string(button.help) }
        }
    }

    private struct Mark {
        let color: Color
        let frame: CGRect
        let text: String
    }

    private static let combinations = PrivacyIndicator.allCases.reduce(into: [[]]) { found, indicator in
        found += found.map { $0 + [indicator] }
    }

    private static func isRight(_ color: Color, for indicator: PrivacyIndicator) -> Bool {
        let (red, green, blue) = (color.red, color.green, color.blue)
        return switch indicator {
        case .camera: green > red && green > blue
        case .microphone: red > green && green > blue
        case .screenRecording,
             .systemAudio: green < red && green < blue
        case .location: blue > green && green > red
        }
    }

    private static func distinct<Value: Equatable>(_ values: [Value]) -> [Value] {
        values.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }

    private static func privacy(
        _ active: [PrivacyIndicator], apps: [PrivacyIndicator: [String]] = [:],
        recent: [PrivacyIndicator: [String]] = [:]
    ) -> ShellPrivacy {
        ShellPrivacy(
            microphone: active.contains(.microphone), camera: active.contains(.camera),
            screenRecording: active.contains(.screenRecording), systemAudio: active.contains(.systemAudio),
            location: active.contains(.location), apps: apps, recent: recent
        )
    }

    private func logos() throws -> [(style: String, logo: Logo)] {
        let shell = try VitreusFixture.shell()
        addTeardownBlock { VitreusFixture.remove(shell) }
        return try ShellProfiles.names(in: shell).map { profile in
            _ = try ShellProfiles.select(profile, in: shell)
            let config = ShellConfig.resolve(shellDirectory: shell)
            var bar = VitreusFixture.bar()
            bar.style.hidesMenuBar = true
            guard config.leading.contains("apple-menu") else {
                XCTAssertEqual(profile, "vitreus")
                let widget = try ShellRenderedWidget(
                    source: VitreusFixture.source(shell), resources: VitreusFixture.resources(shell)
                )
                VitreusFixture.settings(widget, ["pieces": .strings(["apple"])])
                return (profile, Logo(widget: widget, bar: bar))
            }
            let source = try ShellWidgetSourceLoader.build(.init(
                name: "apple-menu", shellDirectory: shell, sourceURL: try XCTUnwrap(config.widget("apple-menu")),
                directories: config.directories, profile: config.profile
            ))
            return try (profile, Logo(widget: ShellRenderedWidget(source: source), bar: bar))
        }
    }

    func testEveryCombinationShowsTheColorsOfItsIndicatorsInEveryStyle() throws {
        for (style, logo) in try logos() {
            logo.show(Self.privacy([]))
            let resting = logo.colors
            XCTAssertEqual(resting.count, 1, style)
            var single: [PrivacyIndicator: Color] = [:]
            for indicator in PrivacyIndicator.allCases {
                logo.show(Self.privacy([indicator]))
                XCTAssertEqual(logo.colors.count, 1, "\(style) \(indicator)")
                let color = try XCTUnwrap(logo.colors.first)
                XCTAssertTrue(Self.isRight(color, for: indicator), "\(style) \(indicator) \(color)")
                single[indicator] = color
            }
            for active in Self.combinations {
                logo.show(Self.privacy(active))
                let expected = Self.distinct(active.compactMap { single[$0] })
                XCTAssertEqual(logo.colors, expected.isEmpty ? resting : expected, "\(style) \(active)")
            }
        }
    }

    func testTheColorsSplitTheAppleEvenlyFromTopToBottomWithoutAGap() throws {
        let side = 64
        let widget = try ShellRenderedWidget.probe("""
        local privacy = require("../lib/privacy")
        function render(ctx) return privacy.logo(privacy.active(ctx), \(side), "#ffffff") end
        """, modulesOf: "apple-menu")
        func rowsFromTheTop(_ active: [PrivacyIndicator]) throws -> [[UInt32]] {
            widget.set("privacy") { Self.privacy(active).write(into: &$0) }
            widget.render(ShellBarData())
            let bytes = try ShellLayerScene.engineQueue.sync {
                let root = widget.surface.scene.container
                root.isGeometryFlipped = widget.surface.view.isFlipped
                root.frame = CGRect(x: 0, y: 0, width: side, height: side)
                return try ShellOffscreenRenderer(root: root, width: side, height: side).render()
            }
            let pixels = bytes.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
            return (0 ..< side).map { Array(pixels[$0 * side ..< ($0 + 1) * side]) }
        }
        func opaque(_ pixel: UInt32) -> Bool {
            pixel >> 24 == 0xFF
        }
        let plain = try rowsFromTheTop([])
        let area = plain.joined().count(where: opaque)
        let single = try Dictionary(uniqueKeysWithValues: PrivacyIndicator.allCases.map { indicator in
            let colors = try Set(rowsFromTheTop([indicator]).joined().filter(opaque))
            XCTAssertEqual(colors.count, 1, "\(indicator)")
            return try (indicator, XCTUnwrap(colors.first))
        })
        for active in Self.combinations where !active.isEmpty {
            let drawn = try rowsFromTheTop(active)
            XCTAssertTrue(zip(plain.joined(), drawn.joined()).allSatisfy { !opaque($0) || opaque($1) }, "\(active)")
            let expected = Self.distinct(active.compactMap { single[$0] })
            let rows = drawn.compactMap { row in expected.first { row.contains($0) } }
            XCTAssertEqual(Self.distinct(rows), expected, "\(active)")
            for color in expected {
                let share = drawn.joined().count { $0 == color }
                XCTAssertGreaterThan(share, area / expected.count / 2, "\(active)")
            }
            let inner = expected.dropFirst().dropLast().map { color in rows.count { $0 == color } }
            XCTAssertLessThanOrEqual((inner.max() ?? 0) - (inner.min() ?? 0), 1, "\(active)")
        }
    }

    func testHoveringNamesTheAppsBehindEachIndicatorAndTheClickStays() throws {
        for (style, logo) in try logos() {
            logo.show(nil)
            XCTAssertEqual(try logo.help, "Apple Menu", style)
            logo.show(Self.privacy([]))
            XCTAssertEqual(try logo.help, "Apple Menu", style)
            logo.show(Self.privacy([.camera, .microphone, .systemAudio], apps: [
                .microphone: ["FaceTime", "Zoom"], .systemAudio: ["Music"]
            ], recent: [.location: ["Weather"]]))
            XCTAssertEqual(try logo.help, """
            Camera in use
            Microphone: FaceTime, Zoom
            System audio recording: Music
            Location: Weather (just now)
            """, style)
            logo.show(Self.privacy([], recent: [.camera: []]))
            XCTAssertEqual(try logo.help, "Camera just used", style)
            XCTAssertEqual(logo.widget.text.string(try logo.button.action), "menu apple", style)
        }
    }

    func testAnActiveLogoIsNeverFaded() throws {
        for (style, logo) in try logos() {
            logo.show(Self.privacy([.microphone]))
            let tree = logo.widget.tree()
            let symbol = try XCTUnwrap(tree.firstIndex {
                logo.widget.text.string($0.content.text) == "apple.logo"
            })
            let faded = tree[...symbol].enumerated().filter { index, node in
                (index == symbol || Int(node.subtreeEnd) > symbol) && node.paint.opacity < 1
            }
            XCTAssertTrue(faded.isEmpty, style)
        }
    }

    func testThePrivacyWidgetShowsEveryIndicatorInItsColorAndInsideItsFrameInEveryStyle() throws {
        let shell = try VitreusFixture.shell()
        addTeardownBlock { VitreusFixture.remove(shell) }
        for profile in ShellProfiles.names(in: shell) {
            _ = try ShellProfiles.select(profile, in: shell)
            let config = ShellConfig.resolve(shellDirectory: shell)
            let widget = try ShellRenderedWidget(source: ShellWidgetSourceLoader.build(.init(
                name: "privacy", shellDirectory: shell, sourceURL: XCTUnwrap(config.widget("privacy")),
                directories: config.directories, profile: config.profile
            )))
            let indicators = PrivacyIndicator.allCases
            widget.set("privacy") {
                Self.privacy(indicators.dropLast(), recent: [indicators.last!: ["Weather"]]).write(into: &$0)
            }
            for vertical in [false, true] {
                for icons in [false, true] {
                    let context = "\(profile) vertical=\(vertical) icons=\(icons)"
                    var bar = ShellBarData()
                    bar.style.height = config.barOverride?.settings.height ?? bar.style.height
                    bar.style.vertical = vertical
                    widget.set("settings") { ShellServiceValue.object(["icons": .bool(icons)]).write(to: &$0) }
                    widget.render(bar)
                    let layout = widget.surface.layout
                    var marks: [Mark] = []
                    for element in layout.core.elements(matching: { _ in true }) {
                        let content = layout.core.content(of: element)
                        let color = icons ? content.color : layout.core.paint(of: element).fill
                        guard color.role == 0, color.alpha == 1 else { continue }
                        marks.append(Mark(
                            color: color, frame: CGRect(layout.core.absoluteFrame(of: element)),
                            text: widget.text.string(content.text)
                        ))
                    }
                    marks.sort { vertical ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }
                    XCTAssertEqual(marks.count, indicators.count, context)
                    for (index, (mark, indicator)) in zip(marks, indicators).enumerated() {
                        XCTAssertTrue(Self.isRight(mark.color, for: indicator), "\(context) \(indicator) \(mark.color)")
                        XCTAssertTrue(
                            CGRect(origin: .zero, size: widget.surface.size).contains(mark.frame),
                            "\(context) \(indicator) \(mark.frame) in \(widget.surface.size)"
                        )
                        XCTAssertFalse(marks[..<index].contains { $0.frame.intersects(mark.frame) }, context)
                    }
                    if icons {
                        XCTAssertEqual(Set(marks.map(\.text)).count, indicators.count, context)
                    }
                }
            }
        }
    }

    func testTheIndicatorsOutlastEveryOtherWidgetAndTheErrorBadgeOnACrowdedBar() throws {
        let shell = try VitreusFixture.shell()
        defer { VitreusFixture.remove(shell) }
        for profile in ShellProfiles.names(in: shell) where profile != "vitreus" {
            _ = try ShellProfiles.select(profile, in: shell)
            let config = ShellConfig.resolve(shellDirectory: shell)
            let length = ShellFailureBadge.size.width
            for kept in ["apple-menu", "privacy", "apple-menu@copy"] {
                let leading = config.leading.filter { $0 != "apple-menu" }
                let trailing = config.trailing + [kept]
                let ranks = ShellConfig.priorityRanks(config.priority, leading, config.center, trailing)
                let lanes = [(ShellLane.leading, leading), (.center, config.center), (.trailing, trailing)]
                let widgets = lanes.flatMap { lane, names in names.map { (name: $0, lane: lane) } }
                let badge = WorkspaceBarZoneLayout.Item(
                    lane: .trailing, length: length, priority: ShellFailureBadge.priority, stops: [length]
                )
                let items = try [badge] + widgets.map { widget in
                    try WorkspaceBarZoneLayout.Item(
                        lane: widget.lane, length: length, priority: XCTUnwrap(ranks[widget.name]), stops: [length]
                    )
                }
                let spans = WorkspaceBarZoneLayout.spans(
                    of: items, length: length, zones: WorkspaceBarZones(notch: nil, mode: .off), spacing: 0, inset: 0
                )
                let shown = zip([ShellFailureBadge.slot] + widgets.map(\.name), spans)
                    .filter { $0.1.length > 0 }.map(\.0)
                XCTAssertEqual(shown, [kept], profile)
            }
        }
    }
}
