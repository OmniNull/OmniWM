// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMScriptHost
import OmniWMShellCore
import QuartzCore
import XCTest

@MainActor
final class ShellPictureTests: XCTestCase {
    private static let scale: CGFloat = 2
    private static let side = CGFloat(ShellWireDecoder.symbolSize)
    private static let app = "com.apple.finder"

    func testFilledSymbolsKeepTheMarkInsideThem() throws {
        for (marked, plain) in [
            ("xmark.circle.fill", "circle.fill"),
            ("exclamationmark.triangle.fill", "triangle.fill")
        ] {
            let outline = try Self.coverage(plain)
            let shown = try Self.coverage(marked)
            XCTAssertEqual(shown.count, outline.count, marked)
            let mark = zip(shown, outline).filter { $0 == 0 && $1 == .max }
            XCTAssertFalse(mark.isEmpty, marked)
        }
    }

    func testSymbolsAndIconsAreDrawnForTheSizeTheyAreShownAt() async throws {
        let fixture = ShellBackingScaleFixture(scale: Self.scale)
        fixture.apply(Self.nodes(size: Self.side), strings: ["circle.fill", Self.app])
        await fixture.complete()
        let symbol = try Self.image(.symbol, in: fixture.surface)
        XCTAssertEqual([symbol.width, symbol.height], [Self.pixels(Self.side), Self.pixels(Self.side)])
        let icon = try Self.image(.image, in: fixture.surface)
        XCTAssertEqual(icon.width, try Self.iconPixels(Self.side, fixture.surface.resources))
        XCTAssertEqual(icon.bitsPerPixel, symbol.bitsPerPixel)
    }

    func testAnotherSurfaceShowsThePicturesAlreadyDrawn() async throws {
        let resources = ShellResources(motion: MotionPolicy(animationsEnabled: false))
        var drawn: [ElementKind: CGImage] = [:]
        for _ in 0 ..< 2 {
            let fixture = ShellBackingScaleFixture(scale: Self.scale, resources: resources)
            fixture.apply(Self.nodes(size: Self.side), strings: ["circle.fill", Self.app])
            await fixture.complete()
            for kind in [ElementKind.symbol, .image] {
                let image = try Self.image(kind, in: fixture.surface)
                XCTAssertTrue(drawn[kind] == nil || drawn[kind] === image, "\(kind)")
                drawn[kind] = image
            }
        }
    }

    func testAPaletteChangeDrawsIconsAgainAndKeepsSymbols() async throws {
        let resources = ShellResources(motion: MotionPolicy(animationsEnabled: false))
        let fixture = ShellBackingScaleFixture(scale: Self.scale, resources: resources)
        fixture.apply(Self.nodes(size: Self.side), strings: ["circle.fill", Self.app])
        await fixture.complete()
        let icon = try Self.image(.image, in: fixture.surface)
        let symbol = try Self.image(.symbol, in: fixture.surface)
        resources.refreshPalettes(theme: .native)
        fixture.surface.reset(text: fixture.text)
        fixture.apply(Self.nodes(size: Self.side), strings: [])
        await fixture.complete()
        XCTAssertFalse(try Self.image(.image, in: fixture.surface) === icon)
        XCTAssertTrue(try Self.image(.symbol, in: fixture.surface) === symbol)
    }

    func testAGrowingPictureIsDrawnAgainAndAShrinkingOneIsKept() async throws {
        let small = Self.side
        let large = small * 2
        let fixture = ShellBackingScaleFixture(scale: Self.scale)
        fixture.apply(Self.nodes(size: small), strings: ["circle.fill", Self.app])
        await fixture.complete()
        let resources = fixture.surface.resources
        XCTAssertEqual(try Self.image(.image, in: fixture.surface).width, try Self.iconPixels(small, resources))
        fixture.apply(Self.nodes(size: large), strings: [])
        await fixture.complete()
        let grown = try Self.image(.image, in: fixture.surface)
        XCTAssertEqual(grown.width, try Self.iconPixels(large, resources))
        fixture.apply(Self.nodes(size: small), strings: [])
        await fixture.complete()
        XCTAssertTrue(try Self.image(.image, in: fixture.surface) === grown)
    }

