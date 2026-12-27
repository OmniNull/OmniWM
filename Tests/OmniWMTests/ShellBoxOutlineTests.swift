// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMShellCore
import QuartzCore
import XCTest

@MainActor
final class ShellBoxOutlineTests: XCTestCase {
    private let size = CGSize(width: 120, height: 40)
    private let pastHalf: [CGFloat] = [21, 80, 200, 999]
    private let opaque = 255.0

    private var pill: CGFloat {
        min(size.width, size.height) / 2
    }

    private func widget(
        _ element: String, scale: CGFloat = 2, animated: Bool = false
    ) throws -> ShellRenderedWidget {
        let widget = try ShellRenderedWidget(
            name: "outline", source: "function render(ctx) return \(element) end", scale: scale,
            resources: ShellResources(motion: MotionPolicy(animationsEnabled: animated))
        )
        widget.render(ShellBarData())
        return widget
    }

    private func pixels(_ widget: ShellRenderedWidget, margin: CGFloat = 0) throws -> [UInt8] {
        let crop = CGRect(origin: .zero, size: widget.surface.size).insetBy(dx: -margin, dy: -margin)
        return try VitreusFixture.pixels(widget, crop: crop, scale: Int(widget.surface.scale))
    }

    private func box(_ properties: String, radius: CGFloat, size: CGSize? = nil) -> String {
        let size = size ?? self.size
        return "ui.box{ w = \(size.width), h = \(size.height), radius = \(radius), \(properties) }"
    }

    func testARadiusPastHalfTheShorterSideDrawsThePill() throws {
        let shadowReach: CGFloat = 12
        let boxes = [
            "fill = \"#FFFFFF\"",
            "border = \"#FFFFFF\", borderWidth = 1",
            "fill = \"#FFFFFF80\", border = \"#FF0000\", borderWidth = 2",
            "fill = \"#FFFFFF\", shadow = \"#00FF00\", shadowRadius = 4",
            "fill = \"#336699\", material = \"popover\""
        ]
        for scale in [1, 2] as [CGFloat] {
            for properties in boxes {
                for size in [size, CGSize(width: size.height, height: size.width)] {
                    let expected = try pixels(
                        widget(box(properties, radius: pill, size: size), scale: scale), margin: shadowReach
                    )
                    XCTAssertTrue(expected.contains { $0 != 0 }, properties)
                    for radius in pastHalf {
                        let drawn = try pixels(
                            widget(box(properties, radius: radius, size: size), scale: scale), margin: shadowReach
                        )
                        XCTAssertTrue(drawn == expected, "\(properties) \(radius) at \(scale)")
                    }
                }
            }
        }
    }

    func testARadiusPastHalfClipsAsAPill() throws {
        func clipped(_ radius: CGFloat) throws -> [UInt8] {
            try pixels(widget("""
            ui.row{ w = \(size.width), h = \(size.height), radius = \(radius), scroll = true,
                ui.box{ w = \(size.width), h = \(size.height), fill = \"#FFFFFF\" } }
            """))
        }
        let expected = try clipped(pill)
        XCTAssertTrue(expected.contains { $0 != 0 })
        for radius in pastHalf { XCTAssertTrue(try clipped(radius) == expected, "\(radius)") }
    }

    func testAShortProgressFillIsRoundedByItsOwnSize() throws {
        let value = 0.05
        let bar = CGSize(width: 120, height: 20)
        for radius in [bar.height / 2, 999] {
            let widget = try widget(
                "ui.progress{ value = \(value), w = \(bar.width), h = \(bar.height), radius = \(radius) }"
            )
            try ShellLayerScene.engineQueue.sync {
                let fill = try XCTUnwrap(widget.surface.scene.progress.values.first).fill
                XCTAssertEqual(fill.bounds.width, bar.width * value, accuracy: CGFloat(Float.ulpOfOne) * bar.width)
                XCTAssertEqual(fill.cornerRadius, fill.bounds.width / 2)
            }
        }
    }

