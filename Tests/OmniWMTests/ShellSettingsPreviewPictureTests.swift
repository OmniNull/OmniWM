// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class ShellSettingsPreviewPictureTests: XCTestCase {
    private static let red: [UInt8] = [255, 0, 0, 255]
    private static let blue: [UInt8] = [0, 0, 255, 255]
    private static let canvas = CGSize(width: 120, height: 80)
    private static let box = CGRect(x: 20, y: 24, width: 40, height: 16)

    private struct Picture {
        let width: Int
        let height: Int
        private let pixels: [[UInt8]]

        init(_ image: CGImage) throws {
            width = image.width
            height = image.height
            let context = try XCTUnwrap(CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                bitmapInfo: CGBitmapInfo(alpha: .premultipliedLast)
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let bytes = try UnsafeRawBufferPointer(start: XCTUnwrap(context.data), count: width * height * 4)
            pixels = stride(from: 0, to: bytes.count, by: 4).map { Array(bytes[$0 ..< $0 + 4]) }
        }

        func pixels(in area: CGRect) -> [[UInt8]] {
            (Int(area.minY) ..< Int(area.maxY)).flatMap { y in
                pixels[y * width + Int(area.minX) ..< y * width + Int(area.maxX)]
            }
        }

        func area(of color: [UInt8]) -> CGRect {
            let found = pixels.indices.filter { pixels[$0] == color }
            let area = found.reduce(CGRect.null) {
                $0.union(CGRect(x: $1 % width, y: $1 / width, width: 1, height: 1))
            }
            XCTAssertEqual(found.count, area.isNull ? 0 : Int(area.width * area.height))
            return area
        }
    }

    func testAShadowWithAPositiveOffsetFallsBelowWithAndWithoutGlass() async throws {
        let box = Self.box
        let drop = 10
        for scale in [1, 2] {
            for glass in ["", "ui.glass{ w = 20, h = 10, dx = 90, align = 'topLeading', ui.shape{ w = 20, h = 10 } }"] {
                let picture = try await picture("""
                ui.box{ \(Self.place(box)), fill = '#ff0000',
                    shadow = '#0000ff', shadowRadius = 0, shadowOffset = { x = 0, y = \(drop) } }, \(glass)
                """, scale: scale)
                XCTAssertEqual(picture.area(of: Self.red), Self.pixels(box, scale), "\(scale)x \(glass)")
                XCTAssertEqual(
                    picture.area(of: Self.blue),
                    Self.pixels(CGRect(x: box.minX, y: box.maxY, width: box.width, height: CGFloat(drop)), scale),
                    "\(scale)x \(glass)"
                )
            }
        }
    }

    func testAMaskedElementIsKeptInsideItsMask() async throws {
        let box = Self.box
        let leading = CGRect(x: box.minX, y: box.minY, width: box.width / 2, height: box.height)
        let size = "w = \(Int(box.width)), h = \(Int(box.height))"
        for mask in [
            "ui.shader{ source = 'leading.metal', mask = true, \(size) }",
            "ui.path{ mask = true, \(size), d = 'M0 0 H\(Int(leading.width)) V\(Int(box.height)) H0 Z' }"
        ] {
            let picture = try await picture(
                "ui.stack{ \(Self.place(box)), fill = '#ff0000', \(mask) }",
                files: ["leading.metal": """
                float4 shade(float2 uv, constant OmniShader& shader) { return float4(uv.x < 0.5 ? 1 : 0); }
                """]
            )
            XCTAssertEqual(picture.area(of: Self.red), Self.pixels(leading, 1), mask)
            let hidden = CGRect(x: leading.maxX, y: box.minY, width: box.maxX - leading.maxX, height: box.height)
            XCTAssertTrue(picture.pixels(in: hidden).allSatisfy { $0 == [0, 0, 0, 0] }, mask)
        }
    }

    func testAnEffectIsDrawnAsItsFirstFrame() async throws {
        let box = Self.box
        let top = CGRect(x: box.minX, y: box.minY, width: box.width, height: box.height / 2)
        let picture = try await picture("""
        ui.stack{ \(Self.place(box)), effect = { source = 'swap.metal', fps = 30, bleed = 4 },
            ui.box{ w = \(Int(top.width)), h = \(Int(top.height)), align = 'topLeading', fill = '#ff0000' } }
        """, files: ["swap.metal": """
        #define OMNI_TEXTURE
        float4 shade(float2 uv, constant OmniShader& shader, texture2d<float> image) {
            float4 color = omni_sample(image, uv);
            return shader.time == 0 ? color.bgra : color;
        }
        """], scale: 2)
        XCTAssertEqual(picture.area(of: Self.blue), Self.pixels(top, 2))
        XCTAssertTrue(picture.area(of: Self.red).isNull)
    }

    func testAnEffectThatDoesNotCompileReportsItsFile() async throws {
        do {
            _ = try await picture(
                "ui.stack{ \(Self.place(Self.box)), effect = { source = 'broken.metal' }, ui.text{ text = 'A' } }",
                files: ["broken.metal": "float4 shade("]
            )
            XCTFail("A broken effect unexpectedly produced a picture")
        } catch let error as ShellScriptFailure {
            XCTAssertTrue(error.message.hasPrefix("broken.metal: "), error.message)
        }
    }

    func testTextFieldsShowWhatTheirNativeFieldDraws() async throws {
        let field = CGRect(x: 10, y: 12, width: 90, height: 44)
        for content in [
            "text = 'Hglpq', placeholder = 'Search'", "placeholder = 'Search'",
            "text = 'A line that wraps', multiline = true", "placeholder = 'Notes', multiline = true"
        ] {
            let source = """
            ui.input{ key = 'field', \(Self.place(field)), \(content), size = 15, weight = 'bold', color = '#ff0000' }
            """
            for dark in [false, true] {
                let shown = try await picture(source, scale: 2, dark: dark).pixels(in: Self.pixels(field, 2))
                let native = try nativeField(source, dark: dark, scale: 2)
                let expected = native.pixels(in: CGRect(x: 0, y: 0, width: native.width, height: native.height))
                XCTAssertTrue(expected.contains { $0[3] > 0 }, content)
                XCTAssertTrue(shown == expected, "\(content) \(dark ? "dark" : "light")")
            }
        }
    }

    func testAFieldTooWideForTheFullScaleKeepsItsTextSize() async throws {
        let limit = CGFloat(ShellSettingsPreviewResolution.maximumDimension)
        let area = CGRect(origin: .zero, size: Self.canvas)
        func field(width: CGFloat, scale: Int) async throws -> Picture {
            let canvas = CGSize(width: width, height: Self.canvas.height)
            return try await picture(Self.field(CGRect(origin: .zero, size: canvas)), scale: scale, canvas: canvas)
        }
        let wide = try await field(width: limit, scale: 2).pixels(in: area)
        let narrow = try await field(width: limit / 4, scale: 1).pixels(in: area)
        XCTAssertTrue(narrow.contains { $0[3] > 0 })
        XCTAssertTrue(wide == narrow)
    }

    func testAFieldLargerThanItsWidgetIsDrawnOnlyWhereItShows() async throws {
        let limit = CGFloat(ShellSettingsPreviewResolution.maximumDimension)
        let scale = 2
        let whole = CGRect(origin: .zero, size: Self.canvas)
        let wide = CGRect(x: 0, y: 0, width: limit, height: whole.height)
        let moved = wide.offsetBy(dx: -8, dy: -4)
        let expected = try await picture(Self.field(whole), scale: scale)
        for frame in [wide, moved] {
            let shown = frame.intersection(whole).intersection(whole.offsetBy(dx: frame.minX, dy: frame.minY))
            let drawn = try await picture(Self.field(frame), scale: scale).pixels(in: Self.pixels(shown, scale))
            let part = shown.offsetBy(dx: -frame.minX, dy: -frame.minY)
            XCTAssertTrue(drawn.contains { $0[3] > 0 }, "\(frame)")
            XCTAssertTrue(drawn == expected.pixels(in: Self.pixels(part, scale)), "\(frame)")
        }
        for frame in [wide, moved, CGRect(x: 0, y: 0, width: limit, height: limit)] {
            let shown = Self.pixels(frame.intersection(whole), scale).size
            XCTAssertEqual(try fieldPictures(frame, scale: CGFloat(scale)), [shown], "\(frame)")
        }
    }

    func testAFieldAsLargeAsAPreviewMayBeStaysWithinItsLimit() throws {
        let limit = CGFloat(ShellSettingsPreviewResolution.maximumDimension)
        let canvas = CGSize(width: limit / 2, height: limit * 3 / 8)
        let scale = ShellSettingsPreviewResolution.scale(size: canvas, requested: 2)
        let picture = try XCTUnwrap(
            fieldPictures(CGRect(origin: .zero, size: canvas), scale: scale, canvas: canvas)
                .first
        )
        XCTAssertLessThan(scale, 2)
        XCTAssertLessThanOrEqual(Int(picture.width * picture.height), ShellSettingsPreviewResolution.maximumPixels)
    }

    private func fieldPictures(_ frame: CGRect, scale: CGFloat, canvas: CGSize = canvas) throws -> [CGSize] {
        let source = Self.widget(Self.field(frame), canvas: canvas)
        let widget = try ShellRenderedWidget(name: "large-field", source: source, scale: scale)
        widget.surface.view.setFrameSize(canvas)
        widget.render(ShellBarData())
        return ShellSettingsPreviewRaster.textInputs(of: widget.surface, scale: scale).compactMap { command in
            guard case let .image(_, image?, _, _, _) = command else { return nil }
            return CGSize(width: image.width, height: image.height)
        }
    }

    func testAWindowIconShowsTheAppOfTheSampleWindow() async throws {
        let values = ShellSettingsPreviewSamples.values(style: .init(), islandSize: nil, dark: false, scale: 1)
        var icons: [[[UInt8]]] = []
        for source in [
            "window = ctx.data.bar.workspaces[1].windows[1].id", "app = ctx.data.bar.workspaces[1].windows[1].bundle",
            "app = 'com.example.unknown'"
        ] {
            let picture = try await picture("ui.icon{ \(Self.place(Self.box)), \(source) }", values: values)
            icons.append(picture.pixels(in: Self.box))
        }
        XCTAssertTrue(icons[0] == icons[1])
        XCTAssertFalse(icons[1] == icons[2])
    }

    private static func field(_ frame: CGRect) -> String {
        "ui.input{ key = 'field', \(place(frame)), text = 'Field' }"
    }

    private static func place(_ frame: CGRect) -> String {
        "w = \(Int(frame.width)), h = \(Int(frame.height)), dx = \(Int(frame.minX)), dy = \(Int(frame.minY)), "
            + "align = 'topLeading'"
    }

    private static func pixels(_ frame: CGRect, _ scale: Int) -> CGRect {
        frame.applying(CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale)))
    }

    private static func widget(_ content: String, canvas: CGSize = canvas) -> String {
        """
        function render(ctx)
            return ui.stack{ w = \(Int(canvas.width)), h = \(Int(canvas.height)), align = 'topLeading',
                \(content) }
        end
        """
    }

    private func picture(
        _ content: String, files: [String: String] = [:], values: [String: [UInt8]] = [:], scale: Int = 1,
        dark: Bool = false, canvas: CGSize = canvas
    ) async throws -> Picture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = directory.appendingPathComponent("widgets/sample")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let entry = folder.appendingPathComponent("init.luau")
        try Self.widget(content, canvas: canvas).write(to: entry, atomically: true, encoding: .utf8)
        for (name, source) in files {
            try source.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let trees = try await ShellSettingsPreviewRenderer.shared.render(
            inputs: [.init(
                name: "sample", shellDirectory: directory, sourceURL: entry, directories: [directory],
                profile: "default"
            )], values: values, settings: [:], expanded: nil
        )
        let images = try await ShellSettingsPreviewRaster.render(
            trees, theme: ShellConfig().theme, dark: dark, scale: CGFloat(scale), limit: nil
        )
        let image = try XCTUnwrap(images.first).image
        let drawn = ShellSettingsPreviewResolution.scale(size: canvas, requested: CGFloat(scale))
        XCTAssertEqual(
            CGSize(width: image.width, height: image.height),
            canvas.applying(.init(scaleX: drawn, y: drawn))
        )
        return try Picture(image)
    }

    private func nativeField(_ content: String, dark: Bool, scale: CGFloat) throws -> Picture {
        let widget = try ShellRenderedWidget(name: "native-field", source: Self.widget(content), scale: scale)
        widget.surface.view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        widget.surface.view.setFrameSize(Self.canvas)
        widget.render(ShellBarData())
        let input = try XCTUnwrap(widget.surface.textInputs.values.first)
        let size = input.view.bounds.size
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        )?.retagging(with: .sRGB))
        bitmap.size = size
        input.view.cacheDisplay(in: input.view.bounds, to: bitmap)
        return try Picture(XCTUnwrap(bitmap.cgImage))
    }
}