    func testANarrowerPictureIsDrawnAgainForItsNewShape() async throws {
        let side = Self.side
        let fixture = ShellBackingScaleFixture(scale: Self.scale)
        fixture.apply(Self.nodes(size: CGSize(width: side * 4, height: side)), strings: ["circle.fill", Self.app])
        await fixture.complete()
        fixture.apply(Self.nodes(size: side), strings: [])
        await fixture.complete()
        for kind in [ElementKind.symbol, .image] {
            let image = try Self.image(kind, in: fixture.surface)
            XCTAssertEqual(image.width, image.height, "\(kind)")
        }
    }

    func testTheLockedMarkIsDrawnOnce() throws {
        let resources = ShellResources(motion: MotionPolicy(animationsEnabled: false))
        let images = try (0 ..< 2).map { _ in
            let widget = try ShellRenderedWidget(name: "lock", source: """
            function render(ctx) return ui.symbol{ key = "lock", name = "omniwm.lock", color = "#0000FF" } end
            """, resources: resources)
            widget.render(ShellBarData())
            let handle = try XCTUnwrap(widget.surface.layout.handle(forKey: "lock"))
            let scene = widget.surface.scene
            return try XCTUnwrap(ShellLayerScene.engineQueue.sync { Self.contents(scene, handle) })
        }
        XCTAssertTrue(images[0] === images[1])
    }

    func testTheSecureInputMarkIsItsTintPlusARedLock() throws {
        let resources = ShellResources(motion: MotionPolicy(animationsEnabled: false))
        let widget = try ShellRenderedWidget(name: "lock", source: """
        function render(ctx)
            return ui.row{ gap = 0, pad = 0,
                ui.symbol{ key = "mark", name = "omniwm", size = 24, w = 24, h = 24, color = "#0000FF" },
                ui.symbol{ key = "lock", name = "omniwm.lock", size = 24, w = 24, h = 24, color = "#0000FF" } }
        end
        """, resources: resources)
        widget.render(ShellBarData())
        let scene = widget.surface.scene
        for (key, expected) in [("mark", ["blue"]), ("lock", ["blue", "red"])] as [(String, Set<String>)] {
            let handle = try XCTUnwrap(widget.surface.layout.handle(forKey: key))
            let image = try XCTUnwrap(ShellLayerScene.engineQueue.sync { Self.contents(scene, handle) })
            XCTAssertEqual(try Self.hues(image), expected, key)
        }
    }