    func testTheRadiusFollowsASizeThatChangesWithoutANewPaint() throws {
        let element = """
        ui.box{ w = ctx.data.w, h = ctx.data.h, radius = 30, fill = \"#FFFFFF\" }
        """
        let widget = try widget("ctx.data.w and \(element) or ui.box{ w = 1, h = 1 }")
        for next in [CGSize(width: 200, height: 100), size, CGSize(width: 20, height: 90), CGSize(
            width: 200,
            height: 100
        )] {
            widget.set("w") { $0.number(next.width) }
            widget.set("h") { $0.number(next.height) }
            widget.render(ShellBarData())
            let fresh = try self.widget(box(
                "fill = \"#FFFFFF\"", radius: min(30, min(next.width, next.height) / 2), size: next
            ))
            XCTAssertTrue(try pixels(widget) == pixels(fresh), "\(next)")
        }
    }

    func testARadiusThatGrowsPastHalfUnderTheSameSizeDrawsThePill() throws {
        let expected = try pixels(widget(box("fill = \"#FFFFFF\"", radius: pill)))
        for radius in pastHalf {
            let widget = try widget("""
            ui.box{ w = \(size.width), h = \(size.height), radius = ctx.data.radius or \(pill / 2), fill = "#FFFFFF" }
            """)
            XCTAssertFalse(try pixels(widget) == expected)
            widget.set("radius") { $0.number(radius) }
            widget.render(ShellBarData())
            XCTAssertTrue(try pixels(widget) == expected, "\(radius)")
        }
    }

    private func shown(
        _ element: String, after change: (ShellRenderedWidget) -> Void,
        of part: (ShellLayerScene, Int32) -> CALayer? = { $0.layers[$1] }
    ) throws -> [(size: CGSize, radius: CGFloat)] {
        let widget = try widget(element, animated: true)
        let slot = widget.surface.layout.core.rootHandle.slot
        let scene = widget.surface.scene
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        root.addSublayer(scene.container)
        let start = CACurrentMediaTime()
        let renderer = try ShellLayerScene.engineQueue.sync {
            let renderer = try ShellOffscreenRenderer(root: root, width: 300, height: 300)
            _ = try renderer.render(paused: start)
            return renderer
        }
        change(widget)
        widget.render(ShellBarData())
        return try ShellLayerScene.engineQueue.sync {
            try frames(of: XCTUnwrap(part(scene, slot)), from: start, renderer: renderer)
        }
    }

    private func frames(
        of layer: CALayer, from start: CFTimeInterval, renderer: ShellOffscreenRenderer
    ) throws -> [(size: CGSize, radius: CGFloat)] {
        let keys = (layer.animationKeys() ?? []).filter { $0.hasPrefix("bounds") }
        let duration = try XCTUnwrap(keys.compactMap { layer.animation(forKey: $0)?.duration }.max())
        let atRest = start + duration * 2
        return try ((0 ... 60).map { start + duration * Double($0) / 60 } + [atRest]).map { time in
            _ = try renderer.render(paused: time)
            let shown = try XCTUnwrap(layer.presentation())
            return (shown.bounds.size, shown.cornerRadius)
        }
    }

    private func shown(
        _ motion: String, radius: CGFloat, from: CGSize, to: CGSize
    ) throws -> [(size: CGSize, radius: CGFloat)] {
        try shown("""
        ui.box{ w = ctx.data.w or \(from.width), h = ctx.data.h or \(from.height), radius = \(radius),
            fill = "#FFFFFF", animate = "\(motion)" }
        """, after: { widget in
            widget.set("w") { $0.number(to.width) }
            widget.set("h") { $0.number(to.height) }
        })
    }

    private func assertIsAPill(
        _ frame: (size: CGSize, radius: CGFloat), _ message: String, line: UInt = #line
    ) {
        let half = min(frame.size.width, frame.size.height) / 2
        XCTAssertEqual(frame.radius, half, accuracy: half * CGFloat(Float.ulpOfOne), message, line: line)
    }

    private func paint(radius: CGFloat, size: CGSize) -> ShellLayerPaint {
        var paint = ShellLayerPaint(
            fill: nil, border: nil, borderWidth: 0, radius: radius, opacity: 1, scale: 1, shadow: nil, shadowRadius: 0
        )
        paint.frameSize = size
        return paint
    }

