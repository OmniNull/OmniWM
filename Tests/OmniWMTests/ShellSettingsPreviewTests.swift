// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreBluetooth
import EventKit
import ImageIO
@testable import OmniWM
import OmniWMShellCore
import UniformTypeIdentifiers
import XCTest

@MainActor
final class ShellSettingsPreviewTests: XCTestCase {
    func testBarAndIslandSamplesUseThePreviewScale() throws {
        for scale in [1.0, 2.0] {
            let values = ShellSettingsPreviewSamples.values(
                style: .init(), islandSize: CGSize(width: 300, height: 40), dark: false, scale: scale
            )
            for key in ["bar", "island"] {
                let bytes = try XCTUnwrap(values[key])
                guard case let .object(fields) = try ShellServiceValue.decode(bytes) else {
                    return XCTFail("Expected a preview object for \(key)")
                }
                XCTAssertEqual(fields["scale"]?.number, scale, key)
            }
        }
    }

    func testSamplePercentagesUseTheLiveDataContract() throws {
        let values = ShellSettingsPreviewSamples.values(style: .init(), islandSize: nil, dark: false, scale: 2)
        for (key, expected) in ["cpu": 18.0, "memory": 42, "gpu": 12, "disk": 34, "battery": 76, "volume": 45] {
            let bytes = try XCTUnwrap(values[key])
            XCTAssertEqual(try ShellServiceValue.decode(bytes).number, expected, key)
        }
        let timestamp = try ShellServiceValue.decode(XCTUnwrap(values["seconds"]))
        XCTAssertEqual(
            timestamp.number.map { Date(timeIntervalSince1970: $0) },
            ISO8601DateFormatter().date(from: "2026-10-13T20:42:00Z")
        )
    }

    func testCalendarAndBluetoothPreviewsAskForNoPermission() async throws {
        let samples = ShellSettingsPreviewSamples.values(style: .init(), islandSize: nil, dark: false, scale: 1)
        let undecided = ShellCalendar(access: CalendarReader.name(of: .notDetermined))
        let denied = ShellCalendar(access: CalendarReader.name(of: .denied))
        let refused = ShellBluetooth(access: ShellBluetooth.access(.denied))
        let prompts: [(widget: String, command: String, withoutAccess: (inout ShellValueWriter) -> Void)] = [
            ("calendar", "calendar authorize", undecided.write),
            ("calendar", "calendar settings", denied.write),
            ("bluetooth", "bluetooth authorize", refused.write)
        ]
        for prompt in prompts {
            var writer = ShellValueWriter()
            prompt.withoutAccess(&writer)
            let asking = try await strings(
                ofPopout: prompt.widget, values: samples.merging([prompt.widget: writer.bytes]) { $1 }
            )
            XCTAssertTrue(asking.contains(prompt.command), prompt.command)
            let shown = try await strings(ofPopout: prompt.widget, values: samples)
            XCTAssertFalse(shown.contains(prompt.command), prompt.command)
        }
    }

    func testAppearanceIsWhatAWidgetGetsLive() async throws {
        for (dark, name) in [(false, NSAppearance.Name.aqua), (true, .darkAqua)] {
            let live = try ShellAppearance.of(XCTUnwrap(NSAppearance(named: name)))
            var writer = ShellValueWriter()
            live.write(into: &writer)
            let samples = ShellSettingsPreviewSamples.values(style: .init(), islandSize: nil, dark: dark, scale: 1)
            XCTAssertEqual(samples["appearance"], writer.bytes)
        }
    }

    func testAFixedIslandGetsTheUsableAreaBelowTheMenuBar() throws {
        let size = CGSize(width: 300, height: 40)
        let samples = ShellSettingsPreviewSamples.values(style: .init(), islandSize: size, dark: false, scale: 2)
        let island = try XCTUnwrap(ShellServiceValue.decode(XCTUnwrap(samples["island"])).fields)
        let menuBar = try XCTUnwrap(island["menuBar"]?.number)
        XCTAssertEqual(island["usableRect"], .object([
            "x": .number(0), "y": .number(menuBar), "w": .number(size.width), "h": .number(size.height - menuBar)
        ]))
    }

