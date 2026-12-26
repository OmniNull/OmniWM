// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreText
@testable import OmniWM
import OmniWMScriptHost
import QuartzCore
import XCTest

@MainActor
final class ShellTextRasterTests: XCTestCase {
    func testReusedTextBitmapClearsPixelsAndPreservesEarlierImages() throws {
        for scale: CGFloat in [1, 2] {
            try ShellLayerScene.engineQueue.sync {
                let scene = ShellLayerScene(container: CALayer(), scale: scale)
                let opaque = CGColor(srgbRed: 0.8, green: 0.2, blue: 0.4, alpha: 1)
                let transparent = CGColor(srgbRed: 0.2, green: 0.6, blue: 1, alpha: 0)
                let translucent = CGColor(srgbRed: 0.2, green: 0.6, blue: 1, alpha: 0.3)
                let initial = try XCTUnwrap(scene.rasterize(
                    "88888888", style: 4, color: opaque, maxWidth: 0, lines: 1
                ))
                let context = try XCTUnwrap(scene.textContext)
                var retained = [(initial, try pixels(initial))]
                XCTAssertTrue(retained[0].1.contains { $0 != 0 })
                for (text, color) in [("        ", opaque), ("88888888", transparent), ("11111111", translucent)] {
                    let image = try XCTUnwrap(scene.rasterize(
                        text, style: 4, color: color, maxWidth: 0, lines: 1
                    ))
                    let fresh = ShellLayerScene(container: CALayer(), scale: scale)
                    let expected = try XCTUnwrap(fresh.rasterize(
                        text, style: 4, color: color, maxWidth: 0, lines: 1
                    ))
                    XCTAssertTrue(scene.textContext === context)
                    XCTAssertEqual(image.width, initial.width)
                    XCTAssertEqual(image.height, initial.height)
                    try assertImagesEqual(image, expected)
                    if color.alpha == 0 || text.allSatisfy(\.isWhitespace) {
                        XCTAssertTrue(try pixels(image).allSatisfy { $0 == 0 })
                    }
                    for (previous, bytes) in retained {
                        XCTAssertEqual(try pixels(previous), bytes)
                    }
                    retained.append((image, try pixels(image)))
                }
            }
        }
    }

    func testReusedTextRasterMatchesFreshScenesAcrossFontsScriptsAndWrapping() throws {
        let samples: [(text: String, style: UInt32, width: CGFloat, lines: Int)] = [
            ("0123456789 42%", 4, 0, 1),
            ("👩🏽‍💻 🌈 🇨🇦", 0, 0, 1),
            ("Ångström déjà vu e\u{301}", 1, 0, 1),
            ("مرحبا بالعالم · שלום", 0, 0, 1),
            ("An active window title that needs truncation", 0, 100, 1),
            ("Wrapped café text 👩🏽‍💻 with multiple lines and a truncated ending", 0, 90, 3)
        ]
        for scale: CGFloat in [1, 2] {
            try ShellLayerScene.engineQueue.sync {
                let scene = ShellLayerScene(container: CALayer(), scale: scale)
                for (index, sample) in (samples + samples.reversed()).enumerated() {
                    let color = CGColor(srgbRed: 0.3, green: 0.7, blue: 0.9, alpha: index.isMultiple(of: 2) ? 1 : 0.4)
                    let fresh = ShellLayerScene(container: CALayer(), scale: scale)
                    let expected = try XCTUnwrap(fresh.rasterize(
                        sample.text, style: sample.style, color: color, maxWidth: sample.width, lines: sample.lines
                    ))
                    let first = try XCTUnwrap(scene.rasterize(
                        sample.text, style: sample.style, color: color, maxWidth: sample.width, lines: sample.lines
                    ))
                    let context = try XCTUnwrap(scene.textContext)
                    let second = try XCTUnwrap(scene.rasterize(
                        sample.text, style: sample.style, color: color, maxWidth: sample.width, lines: sample.lines
                    ))
                    XCTAssertTrue(scene.textContext === context)
                    try assertImagesEqual(first, expected)
                    try assertImagesEqual(second, expected)
                }
            }
        }
    }

