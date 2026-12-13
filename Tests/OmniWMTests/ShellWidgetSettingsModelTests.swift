// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class ShellWidgetSettingsModelTests: XCTestCase {
    func testChoiceTitlesUseEnglishNamesAndKeepFallbacks() {
        let choices = [
            ("icon_and_text", "Icon and Title"),
            ("icon_only", "Icon Only"),
            ("text_only", "Title Only"),
            ("meters", "Meters"),
            ("gauge", "Gauges"),
            ("graph", "Graphs"),
            ("beside", "Beside Icon"),
            ("inside", "Inside Icon"),
            ("off", "Off"),
            ("pills", "Pills"),
            ("underline", "Underline"),
            ("dots", "Dots"),
            ("numbers", "Numbers"),
            ("minimal", "Minimal"),
            ("solid", "Solid"),
            ("translucent", "Translucent"),
            ("up", "Up"),
            ("down", "Down"),
            ("left", "Left"),
            ("right", "Right"),
            ("both", "Both"),
            ("pointer", "Pointer"),
            ("scroll", "Scroll"),
            ("overview", "Overview"),
            ("audio", "Audio"),
            ("media", "Media"),
            ("calendar", "Calendar"),
            ("weather", "Weather"),
            ("system", "System"),
            ("commands", "Commands"),
            ("windows", "Windows"),
            ("menu", "Menu"),
            ("clipboard", "Clipboard"),
            ("applications", "Applications"),
            ("files", "Files")
        ]
        for (value, english) in choices {
            XCTAssertEqual(ShellWidgetSettingsModel.title(value), english, value)
        }
        for (value, title) in [
            ("png", "Png"), ("jpeg", "Jpeg"), ("tiff", "Tiff"),
            ("my_custom-choice", "MY Custom Choice"), ("Custom %@ threshold 75%", "Custom %@ threshold 75%")
        ] {
            XCTAssertEqual(ShellWidgetSettingsModel.title(value), title, value)
        }
    }

    func testWidgetSettingsDecodeWithoutDiscardingStructuredWorldClockLocations() throws {
        let values = ShellServiceValue.object([
            "bar": .number(2),
            "zones": .array([
                .object(["label": .text("Toronto"), "zone": .text("America/Toronto")]),
                .object(["label": .text("Tokyo"), "zone": .text("Asia/Tokyo")])
            ])
        ])
        var writer = ShellValueWriter()
        values.write(to: &writer)
        var config = ShellConfig()
        config.widgetSettings["world-clock"] = writer.bytes
        XCTAssertEqual(ShellWidgetSettingsModel.values(widget: "world-clock", config: config)["bar"], .number(2))
        let clocks = ShellWidgetSettingsModel.clocks(config: config)
        XCTAssertEqual(clocks.map(\.label), ["Toronto", "Tokyo"])
        XCTAssertEqual(clocks.map(\.zone), ["America/Toronto", "Asia/Tokyo"])
        XCTAssertTrue(ShellWidgetSettingsModel.validClocks(clocks))
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(clocks)) as? [[String: String]]
        XCTAssertEqual(
            encoded,
            [["label": "Toronto", "zone": "America/Toronto"], ["label": "Tokyo", "zone": "Asia/Tokyo"]]
        )
    }

    func testWorldClockValidationRejectsEmptyOrInvalidZones() {
        XCTAssertFalse(ShellWidgetSettingsModel.validClocks([]))
        XCTAssertFalse(ShellWidgetSettingsModel.validClocks([.init(label: "", zone: "Europe/London")]))
        XCTAssertFalse(ShellWidgetSettingsModel.validClocks([.init(label: "Invalid", zone: "Mars/Olympus")]))
    }

    func testChangingComponentRegionPreservesOtherConfiguredRegionsAndDropsRemovedIDs() {
        let components = [
            ShellComponentInstance(id: "music", widget: "media"),
            ShellComponentInstance(id: "power", widget: "battery")
        ]
        let values: [String: ShellComponentValue] = ["regions": .strings([
            "music:side",
            "power:main",
            "removed:expanded"
        ])]
        XCTAssertEqual(
            ShellWidgetSettingsModel.regions(
                id: "music",
                placement: "expanded",
                components: components,
                values: values
            ),
            .strings(["music:expanded", "power:main"])
        )
        XCTAssertEqual(
            ShellWidgetSettingsModel.regions(id: "music", placement: "auto", components: components, values: values),
            .strings(["power:main"])
        )
    }

    func testColorEditorParsesBothAcceptedRGBAFormatsAndRejectsMalformedValues() {
        XCTAssertEqual(ShellWidgetSettingsModel.rgba("#ff8000"), SIMD4(1, 128.0 / 255, 0, 1))
        XCTAssertEqual(ShellWidgetSettingsModel.rgba("#00000022")?.w, 34.0 / 255)
        XCTAssertNil(ShellWidgetSettingsModel.rgba("black"))
        XCTAssertNil(ShellWidgetSettingsModel.rgba("#12345g"))
    }

    func testBundledOptionMetadataKeepsStyleSpecificDefaultsAndSupportedCapabilities() throws {
        let defaults = try XCTUnwrap(ShellDefaults.bundled)
        let styles = ShellStyleFixture.directory
        let clock = try XCTUnwrap(ShellRootSettings.load("clock", directories: [defaults]))
        XCTAssertEqual(clock.options["date"]?.defaultValue, .bool(true))
        XCTAssertEqual(clock.options["icon"]?.defaultValue, .bool(false))
        let shell = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: shell) }
        XCTAssertEqual(try ShellStyleFixture.prepare(into: shell), [])
        XCTAssertTrue(try ShellProfiles.select("celestial", in: shell))
        var problems: [String] = []
        let config = try XCTUnwrap(ShellConfig.load(shellDirectory: shell, problems: &problems))
        XCTAssertTrue(problems.isEmpty, problems.joined(separator: "\n"))
        let celestial = try ShellServiceValue.decode(XCTUnwrap(config.widgetSettings["clock"])).fields
        XCTAssertEqual(celestial?["date"]?.boolean, false)
        XCTAssertEqual(celestial?["icon"]?.boolean, true)
        let title = try XCTUnwrap(ShellRootSettings.load("active-window", directories: [defaults]))
        XCTAssertEqual(title.options["display"]?.defaultValue, .string("icon_and_text"))
        XCTAssertEqual(title.options["maxWidth"]?.defaultValue, .number(260))
        let celestialTitle = try ShellServiceValue.decode(XCTUnwrap(config.widgetSettings["active-window"])).fields
        XCTAssertEqual(celestialTitle?["maxWidth"]?.number, 320)
        let controlCenter = try XCTUnwrap(ShellRootSettings.load("control-center", directories: [defaults]))
        XCTAssertEqual(controlCenter.options["tab"]?.defaultValue, .string("overview"))
        XCTAssertEqual(
            controlCenter.options["tab"]?.choices,
            ["overview", "audio", "displays", "media", "calendar", "weather", "system"]
        )
        let launcher = try XCTUnwrap(ShellRootSettings.load("launcher", directories: [defaults]))
        XCTAssertNil(launcher.options["mode"]?.defaultValue)
        XCTAssertEqual(Set(launcher.options["mode"]?.choices ?? []), Set(CommandPaletteMode.allCases.map(\.rawValue)))
        let status = try XCTUnwrap(ShellRootSettings.load(
            "status", directories: [styles.appendingPathComponent("celestial")]
        ))
        XCTAssertEqual(status.options["network"]?.defaultValue, .bool(true))
        XCTAssertThrowsError(try ShellComponentCatalog.parseOptions(
            .record(["network": .record(["type": .string("boolean")])]), place: "component"
        ))
    }

    func testEveryBundledBarOptionSchemaHasValidDefaults() throws {
        let roots = [try XCTUnwrap(ShellDefaults.bundled)]
            + (try ShellStyleFixture.names().map { try ShellStyleFixture.source($0) })
        let declared = roots.flatMap { root in
            ShellConfig.widgetFolders(in: root).filter {
                FileManager.default.fileExists(atPath: $0.appendingPathComponent("init.luau").path)
                    && FileManager.default.fileExists(atPath: $0.appendingPathComponent("settings.luau").path)
            }
        }
        var checked: [URL] = []
        for root in roots {
            for folder in ShellConfig.widgetFolders(in: root) {
                guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("init.luau").path),
                      let schema = try ShellRootSettings.load(folder.lastPathComponent, directories: [root])
                else { continue }
                for option in schema.options.values {
                    if let value = option.defaultValue { XCTAssertTrue(
                        option.accepts(value),
                        "\(root.lastPathComponent)/\(schema.widget)"
                    ) }
                }
                checked.append(folder)
            }
        }
        XCTAssertFalse(declared.isEmpty)
        XCTAssertEqual(Set(checked), Set(declared))
    }
}
