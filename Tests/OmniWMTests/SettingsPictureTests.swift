// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class SettingsPictureTests: XCTestCase {
    private let monitorWidth: CGFloat = 360
    private let retinaScale: CGFloat = 2
    private let borderSize = CGSize(width: 210, height: 135)
    private let movementSize = CGSize(width: 210, height: 86)

    private let screenSize = CGSize(width: 218, height: 88)

    override func setUp() async throws {
        await SettingsPictureLibrary.preparation?.value
    }

    private var monitor: SettingsDisplayScene {
        let display = CGSize(width: 2560, height: 1440)
        let menu: CGFloat = 32
        let margin: CGFloat = 12
        let area = CGRect(origin: .zero, size: display).divided(atDistance: menu, from: .minYEdge).remainder
        return SettingsDisplayScene(
            displaySize: display, workingFrame: area.insetBy(dx: margin, dy: margin),
            menuBarHeight: menu, isLaptop: false, hasNotch: false, orientation: .horizontal,
            windows: .columns(visible: 3, span: 0.65), gap: 24,
            border: BorderConfig(
                enabled: true, width: 4, color: SettingsColor(red: 0, green: 0.85, blue: 1, alpha: 1),
                glow: BorderGlow(enabled: true, radius: 10, opacity: 0.8)
            )
        )
    }

    func testFittedColumnsRespectMarginsAndSpacingOnBothAxes() throws {
        let count = 3
        var scene = monitor
        scene.windows = .columns(visible: count, span: 0.65)
        for orientation in Monitor.Orientation.allCases {
            scene.orientation = orientation
            let first = try XCTUnwrap(scene.windowFrame(at: 0))
            let second = try XCTUnwrap(scene.windowFrame(at: 1))
            let last = try XCTUnwrap(scene.windowFrame(at: count - 1))
            XCTAssertEqual(first.origin, scene.workingFrame.origin)
            let horizontal = orientation == .horizontal
            let firstEnd = horizontal ? first.maxX : first.maxY
            XCTAssertEqual(horizontal ? second.minX : second.minY, firstEnd + scene.gap)
            XCTAssertEqual(last.maxX, scene.workingFrame.maxX)
            XCTAssertEqual(last.maxY, scene.workingFrame.maxY)
            XCTAssertNil(scene.windowFrame(at: count))
        }
    }

    func testUnfittedColumnsAndSingleWindowUseTheChosenSpan() throws {
        var scene = monitor
        let span = 0.65
        scene.windows = .columns(visible: nil, span: span)
        let first = try XCTUnwrap(scene.windowFrame(at: 0))
        let expected = ProportionalSize.proportion(span).rawPixels(
            availableSpan: scene.workingFrame.insetBy(dx: -scene.gap, dy: 0).width,
            gaps: scene.gap
        )
        XCTAssertEqual(first.width, expected)
        scene.windows = .columns(visible: nil, span: 1)
        XCTAssertEqual(scene.windowFrame(at: 0), scene.workingFrame)
        XCTAssertNil(scene.windowFrame(at: 1))
        scene.windows = .single(SingleWindowFit(mode: .containerPrimarySpan), columnSpan: span)
        let single = try XCTUnwrap(scene.windowFrame(at: 0))
        XCTAssertEqual(single.minX, scene.workingFrame.midX - expected / 2)
        XCTAssertEqual(single.maxX, scene.workingFrame.midX + expected / 2)
        XCTAssertEqual(single.midX, scene.workingFrame.midX)
        for fit in [
            SingleWindowFit.fullScreen,
            .init(mode: .widthPercent, widthPercent: 50),
            .init(mode: .custom, width: 920, height: 640)
        ] {
            scene.windows = .single(fit, columnSpan: span)
            XCTAssertEqual(scene.windowFrame(at: 0), fit.frame(in: scene.workingFrame))
            XCTAssertNil(scene.windowFrame(at: 1))
        }
    }

    func testDwindleSplitUsesPhysicalRatioAndGap() throws {
        var scene = monitor
        for ratio in DwindleSettings.splitRatioPresets {
            scene.windows = .splits(ratio: ratio)
            let first = try XCTUnwrap(scene.windowFrame(at: 0))
            let second = try XCTUnwrap(scene.windowFrame(at: 1))
            let third = try XCTUnwrap(scene.windowFrame(at: 2))
            let split = DwindleSettings().ratioToFraction(ratio) * scene.workingFrame.width
            XCTAssertEqual(first.width, split - scene.gap / 2)
            XCTAssertEqual(second.minX - first.maxX, scene.gap)
            XCTAssertEqual(third.minY - second.maxY, scene.gap)
            XCTAssertEqual(third.maxY, scene.workingFrame.maxY)
            XCTAssertEqual(third.maxX, scene.workingFrame.maxX)
        }
    }

    func testEachMovementSpotSelectsItsOwnFeel() {
        for feel in MotionFeel.allCases {
            XCTAssertEqual(SettingsMovementPicture.feel(at: SettingsMovementPicture.position(of: feel)), feel)
        }
    }

    func testBorderChangesReachTheDrawing() throws {
        var border = monitor.border
        func pixels() throws -> Data {
            let view = SettingsBorderPicture(border: border).frame(width: borderSize.width, height: borderSize.height)
            let renderer = ImageRenderer(content: view)
            return try XCTUnwrap(renderer.cgImage?.dataProvider?.data) as Data
        }
        let glowing = try pixels()
        border.glow = nil
        let plain = try pixels()
        XCTAssertNotEqual(glowing, plain)
        border.enabled = false
        XCTAssertNotEqual(plain, try pixels())
        border.enabled = true
        border.width *= 2
        XCTAssertNotEqual(plain, try pixels())
        border.gradient = .default
        border.gradient?.enabled = true
        let forward = try pixels()
        border.gradient?.direction = .topRightToBottomLeft
        XCTAssertNotEqual(forward, try pixels())
    }

    func testScreenKeepsItsSizeAndHidesTheHardware() throws {
        var scene = monitor
        let shape = SettingsDisplayPicture.Shape.screen(height: screenSize.height)
        func renderScreen() throws -> CGImage {
            let view = SettingsDisplayPicture(scene: scene, width: screenSize.width, shape: shape)
            let renderer = ImageRenderer(content: view)
            renderer.scale = retinaScale
            return try XCTUnwrap(renderer.cgImage)
        }
        let display = try renderScreen()
        XCTAssertEqual(display.width, Int(screenSize.width * retinaScale))
        XCTAssertEqual(display.height, Int(screenSize.height * retinaScale))
        let corner = try XCTUnwrap(NSBitmapImageRep(cgImage: display).colorAt(x: 0, y: 0))
        XCTAssertEqual(corner.alphaComponent, 0)
        let pixels = try XCTUnwrap(display.dataProvider?.data) as Data
        scene.isLaptop = true
        scene.hasNotch = true
        XCTAssertEqual(pixels, try XCTUnwrap(renderScreen().dataProvider?.data) as Data)
        scene.gap = 0
        XCTAssertNotEqual(pixels, try XCTUnwrap(renderScreen().dataProvider?.data) as Data)
    }

    func testScreenShowsTheSelectedArtwork() throws {
        var scene = monitor
        scene.windows = .single(.fullScreen, columnSpan: 1)
        scene.workingFrame = CGRect(origin: .zero, size: scene.displaySize)
        scene.border.enabled = false
        func pixels(_ artwork: SettingsDisplayPicture.Artwork) throws -> Data {
            let picture = SettingsDisplayPicture(
                scene: scene, width: screenSize.width, shape: .screen(height: screenSize.height, artwork: artwork)
            )
            return try XCTUnwrap(ImageRenderer(content: picture).cgImage?.dataProvider?.data) as Data
        }
        let reading = try pixels(.reader)
        let editor = try pixels(.editor)
        let landscape = try pixels(.landscape)
        XCTAssertNotEqual(reading, editor)
        XCTAssertNotEqual(landscape, reading)
        XCTAssertNotEqual(landscape, editor)
    }

    func testScreenArtworkInBothAppearances() throws {
        var left = monitor
        let half = SingleWindowFit(mode: .widthPercent, widthPercent: 50)
        left.windows = .single(half, columnSpan: 0.5)
        var right = monitor
        right.windows = .single(.fullScreen, columnSpan: 1)
        let screenMargin: CGFloat = 80
        right.workingFrame = right.workingFrame.insetBy(dx: screenMargin, dy: screenMargin)
        left.workingFrame = right.workingFrame
        let height = screenSize.height
        let width = screenSize.width
        let screens = HStack {
            SettingsDisplayPicture(scene: left, width: width, shape: .screen(height: height))
            SettingsDisplayPicture(scene: right, width: width, shape: .screen(height: height, artwork: .reader))
        }
        let margins = SettingsDisplayPicture(
            scene: right, width: width, shape: .screen(height: height, artwork: .landscape)
        )
        for scheme in [ColorScheme.light, .dark] {
            let tile = screens.padding().background(Color(white: scheme == .dark ? 0.18 : 0.94))
            try render(tile, name: "screen", scheme: scheme)
            try render(margins, name: "margins", scheme: scheme, size: screenSize)
        }
    }

    func testPicturesInBothAppearances() throws {
        var laptop = monitor
        laptop.displaySize = CGSize(width: 1512, height: 982)
        laptop.menuBarHeight = 38
        laptop.workingFrame = CGRect(origin: .zero, size: laptop.displaySize)
            .divided(atDistance: laptop.menuBarHeight, from: .minYEdge).remainder
            .insetBy(dx: laptop.gap, dy: laptop.gap)
        laptop.isLaptop = true
        laptop.hasNotch = true
        laptop.windows = .single(.init(mode: .widthPercent, widthPercent: 50), columnSpan: 0.5)
        for scheme in [ColorScheme.light, .dark] {
            let displays = HStack(alignment: .bottom) {
                SettingsDisplayPicture(scene: monitor, width: monitorWidth)
                SettingsDisplayPicture(scene: laptop, width: monitorWidth * 2 / 3)
            }
            let tile = displays.padding().background(Color(white: scheme == .dark ? 0.18 : 0.94))
            try render(tile, name: "display", scheme: scheme)
            var border = monitor.border
            border.gradient = BorderGradient(
                enabled: true,
                start: SettingsColor(red: 1, green: 0.74, blue: 0.38, alpha: 1),
                end: SettingsColor(red: 1, green: 0.32, blue: 0.56, alpha: 1), direction: .topLeftToBottomRight
            )
            try render(SettingsBorderPicture(border: border), name: "border", scheme: scheme, size: borderSize)
            try render(
                SettingsMovementPicture(feel: .lively, isEnabled: true),
                name: "movement",
                scheme: scheme,
                size: movementSize
            )
        }
    }

    func testChangingTheGapReleasesThePreviousRaster() throws {
        var scene = monitor
        let renderer = ImageRenderer(content: SettingsDisplayPicture(scene: scene, width: monitorWidth))
        renderer.scale = retinaScale
        weak var previous: CGImage?
        let sampleCount = 60
        let maximumGap = scene.gap
        func drawSamples() throws {
            for sample in 0 ..< sampleCount {
                scene.gap = maximumGap * CGFloat(sample) / CGFloat(sampleCount - 1)
                try autoreleasepool {
                    renderer.content = SettingsDisplayPicture(scene: scene, width: monitorWidth)
                    let image = try XCTUnwrap(renderer.cgImage)
                    XCTAssertNotNil(image.dataProvider?.data)
                    XCTAssertNil(previous)
                    previous = image
                }
            }
        }
        try drawSamples()
        if ProcessInfo.processInfo.environment["OMNIWM_SETTINGS_PICTURE_DIR"] != nil {
            var before = malloc_statistics_t()
            var after = malloc_statistics_t()
            var repeated = malloc_statistics_t()
            malloc_zone_statistics(nil, &before)
            try drawSamples()
            malloc_zone_statistics(nil, &after)
            try drawSamples()
            malloc_zone_statistics(nil, &repeated)
            print(
                "Live heap across two runs of \(sampleCount) gap changes in bytes,",
                before.size_in_use, "→", after.size_in_use, "→", repeated.size_in_use
            )
        }
    }

    private func render(_ view: some View, name: String, scheme: ColorScheme, size: CGSize? = nil) throws {
        let content = view.frame(width: size?.width, height: size?.height).environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: content)
        renderer.scale = retinaScale
        let image = try XCTUnwrap(renderer.cgImage)
        if let size {
            XCTAssertEqual(image.width, Int(size.width * retinaScale))
            XCTAssertEqual(image.height, Int(size.height * retinaScale))
        }
        let bitmap = NSBitmapImageRep(cgImage: image)
        let center = try XCTUnwrap(bitmap.colorAt(x: image.width / 2, y: image.height / 2))
        XCTAssertGreaterThan(center.alphaComponent, 0)
        guard let directory = ProcessInfo.processInfo.environment["OMNIWM_SETTINGS_PICTURE_DIR"] else { return }
        let filename = "\(name)-\(scheme == .dark ? "dark" : "light").png"
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(filePath: directory).appending(path: filename))
    }
}