    func testTheRadiusTakesItsTimingFromWhatChangedIt() throws {
        let slow = ShellAnimation(motion: .ease(seconds: 2), speed: 1)
        let quick = ShellAnimation(motion: .ease(seconds: 1), speed: 1)
        let grown = CGSize(width: size.width, height: size.height * 2)
        for (first, next, expected) in [(999, 999, quick), (pill, pill * 2, slow)] as [
            (CGFloat, CGFloat, ShellAnimation)
        ] {
            let scene = ShellLayerScene(container: CALayer(), scale: 2)
            let renderer = try ShellLayerScene.engineQueue.sync {
                try ShellOffscreenRenderer(root: scene.container, width: Int(grown.width), height: Int(grown.height))
            }
            scene.submit([
                .insert(slot: 0, parent: -1, kind: .box, after: -1),
                .paint(slot: 0, paint(radius: first, size: size), animation: nil),
                .frame(slot: 0, rect: CGRect(origin: .zero, size: size), animation: nil)
            ], animated: false)
            scene.submit([
                .paint(slot: 0, paint(radius: next, size: grown), animation: slow),
                .frame(slot: 0, rect: CGRect(origin: .zero, size: grown), animation: quick)
            ], animated: true)
            try ShellLayerScene.engineQueue.sync {
                let layer = try XCTUnwrap(scene.layers[0])
                XCTAssertEqual(layer.cornerRadius, grown.height / 2)
                let animation = try XCTUnwrap(layer.animation(forKey: "cornerRadius") as? CABasicAnimation)
                XCTAssertEqual(animation.toValue as? CGFloat, grown.height / 2)
                XCTAssertEqual(animation.duration, expected.make("cornerRadius").duration)
            }
            withExtendedLifetime(renderer) {}
        }
    }

    func testAnimatedOutlinesAndFillsEndAsTheyAreDrawn() throws {
        let motion = ShellAnimation(motion: .ease(seconds: 1), speed: 1)
        let scene = ShellLayerScene(container: CALayer(), scale: 1)
        let renderer = try ShellLayerScene.engineQueue.sync {
            try ShellOffscreenRenderer(root: scene.container, width: Int(size.width), height: Int(size.height))
        }
        let white = CGColor(gray: 1, alpha: 1)
        let box = CGRect(origin: .zero, size: size)
        func outlined(_ width: CGFloat) -> ShellLayerPaint {
            ShellLayerPaint(
                fill: nil, border: white, borderWidth: width, radius: pill, opacity: 1, scale: 1, shadow: nil,
                shadowRadius: 0
            )
        }
        func commands(_ value: CGFloat, border: CGFloat, _ animation: ShellAnimation?) -> [ShellLayerCommand] {
            [
                .paint(slot: 0, outlined(border), animation: animation),
                .value(slot: 0, fraction: value, color: white, track: nil, animation: animation)
            ]
        }
        scene.submit([
            .insert(slot: 0, parent: -1, kind: .progress, after: -1), .frame(slot: 0, rect: box, animation: nil)
        ] + commands(0.05, border: 3, nil), animated: false)
        scene.submit(commands(1, border: 1.5, motion), animated: true)
        try ShellLayerScene.engineQueue.sync {
            let layer = try XCTUnwrap(scene.layers[0])
            let fill = try XCTUnwrap(scene.progress[0]).fill
            func end<Value>(_ layer: CALayer, _ key: String, _: Value.Type) throws -> Value? {
                try XCTUnwrap(layer.animation(forKey: key) as? CABasicAnimation, key).toValue as? Value
            }
            XCTAssertEqual(try end(layer, "borderWidth", CGFloat.self), layer.borderWidth)
            let color = try XCTUnwrap(layer.animation(forKey: "borderColor") as? CABasicAnimation).toValue
            XCTAssertTrue(CFEqual(color as CFTypeRef, layer.borderColor))
            XCTAssertEqual(try end(fill, "cornerRadius", CGFloat.self), fill.cornerRadius)
            XCTAssertEqual(fill.cornerRadius, pill)
        }
        withExtendedLifetime(renderer) {}
    }