    func testTheStoreStaysWithinItsLimit() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let size = UInt32(ShellWireDecoder.symbolSize) * 10
        let style = size * 100 << OMNI_STYLE_SIZE_SHIFT
        let side = Int(size)
        let cost = side * side * ShellPictureStore.detail * ShellPictureStore.detail * 4
        for step in 0 ... ShellPictureStore.byteLimit / cost {
            let tint = CGColor(srgbRed: CGFloat(step % 256) / 255, green: CGFloat(step / 256) / 255, blue: 0, alpha: 1)
            let picture = ShellPicture(source: .symbol(name: "circle.fill", style: style), tint: tint)
            XCTAssertNotNil(ShellPictureStore.image(picture, width: side, height: side, space: space))
            XCTAssertLessThanOrEqual(ShellPictureStore.retainedBytes, ShellPictureStore.byteLimit)
        }
    }

    func testTextAndPicturesAreDrawnInTheColourSpaceOfTheirWindow() async throws {
        let space = try XCTUnwrap(NSColorSpace.displayP3.cgColorSpace)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.colorSpace = .displayP3
        let fixture = ShellBackingScaleFixture(scale: Self.scale)
        window.contentView = fixture.surface.view
        fixture.apply(Self.nodes(size: Self.side), strings: ["circle.fill", Self.app])
        await fixture.complete()
        XCTAssertEqual(try Self.image(.symbol, in: fixture.surface).colorSpace, space)
        let scene = fixture.surface.scene
        ShellLayerScene.engineQueue.sync {
            XCTAssertEqual(
                scene.rasterize("text", style: 0, color: CGColor(gray: 1, alpha: 1), maxWidth: 0, lines: 1)?.colorSpace,
                space
            )
        }

        let next = try XCTUnwrap(NSColorSpace.genericRGB.cgColorSpace)
        XCTAssertNotEqual(next, space)
        fixture.surface.updateColorSpace(next)
        for kind in [ElementKind.symbol, .image] {
            XCTAssertEqual(try Self.image(kind, in: fixture.surface).colorSpace, next, "\(kind)")
        }
    }

    func testPopoutsAndDrawersKnowTheColoursOfTheirDisplayBeforeTheyOpen() throws {
        let resources = ShellResources(motion: MotionPolicy(animationsEnabled: false))
        for screen in NSScreen.screens {
            let space = try XCTUnwrap(screen.colorSpace?.cgColorSpace)
            let key = ShellBarKey(monitor: Monitor.ID(displayId: screen.displayId ?? CGMainDisplayID()))
            let popout = ShellPopout(
                widget: "popout", key: key, anchor: ShellAnchor(frame: screen.visibleFrame, level: .statusBar),
                screen: screen, resources: resources, directories: [], tracksDismissal: false, onDismiss: {}
            )
            let drawer = ShellEdgeDrawer(
                id: "drawer", edge: .left, screen: screen, resources: resources,
                members: [.init(widget: "drawer", key: key, directories: [])], onDismiss: {}
            )
            defer { drawer.close(animated: false) }
            XCTAssertEqual(popout.surface.colorSpace, space, screen.localizedName)
            XCTAssertEqual(drawer.sections.map(\.surface.colorSpace), [space], screen.localizedName)
        }
    }

    private static func pixels(_ points: CGFloat) -> Int {
        Int((points * scale).rounded()) * ShellPictureStore.detail
    }

    private static func iconPixels(_ points: CGFloat, _ resources: ShellResources) throws -> Int {
        var shown = CGRect(x: 0, y: 0, width: points * scale, height: points * scale)
        let icon = try XCTUnwrap(resources.icon(for: app)?.cgImage(forProposedRect: &shown, context: nil, hints: nil))
        return min(icon.width, pixels(points))
    }

    private static func nodes(size: CGFloat) -> [omni_wire_node] {
        nodes(size: CGSize(width: size, height: size))
    }

    private static func nodes(size: CGSize) -> [omni_wire_node] {
        var root = ShellBackingScaleFixture.node(.group, size: size)
        var symbol = ShellBackingScaleFixture.node(.symbol, size: size)
        symbol.text = 1
        symbol.subtree_end = 2
        var icon = ShellBackingScaleFixture.node(.image, size: size)
        icon.text = 2
        icon.subtree_end = 3
        root.subtree_end = 3
        return [root, symbol, icon]
    }

    private static func image(_ kind: ElementKind, in surface: ShellWidgetSurface) throws -> CGImage {
        let layout = surface.layout
        let handle = try XCTUnwrap(layout.core.elements { _ in true }.first { layout.core.kind(of: $0) == kind })
        let scene = surface.scene
        return try XCTUnwrap(ShellLayerScene.engineQueue.sync { contents(scene, handle) })
    }

    private nonisolated static func contents(_ scene: ShellLayerScene, _ handle: ElementHandle) -> CGImage? {
        guard let contents = scene.layers[handle.slot]?.contents as CFTypeRef?,
              CFGetTypeID(contents) == CGImage.typeID else { return nil }
        return unsafeDowncast(contents, to: CGImage.self)
    }

    private static func coverage(_ name: String) throws -> [UInt8] {
        let side = Int(Self.side * scale)
        let image = try XCTUnwrap(ShellPictureStore.image(
            ShellPicture(source: .symbol(name: name, style: 0), tint: CGColor(gray: 1, alpha: 1)),
            width: side, height: side, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        ))
        return try bytes(image).map(\.alpha)
    }

    private nonisolated static func hues(_ image: CGImage) throws -> Set<String> {
        Set(try bytes(image).filter { $0.alpha == .max }.compactMap { pixel in
            pixel.red > pixel.blue ? "red" : pixel.blue > pixel.red ? "blue" : nil
        })
    }

    private nonisolated static func bytes(
        _ image: CGImage
    ) throws -> [(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8)] {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(ShellPictureStore.bitmap(width: image.width, height: image.height, space: space))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return (0 ..< image.height).flatMap { row in
            (0 ..< image.width).map { column in
                let pixel = data + row * context.bytesPerRow + column * 4
                return (pixel[2], pixel[1], pixel[0], pixel[3])
            }
        }
    }
}
