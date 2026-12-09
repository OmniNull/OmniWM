// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class ShellStyleRemovalRootTests: XCTestCase {
    func testRemovingTheActiveStyleRetiresItsRootWithoutReadingTheMovedFile() async throws {
        let root = ShellStyleFixture.temporaryRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try FileManager.default.createDirectory(at: shell, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let style = "removal-probe"
        let island = "removal-root"
        let coordinator = ShellConfigurationCoordinator(shellDirectory: shell)
        try await coordinator.ensureLoaded()
        _ = try await coordinator.installStyle(Self.payload(style: style, island: island), replacing: false)
        _ = try await coordinator.selectProfile(style)

        let host = ShellWidgetHost(
            configDirectory: root, configurationCoordinator: coordinator,
            resources: ShellResources(motion: MotionPolicy(animationsEnabled: false)),
            resourceStore: ShellResourceStore(directory: root.appendingPathComponent("resources")),
            permissions: ShellNetworkPermissions(decisions: ShellPermissionDecisions()),
            world: { ShellWorldData() }, vars: { [:] }, bars: { [:] },
            onLayoutChange: {}, onCommand: { _, _ in }, onMenu: { _ in },
            onPreview: { _ in }, onDrag: { _ in }, onPopoutChange: {}, onTitleDemandChange: { _ in }
        )
        host.start()
        addTeardownBlock { await ShellWidgetHost.flushRetiredWork() }
        defer { host.stop() }
        host.observation?.cancel()
        host.observation = nil
        coordinator.onSave = { [weak host] in host?.applyConfig($0) }
        await waitForWidgetReport(of: host) { host.widgets[island]?.package != nil }
        let oldRoot = try XCTUnwrap(host.widgets[island])
        XCTAssertNil(oldRoot.lastFailure)
        let receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: shell.appendingPathComponent(style)))

        _ = try await coordinator.removeStyle(style, expected: receipt)

        XCTAssertEqual(host.config.profile, ShellDefaults.profile)
        XCTAssertNil(host.widgets[island])
        XCTAssertNil(oldRoot.lastFailure)
    }

    private static func payload(style: String, island: String) -> ShellStylePayload {
        func file(_ path: String, _ text: String) -> ShellStyleFile {
            .init(path: path, data: Data(text.utf8), executable: false)
        }
        return ShellStylePayload(name: style, source: "checkout:/removal-probe/styles", files: [
            file(ShellStyleManifest.fileName, """
            return { format = \(ShellStyleManifest.format), api = \(ShellStyleManifest.api), name = "\(style)",
                     version = "1.0.0", title = "Removal probe", summary = "Removes the active style" }
            """),
            file(
                "shell.luau",
                "return { leading = {}, center = {}, trailing = {}, island = { root = \"\(island)\" } }"
            ),
            file("widgets/\(island)/init.luau", "function render() return ui.box{} end")
        ])
    }
}