    private func shaped(
        _ text: String, style: UInt32 = 0, letterSpacing: Int16 = 0, lineHeight: UInt16 = 0,
        room: Float = .infinity, limit: UInt8 = 0
    ) -> ShellTextPicture {
        let entry = ShellTextEntry(
            text, font: ShellTextStyle.font(for: style),
            key: ShellTextKey(id: 1, style: style, letterSpacing: letterSpacing, lineHeight: lineHeight),
            room: room, limit: limit
        )
        return ShellTextPicture(text: entry.text, layout: entry.layout)
    }

    func testShapedTextDrawsTheSamePixelsAsOtherText() throws {
        let family = UInt32(try ShellFontFixture.id()) << OMNI_STYLE_FONT_SHIFT
        let samples: [(text: String, style: UInt32, width: CGFloat, lines: Int)] = [
            ("0123456789 42%", 4, 0, 1),
            ("👩🏽‍💻 🌈 🇨🇦", 0, 0, 1),
            ("مرحبا بالعالم · שלום", 0, 0, 1),
            ("An active window title that needs truncation", family, 100, 1),
            ("Wrapped café text 👩🏽‍💻 with multiple lines and a truncated ending", 0, 90, 3),
            ("Wrapped café text with multiple lines that all fit", family | 1, 90, 9),
            ("مرحبا بالعالم وأهلا وسهلا بكم في هذا النص الطويل", 0, 90, 9),
            ("First\nsecond with more words\nthird", 0, 90, 9)
        ]
        for scale: CGFloat in [1, 2] {
            try ShellLayerScene.engineQueue.sync {
                let scene = ShellLayerScene(container: CALayer(), scale: scale)
                for (index, sample) in samples.enumerated() {
                    let color = CGColor(srgbRed: 0.3, green: 0.7, blue: 0.9, alpha: index.isMultiple(of: 2) ? 1 : 0.4)
                    let picture = shaped(
                        sample.text, style: sample.style, room: sample.width > 0 ? Float(sample.width) : .infinity,
                        limit: UInt8(sample.lines)
                    )
                    for smooth in [true, false] {
                        let expected = try XCTUnwrap(scene.rasterize(
                            sample.text, style: sample.style, color: color, maxWidth: sample.width,
                            lines: sample.lines, fontSmoothing: smooth
                        ))
                        let image = try XCTUnwrap(scene.rasterize(picture, color: color, fontSmoothing: smooth))
                        try assertImagesEqual(image, expected)
                    }
                    XCTAssertFalse(picture.text.typesetter === picture.text.drawingTypesetter)
                }
            }
        }
    }

    func testALineHeightBelowTheFontsOwnCutsNoLetter() throws {
        let text = "Ågjpq\nÅgjpq"
        let font = ShellTextStyle.font(for: 0)
        let own = CTFontGetAscent(font) + CTFontGetDescent(font)
        let roomy = UInt16(own.rounded(.up)) * 2
        let color = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        for scale: CGFloat in [1, 2] {
            try ShellLayerScene.engineQueue.sync {
                let scene = ShellLayerScene(container: CALayer(), scale: scale)
                let whole = try XCTUnwrap(scene.rasterize(shaped("Ågjpq", lineHeight: roomy * 100), color: color))
                XCTAssertEqual(whole.height, Int(CGFloat(roomy) * scale))
                for lineHeight in stride(from: roomy % 2 == 0 ? 2 : 1, to: roomy, by: 2) {
                    let image = try XCTUnwrap(scene.rasterize(
                        shaped("Ågjpq", lineHeight: lineHeight * 100),
                        color: color
                    ))
                    XCTAssertEqual(try ink(image), try ink(whole), "\(lineHeight) at \(scale)")
                    let added = image.height - Int(CGFloat(lineHeight) * scale)
                    XCTAssertTrue(added.isMultiple(of: 2), "the letters moved")
                    XCTAssertEqual(added > 0, CGFloat(lineHeight) < own, "\(lineHeight) at \(scale)")
                    let two = try XCTUnwrap(scene.rasterize(shaped(text, lineHeight: lineHeight * 100), color: color))
                    XCTAssertEqual(two.height, image.height + Int(CGFloat(lineHeight) * scale))
                }
            }
        }
    }

