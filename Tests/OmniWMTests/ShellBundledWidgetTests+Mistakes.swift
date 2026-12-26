// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import OmniWMScriptHost
import XCTest

extension ShellBundledWidgetTests {
    private func widgets(in folder: URL) throws -> [String] {
        let widgets = folder.appendingPathComponent("widgets", isDirectory: true)
        guard FileManager.default.fileExists(atPath: widgets.path) else { return [] }
        return try ShellStyleFixture.names(in: widgets).filter {
            FileManager.default.fileExists(atPath: widgets.appendingPathComponent("\($0)/init.luau").path)
        }
    }

    private func configurations() throws -> [ShellConfig] {
        try ([ShellDefaults.profile] + ShellStyleFixture.names()).map { style in
            var problems: [String] = []
            let config = ShellConfig.load(profile: style, shellDirectory: Self.styleShell, problems: &problems)
            XCTAssertEqual(problems, [], style)
            return try XCTUnwrap(config, style)
        }
    }

    func testEveryShippedWidgetDrawsWithoutAMistakeInEveryStyle() throws {
        let builtIn = try widgets(in: ShellStyleFixture.defaults)
        XCTAssertFalse(builtIn.isEmpty)
        for config in try configurations() {
            let own = config.profile == ShellDefaults.profile
                ? [] : try widgets(in: ShellStyleFixture.source(config.profile))
            for widget in Set(builtIn + own).subtracting([config.island?.root].compactMap(\.self)).sorted() {
                for vertical in [false, true] {
                    let data = try fullData(vertical: vertical)
                    let named = Set(data.map(\.0))
                    let samples = ShellSettingsPreviewSamples.values(
                        style: ShellBarStyle(), islandSize: nil, dark: vertical, scale: 2
                    )
                    try renderStyle(
                        config.profile, widget: widget,
                        data: data + samples.filter { !named.contains($0.key) }.map { ($0, $1) }
                    )
                }
            }
        }
    }

    func testEveryShippedIslandDrawsWithoutAMistake() throws {
        for config in try configurations() {
            let island = try XCTUnwrap(config.island, config.profile)
            let widget = try ShellRenderedWidget(source: ShellWidgetSourceLoader.build(.init(
                name: island.root, shellDirectory: Self.styleShell, sourceURL: XCTUnwrap(config.widget(island.root)),
                directories: config.directories, profile: config.profile, components: island.components
            )))
            VitreusFixture.show(widget)
            guard omni_vm_global_function(widget.vm, "trigger") == OMNI_OK else { continue }
            VitreusFixture.trigger(widget.instance, "toggle", VitreusFixture.bar().monitorId)
            VitreusFixture.show(widget)
        }
    }

    func testTheExampleAppDrawsWithoutAMistake() throws {
        let definition = try XCTUnwrap(ShellAppDefinition.example)
        let source = try definition.source()
        let views = try XCTUnwrap(source.componentDescriptors.last).views
        XCTAssertFalse(views.isEmpty)
        let widget = try ShellRenderedWidget(source: source)
        widget.configure(ShellComponentCatalog.configurationBytes(
            instances: source.components, descriptors: source.componentDescriptors
        ))
        for view in views {
            for size in [definition.minimumContentSize, definition.contentSize] {
                XCTAssertEqual(omni_instance_set_window_offer(
                    widget.instance, view, view.utf8.count, size.width, size.height
                ), OMNI_OK)
                XCTAssertGreaterThan(widget.renderWindow().count, 1, view)
            }
        }
    }
}
