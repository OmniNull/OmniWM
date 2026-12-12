// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

final class ShellModularStatusItemsTests: XCTestCase {
    func testSlotIDParsesBaseAndInstanceAndEnforcesByteBudget() {
        XCTAssertEqual(ShellSlotID.base("clock"), "clock")
        XCTAssertNil(ShellSlotID.instance("clock"))
        XCTAssertTrue(ShellSlotID.isValid("clock"))

        XCTAssertEqual(ShellSlotID.base("status-item@vorssaint"), "status-item")
        XCTAssertEqual(ShellSlotID.instance("status-item@vorssaint"), "vorssaint")
        XCTAssertTrue(ShellSlotID.isValid("status-item@com.vorssaint.utils-1"))

        XCTAssertFalse(ShellSlotID.isValid("status-item@"))
        XCTAssertFalse(ShellSlotID.isValid("@vorssaint"))
        XCTAssertFalse(ShellSlotID.isValid("status-item@a/b"))
        XCTAssertFalse(ShellSlotID.isValid("status-item@a:b"))

        let veryLongHint = String(repeating: "very.long.bundle.identifier.segment.", count: 4)
        let first = ShellSlotID.make(base: "status-item", hint: veryLongHint)
        XCTAssertLessThanOrEqual(first.utf8.count, ShellSlotID.maxUTF8Bytes)
        XCTAssertTrue(ShellSlotID.isValid(first))

        let second = ShellSlotID.make(base: "status-item", hint: veryLongHint, existing: [first])
        XCTAssertNotEqual(first, second)
        XCTAssertLessThanOrEqual(second.utf8.count, ShellSlotID.maxUTF8Bytes)
        XCTAssertTrue(ShellSlotID.isValid(second))
    }

    @MainActor
    func testConfiguredMultiInstanceSlotPersistsAndResetsSafelyWithDots() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let shellDir = tempRoot.appendingPathComponent("shell", isDirectory: true)
        _ = ShellDefaults.sync(into: shellDir)

        let coordinator = ShellConfigurationCoordinator(shellDirectory: shellDir)
        let slot = try await coordinator.addConfiguredSlot(
            base: "status-item",
            hint: "com.vorssaint.utils",
            options: [
                "bundleID": .string("com.vorssaint.utils"),
                "ordinal": .number(1),
                "display": .string("themed")
            ],
            to: .trailing
        )

        XCTAssertEqual(slot, "status-item@com.vorssaint.utils")
        let loaded = ShellConfig.resolve(shellDirectory: shellDir)
        XCTAssertTrue(loaded.trailing.contains(slot))
        XCTAssertNotNil(loaded.resolvedWidget(slot))

        let values = ShellWidgetSettingsModel.values(widget: slot, config: loaded)
        XCTAssertEqual(values["bundleID"], .string("com.vorssaint.utils"))
        XCTAssertEqual(values["ordinal"], .number(1))