    func testAnElementThatTakesTheSlotOfAPillIsRoundedAnew() throws {
        let scene = ShellLayerScene(container: CALayer(), scale: 2)
        let commands: [ShellLayerCommand] = [
            .insert(slot: 0, parent: -1, kind: .box, after: -1),
            .paint(slot: 0, paint(radius: 999, size: size), animation: nil),
            .frame(slot: 0, rect: CGRect(origin: .zero, size: size), animation: nil)
        ]
        scene.submit(commands + [.remove(slot: 0)], animated: false)
        ShellLayerScene.engineQueue.sync { XCTAssertTrue(scene.radii.isEmpty) }
        scene.submit(commands, animated: false)
        try ShellLayerScene.engineQueue.sync {
            XCTAssertEqual(try XCTUnwrap(scene.layers[0]).cornerRadius, pill)
        }
    }

    func testAPillStaysAPillWhileItsSizeAnimates() throws {
        for motion in ["spatial", "bouncy", "smooth", "ease"] {
            for (from, to) in [
                (CGSize(width: 200, height: 100), size),
                (size, CGSize(width: 200, height: 100)),
                (CGSize(width: 30, height: 160), CGSize(width: 50, height: 90))
            ] {
                let frames = try shown(motion, radius: 999, from: from, to: to)
                XCTAssertTrue(frames.contains { $0.size != from && $0.size != to }, motion)
                for frame in frames { assertIsAPill(frame, motion) }
            }
        }
    }

    func testARadiusThatFitsTheStartOrTheEndStaysOnTheWay() throws {
        let open = CGSize(width: 200, height: 200)
        let closed = CGSize(width: open.width, height: 0)
        for motion in ["spatial", "ease"] {
            for (from, to) in [(closed, open), (open, closed), (open, CGSize(width: open.width, height: pill))] {
                let frames = try shown(motion, radius: pill, from: from, to: to)
                XCTAssertTrue(frames.contains { $0.size != from && $0.size != to }, motion)
                for frame in frames where frame.size != to { XCTAssertEqual(frame.radius, pill, motion) }
                XCTAssertEqual(try XCTUnwrap(frames.last).radius, min(pill, to.height / 2), motion)
            }
        }
    }

    func testARadiusThatChangesWithAShrinkingSizeStartsWhereItIs() throws {
        let start = (size: CGSize(width: 200, height: 100), radius: pill / 2)
        let end = CGSize(width: size.width, height: pill * 1.5)
        for motion in ["spatial", "ease"] {
            let frames = try shown("""
            ui.box{ w = ctx.data.small and \(end.width) or \(start.size.width),
                h = ctx.data.small and \(end.height) or \(start.size.height),
                radius = ctx.data.small and \(pill) or \(start.radius), fill = "#FFFFFF", animate = "\(motion)" }
            """, after: { $0.set("small") { $0.bool(true) } })
            let first = try XCTUnwrap(frames.first)
            XCTAssertEqual(first.size, start.size, motion)
            XCTAssertEqual(first.radius, start.radius, motion)
            XCTAssertEqual(try XCTUnwrap(frames.last).radius, end.height / 2, motion)
        }
    }

    func testAFillKeepsItsRadiusBetweenEmptyAndFull() throws {
        let bar = CGSize(width: 120, height: 20)
        let radius = bar.height / 2
        for (from, to) in [(0.0, 1.0), (1, 0)] {
            let frames = try shown("""
            ui.progress{ value = ctx.data.value or \(from), w = \(bar.width), h = \(bar.height),
                radius = \(radius), animate = "ease" }
            """, after: { $0.set("value") { $0.number(to) } }, of: { $0.progress[$1]?.fill })
            let end = CGSize(width: bar.width * to, height: bar.height)
            XCTAssertTrue(frames.contains { $0.size.width > 0 && $0.size.width < bar.width })
            for frame in frames where frame.size != end { XCTAssertEqual(frame.radius, radius) }
            XCTAssertEqual(try XCTUnwrap(frames.last).radius, min(radius, end.width / 2))
        }
    }