    func testLinesStandOneLineHeightApartWithTheirLettersInTheMiddle() throws {
        let lineHeight: UInt16 = 31
        let lines = 3
        let font = ShellTextStyle.font(for: 0)
        let below = (CGFloat(lineHeight) - CTFontGetAscent(font) + CTFontGetDescent(font)) / 2
        let color = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        for scale: CGFloat in [1, 2] {
            try ShellLayerScene.engineQueue.sync {
                let scene = ShellLayerScene(container: CALayer(), scale: scale)
                let text = Array(repeating: "HHH", count: lines).joined(separator: "\n")
                let image = try XCTUnwrap(scene.rasterize(shaped(text, lineHeight: lineHeight * 100), color: color))
                let bytes = try pixels(image)
                let inked = (0 ..< image.height).filter { row in
                    bytes[row * image.bytesPerRow ..< (row + 1) * image.bytesPerRow].contains { $0 != 0 }
                }
                let baseline = scene.snapsToPixels ? (below * scale).rounded() : below * scale
                XCTAssertEqual(inked.filter { !inked.contains($0 + 1) }, (1 ... lines).map {
                    Int((CGFloat($0) * CGFloat(lineHeight) * scale - baseline).rounded(.up)) - 1
                })
            }
        }
    }

    func testSpacedLettersKeepTheirRoomAndTheLastOneIsNotCut() throws {
        let text = "HHHH"
        let font = ShellTextStyle.font(for: 0)
        let natural = CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(ShellTextMeasureTests.attributed(text, font)), nil, nil, nil
        )
        let color = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        try ShellLayerScene.engineQueue.sync {
            let scene = ShellLayerScene(container: CALayer(), scale: 2)
            let plain = try XCTUnwrap(scene.rasterize(shaped(text), color: color))
            for spacing in [4.0, -1.0] {
                let image = try XCTUnwrap(scene.rasterize(
                    shaped(text, letterSpacing: Int16(spacing * 100)),
                    color: color
                ))
                let width = ((natural + Double(text.count - 1) * spacing).rounded(.up) * 2).rounded(.up)
                XCTAssertEqual(image.width, Int(width))
                XCTAssertEqual(try ink(image), try ink(plain), "\(spacing)")
            }
        }
    }

    func testSpacedTextStaysInItsRoomAndIsWholeWhereItFits() throws {
        let text = "Spaced title words"
        let spacing: Int16 = 500
        let color = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let natural = ShellTextMeasurer.measure(text, style: 0, letterSpacing: spacing).width
        try ShellLayerScene.engineQueue.sync {
            let scale: CGFloat = 2
            let scene = ShellLayerScene(container: CALayer(), scale: scale)
            let whole = try XCTUnwrap(scene.rasterize(shaped(text, letterSpacing: spacing, limit: 1), color: color))
            for less in 0 ... Int(natural / 2) {
                let room = natural - Float(less)
                let picture = shaped(text, letterSpacing: spacing, room: room, limit: 1)
                let image = try XCTUnwrap(scene.rasterize(picture, color: color))
                XCTAssertLessThanOrEqual(image.width, Int((CGFloat(room) * scale).rounded(.up)), "\(room)")
                XCTAssertEqual(picture.layout.cut, less > 0)
                if !picture.layout.cut { try assertImagesEqual(image, whole) }
            }
        }
    }

    func testATextWithLessRoomThanItsEllipsisShowsOnlyThatAndNothingWithoutRoom() throws {
        let font = ShellTextStyle.font(for: 0)
        let color = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let ellipsis = CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(ShellTextMeasureTests.attributed("…", font)), nil, nil, nil
        )
        try ShellLayerScene.engineQueue.sync {
            let scene = ShellLayerScene(container: CALayer(), scale: 2)
            for limit: UInt8 in [1, 2] {
                let text = "A title that has to give way"
                let alone = try XCTUnwrap(scene.rasterize(shaped("…", limit: limit), color: color))
                let narrow = try XCTUnwrap(scene.rasterize(
                    shaped(text, room: Float(ellipsis / 2), limit: 1), color: color
                ))
                XCTAssertEqual(try ink(narrow), try ink(alone))
                XCTAssertNil(scene.rasterize(shaped(text, room: 0, limit: limit), color: color))
            }
        }
    }

    func testBitmapContextMatchesDimensionsAndResetsUnsavedTextState() throws {
        try ShellLayerScene.engineQueue.sync {
            let scene = ShellLayerScene(container: CALayer(), scale: 2)
            let initial = try XCTUnwrap(scene.textBitmapContext(width: 32, height: 16))
            initial.textMatrix = CGAffineTransform(scaleX: 2, y: -1)
            initial.move(to: .zero)
            initial.addLine(to: CGPoint(x: 5, y: 5))
            let reused = try XCTUnwrap(scene.textBitmapContext(width: 32, height: 16))
            XCTAssertTrue(reused === initial)
            XCTAssertEqual(reused.textMatrix, .identity)
            XCTAssertTrue(reused.isPathEmpty)
            let taller = try XCTUnwrap(scene.textBitmapContext(width: 32, height: 17))
            XCTAssertFalse(taller === initial)
            XCTAssertEqual(taller.width, 32)
            XCTAssertEqual(taller.height, 17)
            let wider = try XCTUnwrap(scene.textBitmapContext(width: 33, height: 17))
            XCTAssertFalse(wider === taller)
            XCTAssertEqual(wider.width, 33)
            XCTAssertEqual(wider.height, 17)
            XCTAssertTrue(scene.textContext === wider)
            XCTAssertNil(scene.textBitmapContext(width: 0, height: 17))
            XCTAssertNil(scene.textBitmapContext(width: 33, height: 0))
            XCTAssertTrue(scene.textContext === wider)
        }
    }

    func testOversizedTextRendersWithoutReplacingBoundedContext() throws {
        try ShellLayerScene.engineQueue.sync {
            let scene = ShellLayerScene(container: CALayer(), scale: 2)
            let cached = try XCTUnwrap(scene.textBitmapContext(width: 512, height: 512))
            XCTAssertEqual(cached.bytesPerRow * cached.height, 1 << 20)
            XCTAssertTrue(scene.textContext === cached)
            let text = String(repeating: "W", count: 2048)
            let color = CGColor(srgbRed: 0.8, green: 0.3, blue: 0.1, alpha: 0.6)
            let image = try XCTUnwrap(scene.rasterize(text, style: 4, color: color, maxWidth: 0, lines: 1))
            XCTAssertGreaterThan(image.bytesPerRow * image.height, 1 << 20)
            XCTAssertTrue(scene.textContext === cached)
            let fresh = ShellLayerScene(container: CALayer(), scale: 2)
            let expected = try XCTUnwrap(fresh.rasterize(text, style: 4, color: color, maxWidth: 0, lines: 1))
            XCTAssertNil(fresh.textContext)
            try assertImagesEqual(image, expected)
            let bytes = try pixels(image)
            let smaller = try XCTUnwrap(scene.rasterize("42%", style: 4, color: color, maxWidth: 0, lines: 1))
            XCTAssertLessThanOrEqual(smaller.bytesPerRow * smaller.height, 1 << 20)
            XCTAssertFalse(scene.textContext === cached)
            XCTAssertEqual(try pixels(image), bytes)
        }
    }

    func testFontSmoothingDefaultsOnAndCanBeDisabled() throws {
        try ShellLayerScene.engineQueue.sync {
            let scene = ShellLayerScene(container: CALayer(), scale: 2)
            let color = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
            let text = "Workspaces 123"
            let defaultImage = try XCTUnwrap(scene.rasterize(
                text, style: 4, color: color, maxWidth: 0, lines: 1
            ))
            let smoothed = try XCTUnwrap(scene.rasterize(
                text, style: 4, color: color, maxWidth: 0, lines: 1, fontSmoothing: true
            ))
            let crisp = try XCTUnwrap(scene.rasterize(
                text, style: 4, color: color, maxWidth: 0, lines: 1, fontSmoothing: false
            ))
            try assertImagesEqual(defaultImage, smoothed)
            XCTAssertGreaterThan(try ink(smoothed), try ink(crisp))
            let fresh = ShellLayerScene(container: CALayer(), scale: 2)
            let freshCrisp = try XCTUnwrap(fresh.rasterize(
                text, style: 4, color: color, maxWidth: 0, lines: 1, fontSmoothing: false
            ))
            try assertImagesEqual(crisp, freshCrisp)
        }
    }

    func testSingleLineTextRestoresDefaultSmoothingAfterOptOut() throws {
        try assertSmoothingRestored(lines: ["Workspaces 123"])
    }

    func testWrappedTextHonorsSmoothingAndRestoresTheDefault() throws {
        try assertSmoothingRestored(lines: ["Workspaces 123", "Active window"])
    }

    private func assertSmoothingRestored(lines: [String]) throws {
        let captionStyle: UInt32 = 4
        let firstLine = ShellTextMeasurer.measure(try XCTUnwrap(lines.first), style: captionStyle)
        let width = lines.count > 1 ? CGFloat(firstLine.width) : 0
        let text = lines.joined(separator: " ")
        for scale: CGFloat in [1, 2] {
            try ShellLayerScene.engineQueue.sync {
                let scene = ShellLayerScene(container: CALayer(), scale: scale)
                let color = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
                let initial = try XCTUnwrap(scene.rasterize(
                    text, style: captionStyle, color: color, maxWidth: width, lines: lines.count
                ))
                if lines.count > 1 {
                    XCTAssertGreaterThan(initial.height, Int(CGFloat(firstLine.height) * scale))
                }
                let context = try XCTUnwrap(scene.textContext)
                let crisp = try XCTUnwrap(scene.rasterize(
                    text, style: captionStyle, color: color, maxWidth: width, lines: lines.count, fontSmoothing: false
                ))
                XCTAssertTrue(context === scene.textContext)
                let restored = try XCTUnwrap(scene.rasterize(
                    text, style: captionStyle, color: color, maxWidth: width, lines: lines.count
                ))
                XCTAssertTrue(context === scene.textContext)
                XCTAssertLessThan(try ink(crisp), try ink(initial))
                try assertImagesEqual(restored, initial)
            }
        }
    }

    private func ink(_ image: CGImage) throws -> Int {
        try pixels(image).reduce(0) { $0 + Int($1) }
    }

    func testStyleFamilyMeasuresAndRastersWithTheSameFaceAt400And700() throws {
        let family = UInt32(try ShellFontFixture.id()) << OMNI_STYLE_FONT_SHIFT
        let text = "Grotesk 42 wide glyphs"
        let store = ShellFontFixture.store(text)
        var widths: [Float] = []
        for weight: UInt32 in [4, 7] {
            let style = family | weight << OMNI_STYLE_WEIGHT_SHIFT | 1400 << OMNI_STYLE_SIZE_SHIFT
            let measured = store.measureMiss(1, style: style)
            let wrapped = store.measureWrapped(1, style: style, width: 60, lines: 2)
            let font = store.font(style)
            XCTAssertEqual(CTFontCopyFamilyName(font) as String, ShellFontFixture.family)
            XCTAssertEqual(ShellFontFixture.variation(font)[ShellTextStyle.tag("wght")], Double(weight * 100))
            try ShellLayerScene.engineQueue.sync {
                let scene = ShellLayerScene(container: CALayer(), scale: 1)
                let color = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
                let line = try XCTUnwrap(scene.rasterize(text, style: style, color: color, maxWidth: 0, lines: 1))
                XCTAssertEqual(Float(line.width), measured.width)
                XCTAssertEqual(Float(line.height), measured.height)
                let raster = try XCTUnwrap(scene.fonts[style])
                XCTAssertEqual(CTFontCopyPostScriptName(raster) as String, CTFontCopyPostScriptName(font) as String)
                XCTAssertEqual(ShellFontFixture.variation(raster), ShellFontFixture.variation(font))
                let lines = try XCTUnwrap(scene.rasterize(text, style: style, color: color, maxWidth: 60, lines: 2))
                XCTAssertEqual(Float(lines.width), wrapped.width)
                XCTAssertEqual(Float(lines.height), wrapped.height)
            }
            widths.append(measured.width)
        }
        XCTAssertGreaterThan(widths[1], widths[0])
    }

    func testStyleFamilyKeepsTheStyleBaseDefaultSizeAndWeight() throws {
        let family = UInt32(try ShellFontFixture.id()) << OMNI_STYLE_FONT_SHIFT
        let small = ShellTextStyle.font(for: family | 3)
        XCTAssertEqual(CTFontGetSize(small), 10)
        XCTAssertEqual(ShellFontFixture.variation(small)[ShellTextStyle.tag("wght")], 400)
        let bold = ShellTextStyle.font(for: family | 1)
        XCTAssertEqual(CTFontGetSize(bold), 12)
        XCTAssertEqual(ShellFontFixture.variation(bold)[ShellTextStyle.tag("wght")], 700)
        XCTAssertEqual(CTFontCopyFamilyName(bold) as String, ShellFontFixture.family)
        let unpublished = ShellTextStyle.font(for: UInt32(127) << OMNI_STYLE_FONT_SHIFT)
        XCTAssertEqual(
            CTFontCopyPostScriptName(unpublished) as String,
            CTFontCopyPostScriptName(ShellTextStyle.font(for: 0)) as String
        )
    }

    private func pixels(_ image: CGImage) throws -> [UInt8] {
        Array(try XCTUnwrap(image.dataProvider?.data) as Data)
    }

    private func assertImagesEqual(
        _ image: CGImage,
        _ expected: CGImage,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        XCTAssertEqual(image.width, expected.width, file: file, line: line)
        XCTAssertEqual(image.height, expected.height, file: file, line: line)
        XCTAssertEqual(image.bitsPerComponent, expected.bitsPerComponent, file: file, line: line)
        XCTAssertEqual(image.bitsPerPixel, expected.bitsPerPixel, file: file, line: line)
        XCTAssertEqual(image.bytesPerRow, expected.bytesPerRow, file: file, line: line)
        XCTAssertEqual(image.bitmapInfo, expected.bitmapInfo, file: file, line: line)
        XCTAssertEqual(image.renderingIntent, expected.renderingIntent, file: file, line: line)
        XCTAssertEqual(image.shouldInterpolate, expected.shouldInterpolate, file: file, line: line)
        let colorSpace = try XCTUnwrap(image.colorSpace, file: file, line: line)
        let expectedColorSpace = try XCTUnwrap(expected.colorSpace, file: file, line: line)
        XCTAssertTrue(CFEqual(colorSpace, expectedColorSpace), file: file, line: line)
        XCTAssertEqual(try pixels(image), try pixels(expected), file: file, line: line)
    }
}