        try await coordinator.resetWidgetOptions(widget: slot)
        let resetLoaded = ShellConfig.resolve(shellDirectory: shellDir)
        XCTAssertTrue(ShellWidgetSettingsModel.values(widget: slot, config: resetLoaded).isEmpty)
        XCTAssertTrue(resetLoaded.trailing.contains(slot))
    }

    func testStatusItemTargetParsingSelectionAndShellRequest() {
        XCTAssertEqual(
            StatusItemBridgeController.parseTarget("com.vorssaint.utils#2"),
            .init(bundleID: "com.vorssaint.utils", ordinal: 2, identifier: nil)
        )
        XCTAssertEqual(
            StatusItemBridgeController.parseTarget("com.vorssaint.utils~cpu"),
            .init(bundleID: "com.vorssaint.utils", ordinal: 0, identifier: "cpu")
        )

        let items = [
            ResolvedMenuBarItem(
                key: MenuBarItemKey(bundleID: "com.vorssaint.utils", ordinal: 0),
                pid: 100,
                bounds: CGRect(x: 10, y: 0, width: 24, height: 24),
                semanticIdentity: .init(identifier: "main", title: nil, accessibilityDescription: nil, help: nil)
            ),
            ResolvedMenuBarItem(
                key: MenuBarItemKey(bundleID: "com.vorssaint.utils", ordinal: 1),
                pid: 100,
                bounds: CGRect(x: 40, y: 0, width: 48, height: 24),
                semanticIdentity: .init(identifier: "cpu", title: "18%", accessibilityDescription: nil, help: nil)
            )
        ]

        let byIdentifier = StatusItemBridgeController.selectItem(in: items, ordinal: 0, identifier: "cpu")
        XCTAssertEqual(byIdentifier?.key.ordinal, 1)

        let byOrdinal = StatusItemBridgeController.selectItem(in: items, ordinal: 1, identifier: nil)
        XCTAssertEqual(byOrdinal?.semanticIdentity?.title, "18%")

        let request = ShellRequest(words: ["status-item", "activate", "com.vorssaint.utils#1", "native", "1"])
        XCTAssertEqual(
            request,
            .statusItemActivate(target: "com.vorssaint.utils#1", mode: "native", reanchor: true)
        )
    }

    func testCanonicalItemsDeduplicatesCrossDisplayMenuBarCopiesAndPrefersClickedMonitor() {
        let externalCopy = ResolvedMenuBarItem(
            key: MenuBarItemKey(bundleID: "com.if.Amphetamine", ordinal: 1),
            pid: 90669,
            bounds: CGRect(x: 2012, y: 3.5, width: 33, height: 24)
        )
        let builtInCopy = ResolvedMenuBarItem(
            key: MenuBarItemKey(bundleID: "com.if.Amphetamine", ordinal: 0),
            pid: 90669,
            bounds: CGRect(x: 1500, y: 1444.5, width: 33, height: 24)
        )
        let canonicalDefault = StatusItemBridgeController.canonicalItems(from: [builtInCopy, externalCopy])
        XCTAssertEqual(canonicalDefault.count, 1)
        XCTAssertEqual(canonicalDefault.first?.logicalOrdinal, 0)
        XCTAssertEqual(canonicalDefault.first?.raw.bounds.minY, 3.5)

        let canonicalBuiltIn = StatusItemBridgeController.canonicalItems(
            from: [builtInCopy, externalCopy],
            preferredBandY: 1440
        )
        XCTAssertEqual(canonicalBuiltIn.count, 1)
        XCTAssertEqual(canonicalBuiltIn.first?.raw.bounds.minY, 1444.5)
        XCTAssertEqual(canonicalBuiltIn.first?.raw.key.ordinal, 0)
    }

    func testPopoverAnchorPlacesPopupInsideVisibleFrameAcrossBarEdges() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let popup = CGSize(width: 300, height: 400)

        let topBarSlot = CGRect(x: 1380, y: 868, width: 32, height: 28)
        let below = StatusItemPopoverAnchor.appKitFrame(
            popupSize: popup,
            anchorFrame: topBarSlot,
            visibleFrame: visible,
            edge: .below
        )
        XCTAssertLessThanOrEqual(below.maxX, visible.maxX - 8)
        XCTAssertEqual(below.maxY, topBarSlot.minY - StatusItemPopoverAnchor.gap, accuracy: 0.5)

        let bottomBarSlot = CGRect(x: 20, y: 4, width: 32, height: 28)
        let above = StatusItemPopoverAnchor.appKitFrame(
            popupSize: popup,
            anchorFrame: bottomBarSlot,
            visibleFrame: visible,
            edge: .above
        )
        XCTAssertGreaterThanOrEqual(above.minX, visible.minX + 8)
        XCTAssertEqual(above.minY, bottomBarSlot.maxY + StatusItemPopoverAnchor.gap, accuracy: 0.5)
    }

    func testPluginDiscoveryFindsUserPluginsAndAppBundledWidgets() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let configDir = tempRoot.appendingPathComponent("omniwm", isDirectory: true)
        let shellDir = configDir.appendingPathComponent("shell", isDirectory: true)
        let userPluginWidget = configDir
            .appendingPathComponent("plugins/custom-pack/widgets/custom-meter", isDirectory: true)
        let appsDir = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let appWidget = appsDir
            .appendingPathComponent("Vorssaint.app/Contents/Resources/OmniShell/widgets/vorssaint", isDirectory: true)

        try FileManager.default.createDirectory(at: shellDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: userPluginWidget, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appWidget, withIntermediateDirectories: true)
        try Data("function render() return ui.row{} end\n".utf8)
            .write(to: userPluginWidget.appendingPathComponent("init.luau"))
        try Data("function render() return ui.row{} end\n".utf8)
            .write(to: appWidget.appendingPathComponent("init.luau"))

        let layers = ShellPluginDiscovery.discover(
            shellDirectory: shellDir,
            applicationDirectories: [appsDir],
            runningBundleURLs: []
        )
        XCTAssertEqual(layers.map(\.name), ["custom-pack", "Vorssaint"])

        var config = ShellConfig()
        config.directories = [shellDir]
        config.pluginLayers = layers
        let layout = ShellBarLayout(config: config, shellDirectory: shellDir)
        XCTAssertEqual(layout.source(of: "vorssaint"), .plugin("Vorssaint"))
        XCTAssertEqual(layout.source(of: "custom-meter"), .plugin("custom-pack"))
    }

    @MainActor
    func testLiveStatusItemBridgeAndBarRenderForRunningApps() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let shellDir = tempRoot.appendingPathComponent("shell", isDirectory: true)
        _ = ShellDefaults.sync(into: shellDir)

        let bridge = StatusItemBridgeController()
        let discovered = await bridge.discoverRunningItems()
        let byBundle = Dictionary(grouping: discovered, by: \.key.bundleID)
        for (bundle, items) in byBundle {
            let ordinals = items.map(\.key.ordinal)
            XCTAssertEqual(ordinals, Array(0 ..< items.count), "Duplicate ordinals for \(bundle)")
        }

        let coordinator = ShellConfigurationCoordinator(shellDirectory: shellDir)
        let sampleBundles = ["com.vorssaint.utils", "app.omlx", "com.if.Amphetamine"]
        var addedSlots: [String] = []
        for bundle in sampleBundles {
            let slot = try await coordinator.addConfiguredSlot(
                base: "status-item",
                hint: bundle,
                options: [
                    "bundleID": .string(bundle),
                    "ordinal": .number(0),
                    "display": .string("themed")
                ],
                to: .trailing
            )
            addedSlots.append(slot)
        }
        XCTAssertEqual(addedSlots.count, 3)

        let config = ShellConfig.resolve(shellDirectory: shellDir)
        let style = ShellSettingsPreview.style(settings: WorkspaceBarSettings(), config: config)
        let previewImage = try await ShellSettingsPreview.render(
            .init(
                config: config,
                surface: .bar,
                style: style,
                scale: 2.0,
                dark: true,
                fullWidth: true,
                sourceGeneration: 1
            )
        )
        XCTAssertGreaterThan(previewImage.width, 0)
        XCTAssertGreaterThan(previewImage.height, 0)

        for bundle in sampleBundles where byBundle[bundle] != nil {
            let resolved = await bridge.resolvedItem(matching: "\(bundle)#0")
            XCTAssertNotNil(resolved, "Expected live resolved status item for running \(bundle)")
        }
        bridge.stop()
    }

    @MainActor
    func testLiveMirrorCaptureAndVorssaintPluginRenderEndToEnd() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let configDir = tempRoot.appendingPathComponent("omniwm", isDirectory: true)
        let shellDir = configDir.appendingPathComponent("shell", isDirectory: true)
        _ = ShellDefaults.sync(into: shellDir)

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let vorssaintPluginSource = repoRoot.appendingPathComponent("omniwm-plugins/vorssaint", isDirectory: true)
        if FileManager.default.fileExists(atPath: vorssaintPluginSource.path) {
            let pluginsDest = configDir.appendingPathComponent("plugins/vorssaint", isDirectory: true)
            try FileManager.default.createDirectory(
                at: pluginsDest.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try FileManager.default.copyItem(at: vorssaintPluginSource, to: pluginsDest)
        }

        let coordinator = ShellConfigurationCoordinator(shellDirectory: shellDir)
        let liveBundles = ["com.vorssaint.utils", "app.omlx", "com.if.Amphetamine"]
        for bundle in liveBundles {
            _ = try await coordinator.addConfiguredSlot(
                base: "status-item",
                hint: bundle,
                options: [
                    "bundleID": .string(bundle),
                    "ordinal": .number(0),
                    "display": .string("mirror")
                ],
                to: .trailing
            )
        }
        if FileManager.default.fileExists(atPath: vorssaintPluginSource.path) {
            try await coordinator.editBar { layout in
                layout.add("vorssaint", to: .leading)
            }
        }

        let config = ShellConfig.resolve(shellDirectory: shellDir)
        var published: [BridgedStatusItemGraphic] = []
        let bridge = StatusItemBridgeController()
        bridge.onPublish = { graphics in published = graphics }
        bridge.updateTargets(from: config)
        bridge.setDemand(true)
        try await Task.sleep(for: .milliseconds(900))
        bridge.stop()

        let discovered = await bridge.discoverRunningItems()
        let runningFound = Set(discovered.map(\.key.bundleID)).intersection(liveBundles)
        for bundle in liveBundles
            where NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == bundle })
        {
            XCTAssertTrue(runningFound.contains(bundle), "Expected discoverRunningItems() to find running \(bundle)")
        }
        for bundle in runningFound {
            let entry = published.first { $0.snapshot.bundleID == bundle }
            XCTAssertNotNil(entry, "Missing published snapshot for \(bundle)")
            XCTAssertEqual(entry?.snapshot.running, true)
            if CGPreflightScreenCaptureAccess() {
                XCTAssertNotNil(entry?.mirror, "Expected ScreenCaptureKit mirror bitmap for \(bundle)")
            }
        }

        let style = ShellSettingsPreview.style(settings: WorkspaceBarSettings(), config: config)
        let barImage = try await ShellSettingsPreview.render(
            .init(
                config: config,
                surface: .bar,
                style: style,
                scale: 2.0,
                dark: true,
                fullWidth: true,
                sourceGeneration: 2
            )
        )
        XCTAssertGreaterThan(barImage.width, 0)
        print(
            "LIVE E2E VERIFIED -> runningFound=\(runningFound.sorted()) "
                + "published=\(published.map { "\($0.snapshot.appName):\($0.mirror != nil ? "mirrorOK" : "noMirror")" }) "
                + "barBitmap=\(barImage.width)x\(barImage.height)"
        )
    }
}