    func testAFillTakesTheRadiusItsTrackGetsNext() throws {
        let bar = CGSize(width: 120, height: 20)
        let widget = try widget("""
        ui.progress{ value = 0.5, w = \(bar.width), h = \(bar.height), radius = ctx.data.radius or \(bar.height / 2) }
        """)
        for radius in [bar.height / 4, 0, bar.height / 2] {
            widget.set("radius") { $0.number(radius) }
            widget.render(ShellBarData())
            try ShellLayerScene.engineQueue.sync {
                let fill = try XCTUnwrap(widget.surface.scene.progress.values.first).fill
                XCTAssertEqual(fill.cornerRadius, radius)
            }
        }
    }

    func testAPillFollowsASizeThatStartsAgainOnItsWay() throws {
        let motion = ShellAnimation(motion: .ease(seconds: 1), speed: 1)
        let grown = CGSize(width: size.width, height: size.height * 2)
        let scene = ShellLayerScene(container: CALayer(), scale: 2)
        let start = CACurrentMediaTime()
        let renderer = try ShellLayerScene.engineQueue.sync {
            try ShellOffscreenRenderer(root: scene.container, width: Int(grown.width), height: Int(grown.height))
        }
        scene.submit([
            .insert(slot: 0, parent: -1, kind: .box, after: -1),
            .paint(slot: 0, paint(radius: 999, size: size), animation: nil),
            .frame(slot: 0, rect: CGRect(origin: .zero, size: size), animation: nil)
        ], animated: false)
        try ShellLayerScene.engineQueue.sync { _ = try renderer.render(paused: start) }
        scene.submit([.frame(slot: 0, rect: CGRect(origin: .zero, size: grown), animation: motion)], animated: true)
        let halfway = try ShellLayerScene.engineQueue.sync {
            let layer = try XCTUnwrap(scene.layers[0])
            let halfway = start + (try XCTUnwrap(layer.animation(forKey: "bounds"))).duration / 2
            _ = try renderer.render(paused: halfway)
            assertIsAPill(
                try (XCTUnwrap(layer.presentation()).bounds.size, XCTUnwrap(layer.presentation()).cornerRadius),
                ""
            )
            return halfway
        }
        scene.submit([
            .frame(slot: 0, rect: CGRect(origin: CGPoint(x: 1, y: 0), size: grown), animation: motion)
        ], animated: true)
        try ShellLayerScene.engineQueue.sync {
            let frames = try frames(of: XCTUnwrap(scene.layers[0]), from: halfway, renderer: renderer)
            XCTAssertTrue(frames.contains { $0.size.height > size.height && $0.size.height < grown.height })
            for frame in frames { assertIsAPill(frame, "") }
        }
    }

    func testAWindowTakesTheRadiusThatFitsItsSize() throws {
        let standard = ShellPopoutChrome().radius
        for radius in [pill / 2, pill] + pastHalf {
            XCTAssertEqual(
                try widget(box("fill = \"#FFFFFF\"", radius: radius)).surface.chrome.radius, min(radius, pill)
            )
        }
        for height in [standard, standard * 4] {
            let plain = try widget("ui.box{ w = \(size.width), h = \(height) }")
            XCTAssertEqual(plain.surface.chrome.radius, min(standard, height / 2))
        }
    }

    func testAShapeOfGlassTakesClicksInsideThePillOnly() throws {
        func hits(_ radius: CGFloat) throws -> [Bool] {
            let widget = try widget("""
            ui.glass{ w = \(size.width), h = \(size.height),
                ui.shape{ w = \(size.width), h = \(size.height), radius = \(radius) } }
            """)
            return stride(from: 0.5, to: size.width, by: 1).flatMap { x in
                stride(from: 0.5, to: self.size.height, by: 1).map { y in
                    widget.surface.containsShape(at: CGPoint(x: x, y: y))
                }
            }
        }
        let expected = try hits(pill)
        XCTAssertTrue(expected.contains(true))
        XCTAssertTrue(expected.contains(false))
        for radius in pastHalf { XCTAssertEqual(try hits(radius), expected) }
    }