    func testAllInstalledStylesRenderTheirRealBarSourcesWithoutChangingConfiguration() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try Data(contentsOf: directory.appendingPathComponent("shell.luau"))
        let settings = WorkspaceBarSettings()
        for profile in ShellProfiles.names(in: directory) where profile != "vitreus" {
            let config = try config(profile, in: directory)
            XCTAssertTrue(config.leading.contains("apple-menu"), profile)
            XCTAssertTrue(config.leading.contains("app-menu"), profile)
            let request = ShellSettingsPreview.Request(
                config: config, surface: .bar, style: ShellSettingsPreview.style(settings: settings, config: config),
                scale: 2, dark: false, fullWidth: config.barOverride?.settings.fullWidth ?? settings.fullWidth,
                sourceGeneration: 0
            )
            let image = try await ShellSettingsPreview.render(request)
            try inspect(image, name: "settings-\(profile)-bar")
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("shell.luau")), original)
        }
    }

    func testSymlinkedShellRendersAllInstalledStylePreviews() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let link = directory.appendingPathExtension("symlink")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory.deletingLastPathComponent())
        defer { try? FileManager.default.removeItem(at: link) }
        let linkedDirectory = link.appendingPathComponent(directory.lastPathComponent, isDirectory: true)
        let settings = WorkspaceBarSettings()
        let profiles = ShellProfiles.names(in: directory)
        XCTAssertEqual(ShellProfiles.names(in: linkedDirectory), profiles)
        for profile in profiles where profile != "vitreus" {
            let config = try config(profile, in: linkedDirectory)
            let request = ShellSettingsPreview.Request(
                config: config, surface: .bar, style: ShellSettingsPreview.style(settings: settings, config: config),
                scale: 2, dark: false, fullWidth: config.barOverride?.settings.fullWidth ?? settings.fullWidth,
                sourceGeneration: 0
            )
            let image = try await ShellSettingsPreview.render(request)
            try inspect(image, name: "settings-\(profile)-symlink-bar")
        }
    }

    func testIslandCompactAndExpandedSamplesRenderAtBothScalesAndAppearances() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        for profile in ["default", "lake"] {
            let config = try config(profile, in: directory)
            XCTAssertEqual(config.island?.root, profile == "default" ? "focus-ribbon" : "lake")
            if profile == "lake" {
                let island = try XCTUnwrap(config.island)
                XCTAssertEqual(island.components.count, 6)
                let input = ShellWidgetSourceLoader.Input(
                    name: island.root, shellDirectory: directory, sourceURL: try XCTUnwrap(config.widget(island.root)),
                    directories: config.directories, profile: config.profile, components: island.components
                )
                for expanded in [false, true] {
                    let trees = try await ShellSettingsPreviewRenderer.shared.render(
                        inputs: [input], values: ShellSettingsPreviewSamples.values(
                            style: .init(), islandSize: island.size, dark: false, scale: 1
                        ), settings: config.widgetSettings, expanded: expanded
                    )
                    let tree = try XCTUnwrap(trees.first)
                    let text = ShellTextStore()
                    text.ingest(tree.strings, count: tree.stringCount)
                    XCTAssertFalse(text.strings.contains("Customize island"))
                    if expanded { XCTAssertTrue(text.strings.contains("Golden Hour")) }
                }
            }
            for scale: CGFloat in [1, 2] {
                for dark in [false, true] {
                    for expanded in [false, true] {
                        let request = ShellSettingsPreview.Request(
                            config: config, surface: .island(expanded: expanded), style: .init(),
                            scale: scale, dark: dark, fullWidth: false, sourceGeneration: 0
                        )
                        let image = try await ShellSettingsPreview.render(request)
                        let island = try XCTUnwrap(config.island)
                        XCTAssertEqual(image.width, Int(ceil(island.width * scale)))
                        XCTAssertEqual(image.height, Int(ceil(island.height * scale)))
                        try inspect(
                            image,
                            name: "settings-\(profile)-\(expanded ? "expanded" : "compact")-\(dark ? "dark" : "light")-\(Int(scale))x"
                        )
                    }
                }
            }
        }
    }

    func testBarOrientationAndBackingScaleAreExplicitPreviewInputs() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = try config("default", in: directory)
        for vertical in [false, true] {
            for scale: CGFloat in [1, 2] {
                var style = ShellSettingsPreview.style(settings: WorkspaceBarSettings(), config: config)
                style.vertical = vertical
                style.position = vertical ? "left" : "belowMenuBar"
                style.height = 40
                let request = ShellSettingsPreview.Request(
                    config: config, surface: .bar, style: style, scale: scale, dark: true, fullWidth: true,
                    sourceGeneration: 0
                )
                let image = try await ShellSettingsPreview.render(request)
                XCTAssertEqual(vertical ? image.width : image.height, Int(style.height * scale))
                XCTAssertGreaterThan(vertical ? image.height : image.width, 800 * Int(scale))
                try inspect(image, name: "settings-default-\(vertical ? "vertical" : "horizontal")-\(Int(scale))x")
            }
        }
    }

    func testDisplaySizedIslandPreviewUsesRepresentativeSafeGeometry() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        var config = try config("lake", in: directory)
        config.island?.sizing = .display
        let island = try XCTUnwrap(config.island)
        let request = ShellSettingsPreview.Request(
            config: config, surface: .island(expanded: true), style: .init(),
            scale: 1, dark: true, fullWidth: true, sourceGeneration: 0
        )
        let sample = ShellSettingsPreview.islandData(for: request, config: island)
        XCTAssertEqual(sample.size, CGSize(width: 1440, height: 900))
        XCTAssertEqual(sample.usableRect, CGRect(x: 0, y: 32, width: 1440, height: 868))
        let values = ShellSettingsPreviewSamples.values(
            style: .init(),
            islandSize: sample.size,
            dark: true,
            scale: 1,
            surface: sample
        )
        let exported = try ShellServiceValue.decode(XCTUnwrap(values["island"]))
        XCTAssertEqual(exported.fields?["usableRect"]?.fields?["y"]?.number, 32)
        let image = try await ShellSettingsPreview.render(request)
        XCTAssertEqual(image.width, 1440)
        XCTAssertEqual(image.height, 900)
    }

    func testOversizedIslandRetainsNativeGeometryAndSelectionWithinBitmapBounds() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        var config = try config("default", in: directory)
        config.island?.width = 8192
        config.island?.height = 8192
        let island = try XCTUnwrap(config.island)
        let source = try XCTUnwrap(config.widget(island.root))
        let values = ShellSettingsPreviewSamples.values(style: .init(), islandSize: island.size, dark: true, scale: 2)
        let input = ShellWidgetSourceLoader.Input(
            name: island.root, shellDirectory: directory, sourceURL: source, directories: config.directories,
            profile: config.profile, components: island.components
        )
        let trees = try await ShellSettingsPreviewRenderer.shared.render(
            inputs: [input], values: values, settings: config.widgetSettings, expanded: true
        )
        let tree = try XCTUnwrap(trees.first)
        let text = ShellTextStore()
        text.ingest(tree.strings, count: tree.stringCount)
        let layout = ShellWidgetLayout()
        layout.setRootLimit(Size2(width: 8192, height: 8192))
        XCTAssertTrue(layout.apply(tree.wire, text: text))
        XCTAssertEqual(layout.size, island.size)
        XCTAssertTrue(text.strings.contains("Safari"))
        XCTAssertTrue(text.strings.contains("1 · 1/3"))
        XCTAssertTrue(text.strings.contains("A quiet afternoon"))
        let sampleIsland = try ShellServiceValue.decode(XCTUnwrap(values["island"]))
        XCTAssertEqual(sampleIsland.fields?["scale"]?.number, 2)
        let navigation = try XCTUnwrap(sampleIsland.fields?["navigation"]?.fields)
        let focused = try XCTUnwrap(navigation["windows"]?.values?.first?.fields)
        XCTAssertEqual(focused["title"]?.string, "A quiet afternoon")
        XCTAssertEqual(navigation["focused"], focused["id"])
        let request = ShellSettingsPreview.Request(
            config: config, surface: .island(expanded: true), style: .init(), scale: 2,
            dark: true, fullWidth: false, sourceGeneration: 0
        )
        let image = try await ShellSettingsPreview.render(request)
        XCTAssertLessThanOrEqual(image.width, ShellSettingsPreviewResolution.maximumDimension)
        XCTAssertLessThanOrEqual(image.height, ShellSettingsPreviewResolution.maximumDimension)
        XCTAssertLessThanOrEqual(image.width * image.height, ShellSettingsPreviewResolution.maximumPixels)
        XCTAssertEqual(image.width, 2048)
        XCTAssertEqual(image.height, 2048)
        try inspect(image, name: "settings-default-oversized-island")
    }

    func testSolidBlackBarRemainsOpaqueAtZeroBackgroundOpacity() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = try config("default", in: directory)
        var style = ShellSettingsPreview.style(settings: WorkspaceBarSettings(), config: config)
        style.solidBlack = true
        style.transparent = true
        style.opacity = 0
        let image = try await ShellSettingsPreview.render(.init(
            config: config, surface: .bar, style: style, scale: 1, dark: false, fullWidth: true, sourceGeneration: 0
        ))
        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertEqual(Array(bytes.prefix(4)), [0, 0, 0, 255])
    }

    func testTransparentDesktopThemePreviewDrawsOneGradientBehindTheWidgets() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let widget = directory.appendingPathComponent("widgets/contrast-sample")
        try FileManager.default.createDirectory(at: widget, withIntermediateDirectories: true)
        try """
        function render()
            return ui.row{ gap = 0,
                ui.box{ w = 20, h = 20, fill = "secondaryForeground" },
                ui.box{ w = 20, h = 20 } }
        end
        """.write(to: widget.appendingPathComponent("init.luau"), atomically: true, encoding: .utf8)
        var config = try config("default", in: directory).previewPalette(named: "everforest")
        XCTAssertEqual(config.themeName, "everforest")
        config.desktopThemeName = config.themeName
        config.leading = ["contrast-sample"]
        config.center = []
        config.trailing = []
        var style = ShellBarStyle()
        style.transparent = true
        style.solidBlack = false
        for dark in [false, true] {
            style.position = dark ? "bottom" : "overlappingMenuBar"
            let palette = ShellPalette(
                theme: config.theme, appearance: dark ? ShellPalette.darkAppearance : ShellPalette.lightAppearance,
                forTransparentBar: true
            )
            let expectedInk = ShellRGBA(palette.color(.clear, default: .secondaryForeground))
            for opacity in [0.0, 1.0] {
                style.opacity = opacity
                let image = try await ShellSettingsPreview.render(.init(
                    config: config, surface: .bar, style: style, scale: 1, dark: dark, fullWidth: false,
                    sourceGeneration: 0
                ))
                XCTAssertEqual(image.colorSpace?.name, CGColorSpace.sRGB)
                let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
                func pixel(_ x: Int, _ y: Int) -> ShellRGBA {
                    let offset = y * image.bytesPerRow + x * 4
                    let alpha = Double(bytes[offset + 3])
                    let divisor = max(1, alpha)
                    return ShellRGBA(
                        red: Double(bytes[offset]) / divisor, green: Double(bytes[offset + 1]) / divisor,
                        blue: Double(bytes[offset + 2]) / divisor, alpha: alpha / 255
                    )
                }
                let middle = image.height / 2
                let ink = pixel(14, middle)
                XCTAssertEqual(ink.luminance, expectedInk.luminance, accuracy: 0.01)
                XCTAssertEqual(ink.alpha, expectedInk.alpha, accuracy: 0.01)
                let insideWidget = pixel(34, middle)
                let gap = pixel(1, middle)
                // Quartz may dither adjacent pixels by one alpha level.
                XCTAssertEqual((insideWidget.alpha * 255).rounded(), (gap.alpha * 255).rounded(), accuracy: 1)
                XCTAssertEqual(insideWidget.luminance, gap.luminance, accuracy: 0.01)
                if opacity == 0 {
                    XCTAssertEqual(insideWidget.alpha, 0)
                } else {
                    XCTAssertGreaterThan(gap.alpha, 0)
                    let top = pixel(34, 1).alpha
                    let bottom = pixel(34, image.height - 2).alpha
                    XCTAssertGreaterThan(dark ? bottom : top, dark ? top : bottom)
                }
            }
        }
    }

    func testPreviewVMNeverDispatchesScriptRequestsOrExecutesServices() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = directory.appendingPathComponent("widgets/sample")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let entry = folder.appendingPathComponent("init.luau")
        try """
        local dispatched = false
        local function execute()
            dispatched = true
            omniwm.run("switch-workspace 2")
        end
        assert(omniwm.store.set("preview", true))
        assert(omniwm.after(0.01, execute))
        assert(omniwm.http({ url = "https://example.test/preview" }, execute))
        function trigger(ctx, event) if event.name ~= "reloaded" then execute() end end
        function render(ctx)
            return ui.text{ text = if dispatched then "Dispatched" else ctx.data.clock, onClick = execute }
        end
        """.write(to: entry, atomically: true, encoding: .utf8)
        let input = ShellWidgetSourceLoader.Input(
            name: "sample", shellDirectory: directory, sourceURL: entry, directories: [directory], profile: "default"
        )
        let trees = try await ShellSettingsPreviewRenderer.shared.render(
            inputs: [input], values: ShellSettingsPreviewSamples.values(
                style: .init(),
                islandSize: nil,
                dark: false,
                scale: 1
            ),
            settings: [:], expanded: nil
        )
        XCTAssertEqual(trees.count, 1)
        let tree = try XCTUnwrap(trees.first)
        let text = ShellTextStore()
        text.ingest(tree.strings, count: tree.stringCount)
        XCTAssertTrue(text.strings.contains("16:42"))
        XCTAssertFalse(text.strings.contains("Dispatched"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("store").path))
    }

    func testBundledMenuFallbacksRenderWithoutUsingUserLibraries() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = directory.appendingPathComponent("lib", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["menu-button", "keyboard-mode"] {
            try "error('broken user library')".write(
                to: library.appendingPathComponent("\(name).luau"), atomically: true, encoding: .utf8
            )
        }
        var config = ShellConfig()
        config.directories = [directory]
        config.leading = ["apple-menu", "app-menu", "omniwm"]
        let request = ShellSettingsPreview.Request(
            config: config, surface: .bar, style: .init(), scale: 1, dark: false, fullWidth: false, sourceGeneration: 0
        )
        let image = try await ShellSettingsPreview.render(request)
        try inspect(image, name: "settings-bundled-menu-fallbacks")
    }

    private func strings(ofPopout widget: String, values: [String: [UInt8]]) async throws -> [String] {
        let input = try XCTUnwrap(ShellSettingsPreview.input(widget, config: ShellConfig()))
        let trees = try await ShellSettingsPreviewRenderer.shared.render(
            inputs: [input], values: values, settings: [:], expanded: nil, popout: true
        )
        let tree = try XCTUnwrap(trees.first)
        let text = ShellTextStore()
        text.ingest(tree.strings, count: tree.stringCount)
        return text.strings
    }

    private func fixture() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = try ShellStyleFixture.prepare(into: directory)
        try "return { profile = \"default\" }\n".write(
            to: directory.appendingPathComponent("shell.luau"),
            atomically: true,
            encoding: .utf8
        )
        return directory
    }

    private func config(_ profile: String, in directory: URL) throws -> ShellConfig {
        var problems: [String] = []
        let config = try XCTUnwrap(ShellConfig.load(profile: profile, shellDirectory: directory, problems: &problems))
        XCTAssertTrue(problems.isEmpty, problems.joined(separator: "; "))
        return config
    }

    private func inspect(_ image: CGImage, name: String) throws {
        XCTAssertGreaterThan(image.width, 0)
        XCTAssertGreaterThan(image.height, 0)
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertTrue(data.enumerated().contains { $0.offset % 4 == 3 && $0.element > 0 }, name)
        guard let path = ProcessInfo.processInfo.environment["OMNIWM_SHELL_SNAPSHOTS"] else { return }
        let directory = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            directory.appendingPathComponent(name + ".png") as CFURL, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
