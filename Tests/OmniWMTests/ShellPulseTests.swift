// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMShellCore
import QuartzCore
import XCTest

@MainActor
final class ShellPulseTests: XCTestCase {
    private static let bar = CGRect(x: 88, y: 122, width: 80, height: 12)

    private var renderers: [ShellOffscreenRenderer] = []

    private func recipe(_ fields: String = "0,30,0:0,0.2,0:0,6,0:0,-4,0", key: UInt64 = 1) throws -> ShellPulseRecipe {
        try XCTUnwrap(ShellPulseRecipe("pulse:\(key):1:\(fields)"))
    }

    private func paint(_ pulse: ShellPulseRecipe? = nil, scale: CGFloat = 1) -> ShellLayerPaint {
        ShellLayerPaint(
            fill: CGColor(gray: 1, alpha: 1), border: nil, borderWidth: 0, radius: 0,
            opacity: 1, scale: scale, shadow: nil, shadowRadius: 0, pulse: pulse
        )
    }

    private func submit(_ commands: [ShellLayerCommand], to scene: ShellLayerScene, animated: Bool = true) {
        scene.submit(commands, animated: animated)
        ShellLayerScene.engineQueue.sync {}
    }

    private func scene(_ pulse: ShellPulseRecipe? = nil, animated: Bool = true) throws -> ShellLayerScene {
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: 256, height: 256)
        root.isGeometryFlipped = true
        root.speed = 0
        root.timeOffset = 1000
        let scene = ShellLayerScene(container: root, scale: 1)
        renderers.append(try ShellLayerScene.engineQueue.sync {
            try ShellOffscreenRenderer(root: root, width: 256, height: 256)
        })
        submit([
            .insert(slot: 0, parent: -1, kind: .box, after: -1),
            .frame(slot: 0, rect: CGRect(x: 30, y: 40, width: 80, height: 20), animation: nil),
            .paint(slot: 0, paint(pulse), animation: nil)
        ], to: scene, animated: animated)
        return scene
    }

    private func animation(_ scene: ShellLayerScene, _ channel: String) throws -> CAKeyframeAnimation {
        try ShellLayerScene.engineQueue.sync {
            try XCTUnwrap(scene.layers[0]?.animation(forKey: "omni.pulse.\(channel)") as? CAKeyframeAnimation)
        }
    }

    func testEachDeclaredChannelUsesOneAdditiveTrackWithTheAuthoredTiming() throws {
        let scene = try scene(recipe())
        let keys = ShellLayerScene.engineQueue.sync { scene.layers[0]?.animationKeys() }
        XCTAssertEqual(Set(try XCTUnwrap(keys)), Set(ShellPulseRecipe.animationKeys))
        var begin: CFTimeInterval?
        for channel in ShellPulseRecipe.channels {
            let track = try animation(scene, channel)
            XCTAssertEqual(track.duration, 1)
            XCTAssertEqual(track.repeatCount, 0)
            XCTAssertTrue(track.isAdditive)
            XCTAssertTrue(track.isRemovedOnCompletion)
            XCTAssertEqual(track.calculationMode, .linear)
            XCTAssertEqual(track.values?.count, 3)
            if let begin { XCTAssertEqual(track.beginTime, begin) } else { begin = track.beginTime }
            XCTAssertEqual(track.keyPath, channel == "dx" ? "position.x" : channel == "dy" ? "position.y" : "transform")
        }
        let translation = try animation(scene, "dx")
        XCTAssertEqual(translation.values as? [Double], [0, 6, 0])
        let rotation = try animation(scene, "rotate")
        let turn = try XCTUnwrap(rotation.values?[1] as? NSValue).caTransform3DValue
        let rotated = CATransform3DMakeRotation(30 * .pi / 180, 0, 0, 1)
        XCTAssertEqual(atan2(turn.m12, turn.m11) * 180 / .pi, atan2(rotated.m12, rotated.m11) * 180 / .pi)
        let scale = try animation(scene, "scale")
        let enlarged = try XCTUnwrap(scale.values?[1] as? NSValue).caTransform3DValue
        XCTAssertEqual(enlarged.m11, 1.2)
        XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap(rotation.values?.last as? NSValue).caTransform3DValue))
        let model = ShellLayerScene.engineQueue.sync { scene.layers[0]?.transform }
        XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap(model)))
    }

    func testSameKeyDoesNotRestartAndANewKeyReplacesAllPreviousChannels() throws {
        let scene = try scene(recipe())
        ShellLayerScene.engineQueue.sync {
            let sentinel = CAKeyframeAnimation(keyPath: "position.x")
            sentinel.duration = 7
            scene.layers[0]?.add(sentinel, forKey: "omni.pulse.dx")
        }
        submit([.paint(slot: 0, try paint(recipe(":::0,8,0")), animation: nil)], to: scene)
        XCTAssertEqual(try animation(scene, "dx").duration, 7)
        submit([.paint(slot: 0, try paint(recipe(":::0,8,0", key: 2)), animation: nil)], to: scene)
        let keys = ShellLayerScene.engineQueue.sync { scene.layers[0]?.animationKeys() }
        XCTAssertEqual(keys, ["omni.pulse.dy"])
        XCTAssertEqual(try animation(scene, "dy").values as? [Double], [0, 8, 0])
        submit([.paint(slot: 0, paint(), animation: nil)], to: scene)
        XCTAssertNil(ShellLayerScene.engineQueue.sync { scene.layers[0]?.animationKeys() })
        XCTAssertNil(ShellLayerScene.engineQueue.sync { scene.pulseKeys[0] })
    }

    func testReduceMotionConsumesTheKeyWithoutPlayingOrReplayingIt() throws {
        let pulse = try recipe()
        let scene = try scene(pulse, animated: false)
        XCTAssertNil(ShellLayerScene.engineQueue.sync { scene.layers[0]?.animationKeys() })
        submit([.paint(slot: 0, paint(pulse), animation: nil)], to: scene)
        XCTAssertNil(ShellLayerScene.engineQueue.sync { scene.layers[0]?.animationKeys() })
        submit([.paint(slot: 0, try paint(recipe(key: 2)), animation: nil)], to: scene)
        XCTAssertEqual(try animation(scene, "rotate").duration, 1)
        submit([.paint(slot: 0, try paint(recipe(key: 2)), animation: nil)], to: scene, animated: false)
        XCTAssertNil(ShellLayerScene.engineQueue.sync { scene.layers[0]?.animationKeys() })
    }

    func testRemovingARetainedSubtreeCancelsPulsesAndReinsertionCanReuseTheKey() throws {
        let scene = try scene(recipe())
        var parentPaint = try paint(recipe())
        parentPaint.exit = ShellPresence(
            opacity: 0, scale: 1, offset: .zero,
            animation: ShellAnimation(motion: .ease(seconds: 1), speed: 1)
        )
        submit([
            .paint(slot: 0, parentPaint, animation: nil),
            .insert(slot: 1, parent: 0, kind: .box, after: -1),
            .frame(slot: 1, rect: CGRect(x: 0, y: 0, width: 10, height: 10), animation: nil),
            .paint(slot: 1, try paint(recipe()), animation: nil)
        ], to: scene)
        let layers = ShellLayerScene.engineQueue.sync { [scene.layers[0], scene.layers[1]] }
        submit([.remove(slot: 0)], to: scene)
        ShellLayerScene.engineQueue.sync {
            XCTAssertEqual(scene.presence.retained.count, 1)
            XCTAssertTrue(scene.pulseKeys.isEmpty)
            for layer in layers {
                for key in ShellPulseRecipe.animationKeys { XCTAssertNil(layer?.animation(forKey: key)) }
            }
        }
        submit([
            .insert(slot: 0, parent: -1, kind: .box, after: -1),
            .frame(slot: 0, rect: CGRect(x: 0, y: 0, width: 20, height: 20), animation: nil),
            .paint(slot: 0, try paint(recipe()), animation: nil)
        ], to: scene)
        XCTAssertEqual(try animation(scene, "rotate").duration, 1)
        ShellLayerScene.engineQueue.sync { scene.finishAllPresenceExits() }
    }

    func testProductionPaintCommandCarriesPulseAndTextShadowOffset() throws {
        let widget = try ShellRenderedWidget(name: "pulse", source: """
        function render(ctx)
            return ui.text{key='text',text='Shadow',pulse={key=ctx.data.seconds or 1,duration=1,rotate={0,12,0}},
                shadow='#000000',shadowRadius=3,shadowOffset={x=2,y=7}}
        end
        """)
        widget.resources.motion.userAnimationsEnabled = true
        renderers.append(try ShellLayerScene.engineQueue.sync {
            try ShellOffscreenRenderer(root: widget.surface.scene.container, width: 256, height: 256)
        })
        ShellLayerScene.engineQueue.sync {
            widget.surface.scene.container.speed = 0
            widget.surface.scene.container.timeOffset = 1000
        }
        widget.render(ShellBarData(monitor: "test"))
        widget.set("seconds") { $0.number(2) }
        widget.render(ShellBarData(monitor: "test"))
        let handle = widget.surface.layout.core.rootHandle
        XCTAssertNotEqual(handle, .none)
        let scene = widget.surface.scene
        try ShellLayerScene.engineQueue.sync {
            let layer = try XCTUnwrap(scene.layers[handle.slot])
            XCTAssertEqual(layer.shadowOffset, CGSize(width: 2, height: 7))
            XCTAssertEqual(layer.shadowRadius, 3)
            XCTAssertEqual(layer.shadowOpacity, 1)
            XCTAssertNotNil(layer.contents)
            XCTAssertNotNil(layer.animation(forKey: "omni.pulse.rotate"))
            XCTAssertGreaterThan(layer.bounds.width, 0)
        }
    }

    func testRecipeRejectsANonNeutralLastSample() {
        XCTAssertNil(ShellPulseRecipe("pulse:1:1:0,12:::"))
        XCTAssertNil(ShellPulseRecipe("pulse:1:1:::0,3:"))
        XCTAssertNotNil(ShellPulseRecipe("pulse:1:1:12,0:::"))
        XCTAssertNil(ShellPulseRecipe("pulse:1:1:0,360,0:::"))
        XCTAssertNil(ShellPulseRecipe("pulse:1:1:0,-180,0:::"))
        XCTAssertNotNil(ShellPulseRecipe("pulse:1:1:0,90,179,0:::"))
    }

    func testQuarterTurnPulsesUseTheLocalBoundsMidpoint() throws {
        let scene = try scene()
        var paint = try paint(recipe())
        paint.quarter = true
        paint.rotation = .pi / 2
        paint.frameSize = CGSize(width: 20, height: 100)
        submit([
            .paint(slot: 0, paint, animation: nil),
            .frame(slot: 0, rect: CGRect(x: 30, y: 40, width: 20, height: 100), animation: nil)
        ], to: scene)
        for channel in ["rotate", "scale"] {
            let track = try animation(scene, channel)
            let value = try XCTUnwrap(track.values?[1] as? NSValue).caTransform3DValue
            XCTAssertEqual(value.m11 * 50 + value.m21 * 10 + value.m41, 50)
            XCTAssertEqual(value.m12 * 50 + value.m22 * 10 + value.m42, 10)
        }
    }

    func testPulseRemainsAdditiveDuringPresenceAndLaterPaintAnimation() throws {
        let scene = try scene()
        let renderer = try XCTUnwrap(renderers.first)
        let presenceScale = 0.5
        // A quarter turn keeps edges axis-aligned for the byte-for-byte comparisons.
        let pulse = try recipe("0,90,0:::")
        var paint = paint(pulse)
        paint.frameSize = Self.bar.size
        paint.appear = ShellPresence(
            opacity: 1, scale: presenceScale, offset: .zero,
            animation: ShellAnimation(motion: .ease(seconds: 1), speed: 1)
        )
        submit([
            .remove(slot: 0),
            .insert(slot: 0, parent: -1, kind: .box, after: -1),
            .paint(slot: 0, paint, animation: nil),
            .frame(slot: 0, rect: Self.bar, animation: nil)
        ], to: scene)
        let halfway = (presenceScale + 1) / 2
        let reference = try plainRender(
            model: pivoted(CATransform3DMakeScale(halfway, halfway, 1)), share: 1, rotate: 90
        )
        let duringPresence = try ShellLayerScene.engineQueue.sync { try renderer.render(paused: 1000.5) }
        XCTAssertEqual(duringPresence, reference)
        paint = self.paint(pulse, scale: 1.1)
        paint.frameSize = Self.bar.size
        submit([
            .paint(slot: 0, paint, animation: ShellAnimation(motion: .ease(seconds: 1), speed: 1))
        ], to: scene)
        let duringPaint = try ShellLayerScene.engineQueue.sync { try renderer.render(paused: 1000.5) }
        XCTAssertEqual(duringPaint, reference)
    }

    func testRenderedPulseComposesRotationScaleAndOffsetsAndReturnsToTheModel() throws {
        let scale = 1.2
        let grow = 0.2
        let offset = CGPoint(x: 6, y: -4)
        let radius = hypot(Self.bar.width, Self.bar.height) / 2 * scale * (1 + grow)
        let zoom: CGFloat = 4
        let side = Int(2 * ceil(radius + max(abs(offset.x), abs(offset.y))) * zoom)
        let root = renderRoot(side: side, zoom: zoom)
        let begin = 1000.0
        root.speed = 0
        root.timeOffset = begin
        let scene = ShellLayerScene(container: root, scale: 1)
        let renderer = try ShellLayerScene.engineQueue.sync {
            try ShellOffscreenRenderer(root: root, width: side, height: side)
        }
        let rotation = 20 * Double.pi / 180
        var paint = paint(scale: scale)
        paint.rotation = rotation
        paint.frameSize = Self.bar.size
        submit([
            .insert(slot: 0, parent: -1, kind: .box, after: -1),
            .paint(slot: 0, paint, animation: nil),
            .frame(slot: 0, rect: Self.bar, animation: nil)
        ], to: scene)
        let beforePulse = try ShellLayerScene.engineQueue.sync {
            try XCTUnwrap(scene.layers[0]).edgeAntialiasingMask = []
            return try renderer.render(paused: begin)
        }
        paint.pulse = try recipe()
        submit([.paint(slot: 0, paint, animation: nil)], to: scene)

        let model = pivoted(
            CATransform3DConcat(CATransform3DMakeScale(scale, scale, 1), CATransform3DMakeRotation(rotation, 0, 0, 1))
        )
        let duration = 1.0
        for elapsed in [0.0, 0.5, 0.9999] {
            let bytes = try ShellLayerScene.engineQueue.sync { try renderer.render(paused: begin + elapsed) }
            let reference = try plainRender(
                model: model, share: 1 - abs(elapsed - duration / 2) / (duration / 2),
                rotate: 30, grow: grow, offset: offset, side: side, zoom: zoom
            )
            XCTAssertEqual(bytes, reference, "\(elapsed)")
            if elapsed == 0 {
                XCTAssertEqual(bytes, beforePulse)
            } else {
                XCTAssertNotEqual(bytes, beforePulse, "\(elapsed)")
            }
        }
        let afterPulse = try ShellLayerScene.engineQueue.sync { try renderer.render(paused: begin + 1.001) }
        XCTAssertEqual(afterPulse, beforePulse)
    }

    private func pivoted(_ delta: CATransform3D) -> CATransform3D {
        let center = CATransform3DMakeTranslation(Self.bar.width / 2, Self.bar.height / 2, 0)
        return CATransform3DConcat(CATransform3DConcat(CATransform3DInvert(center), delta), center)
    }

    private func keyframed(_ value: (Double) -> CATransform3D, share: Double) -> CATransform3D {
        let peak = pivoted(value(1))
        var term = value(share)
        term.m41 = peak.m41 * share
        term.m42 = peak.m42 * share
        return term
    }

    private func renderRoot(side: Int, zoom: CGFloat) -> CALayer {
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: side, height: side)
        root.isGeometryFlipped = true
        if zoom != 1 {
            let center = CGFloat(side) / (2 * zoom)
            root.anchorPoint = .zero
            root.position = .zero
            root.sublayerTransform = CATransform3DTranslate(
                CATransform3DMakeScale(zoom, zoom, 1), center - Self.bar.midX, center - Self.bar.midY, 0
            )
        }
        return root
    }

    private func plainRender(
        model: CATransform3D, share: Double, rotate: Double, grow: Double = 0, offset: CGPoint = .zero,
        side: Int = 256, zoom: CGFloat = 1
    ) throws -> [UInt8] {
        let rotation = keyframed({ CATransform3DMakeRotation(rotate * $0 * .pi / 180, 0, 0, 1) }, share: share)
        let growth = keyframed({ CATransform3DMakeScale(1 + grow * $0, 1 + grow * $0, 1) }, share: share)
        let root = renderRoot(side: side, zoom: zoom)
        let layer = CALayer()
        if zoom != 1 { layer.edgeAntialiasingMask = [] }
        layer.anchorPoint = .zero
        layer.backgroundColor = CGColor(gray: 1, alpha: 1)
        layer.position = CGPoint(x: Self.bar.minX + offset.x * share, y: Self.bar.minY + offset.y * share)
        layer.bounds = CGRect(origin: .zero, size: Self.bar.size)
        layer.transform = CATransform3DConcat(CATransform3DConcat(model, rotation), growth)
        root.addSublayer(layer)
        let bytes = try ShellLayerScene.engineQueue.sync {
            try ShellOffscreenRenderer(root: root, width: side, height: side).render()
        }
        XCTAssertTrue(bytes.contains { $0 > 0 })
        return bytes
    }
}