    func testADraggedClipAndASnappedPictureKeepTheRadiusWithinTheirSize() throws {
        let scene = ShellLayerScene(container: CALayer(), scale: 1)
        let picture = CGSize(width: 40.4, height: 20.4)
        let clip = CGSize(width: 30, height: 12)
        let image = try ShellBackingScaleFixture.image(size: size)
        scene.submit([
            .insert(slot: 0, parent: -1, kind: .bitmap, after: -1),
            .paint(slot: 0, paint(radius: 999, size: picture), animation: nil),
            .frame(slot: 0, rect: CGRect(origin: .zero, size: picture), animation: nil),
            .image(slot: 0, image: image, animation: nil)
        ], animated: false)
        scene.submit([.manipulation(
            slot: 0, token: 1,
            presentation: .still(
                translation: .zero, scale: 1, clip: ShellManipulationClip(size: clip, outline: nil)
            ),
            active: true
        )], animated: false)
        try ShellLayerScene.engineQueue.sync {
            let layer = try XCTUnwrap(scene.layers[0])
            XCTAssertNotEqual(layer.bounds.size, picture)
            XCTAssertEqual(layer.cornerRadius, layer.bounds.height / 2)
            let wrapper = try XCTUnwrap(scene.gestureLayers[0]).layer
            XCTAssertEqual(wrapper.bounds.size, clip)
            XCTAssertEqual(wrapper.cornerRadius, clip.height / 2)
        }
    }

    private func sides(
        _ widget: ShellRenderedWidget, depth: Int
    ) throws -> [[Double]] {
        let pixels = try pixels(widget)
        let scale = widget.surface.scale
        let (width, height) = (Int(size.width * scale), Int(size.height * scale))
        let alpha = { (x: Int, y: Int) in Double(pixels[(y * width + x) * 4 + 3]) }
        return [
            (0 ..< depth).map { alpha(width / 2, $0) },
            (0 ..< depth).map { alpha(width / 2, height - 1 - $0) },
            (0 ..< depth).map { alpha($0, height / 2) },
            (0 ..< depth).map { alpha(width - 1 - $0, height / 2) }
        ]
    }

    func testAnOutlineOfAnOddNumberOfHalfPixelsIsEvenOnAllSides() throws {
        for scale in [1, 2] as [CGFloat] {
            for halves in [1, 3, 7] {
                let pixels = Double(halves) / 2
                let whole = pixels.rounded(.up)
                let expected = (0 ... Int(whole)).map {
                    Double($0) < whole ? (opaque * pixels / whole).rounded() : 0
                }
                let widget = try widget(
                    box("border = \"#FFFFFF\", borderWidth = \(pixels / scale)", radius: 0), scale: scale
                )
                for side in try sides(widget, depth: expected.count) {
                    XCTAssertEqual(side, expected, "\(pixels) pixels at \(scale)")
                }
            }
        }
    }

    func testAWholePixelOutlineKeepsItsColourAndWidth() throws {
        for scale in [1, 2] as [CGFloat] {
            for width in [1, 2, 3] as [CGFloat] {
                let widget = try widget(
                    box("border = \"#FF000080\", borderWidth = \(width / scale)", radius: pill), scale: scale
                )
                let root = widget.surface.layout.core.rootHandle
                let asked = widget.surface.palette.color(widget.surface.layout.core.paint(of: root).stroke)
                try ShellLayerScene.engineQueue.sync {
                    let layer = try XCTUnwrap(widget.surface.scene.layers[root.slot])
                    XCTAssertEqual(layer.borderWidth, width / scale)
                    XCTAssertTrue(layer.borderColor === asked || layer.borderColor == asked)
                }
            }
        }
    }

    func testAnOutlineIsMadeWholeAgainWhenTheDisplayScaleChanges() throws {
        for width in [0.5, 0.75, 1, 1.5] {
            let element = box("border = \"#FFFFFF\", borderWidth = \(width)", radius: pill)
            let moved = try widget(element, scale: 2)
            for scale in [1, 2] as [CGFloat] {
                XCTAssertTrue(moved.surface.updateDisplayContext(scale: scale))
                XCTAssertTrue(try pixels(moved) == pixels(widget(element, scale: scale)), "\(width) at \(scale)")
            }
        }
    }
}
