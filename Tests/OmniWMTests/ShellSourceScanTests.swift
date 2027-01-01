// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreServices
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ShellSourceScanTests: XCTestCase {
    @MainActor
    private final class Answers {
        var offered: [[String]] = []
        var settles = true
        var changes = 0
    }

    private var root: URL!
    private var shell: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        shell = root.appendingPathComponent("shell", isDirectory: true)
        try write("return { profiles = { default = { trailing = { \"test\" } } } }\n", to: "shell.luau")
        try write("return 12", to: "lib/size.luau")
        try write(
            "function render(ctx) return ui.box{ w = require(\"../lib/size\"), h = 10 } end",
            to: "widgets/test/init.luau"
        )
        try write("return { trailing = { \"second\" } }\n", to: "look/shell.luau")
        try write("function render(ctx) return ui.box{ w = 34, h = 10 } end", to: "look/widgets/second/init.luau")
    }

    override func tearDown() async throws {
        await ShellWidgetHost.flushRetiredWork()
        try? FileManager.default.removeItem(at: root)
    }

    func testOnlyFilesWrittenByOmniWMAreOfferedForSettling() async throws {
        let answers = Answers()
        var callback: ShellDirectoryObservation.Callback?
        let observation = ShellDirectoryObservation(createStream: { context, roots in
            callback = Unmanaged<ShellDirectoryObservation.Callback>.fromOpaque(context.info!).takeUnretainedValue()
            return ShellDirectoryObservation.makeStream(context: context, paths: roots)
        }, settlesOwnWrites: {
            answers.offered.append($0)
            return answers.settles
        }) { answers.changes += 1 }
        defer { observation.cancel() }
        observation.sync(paths: [shell], recursivePaths: [shell])
        let events = try XCTUnwrap(callback).onEvents
        let file = try SettingsFileAccess.canonicalURL(for: shell.appendingPathComponent("shell.luau")).path
        let isFile = UInt32(kFSEventStreamEventFlagItemIsFile)
        let own = isFile | UInt32(kFSEventStreamEventFlagOwnEvent)

        await events([file], [own]).value
        XCTAssertEqual(answers.offered, [[file]])
        XCTAssertEqual(answers.changes, 0)
        await events([file, file], [own, isFile]).value
        XCTAssertEqual(answers.offered.count, 1)
        XCTAssertEqual(answers.changes, 1)
        answers.settles = false
        await events([file], [own]).value
        XCTAssertEqual(answers.offered.count, 2)
        XCTAssertEqual(answers.changes, 2)
    }

    func testASavedConfigurationIsSettledUntilSomeoneElseChangesIt() async throws {
        let (host, _) = makeHost()
        let coordinator = host.configurationCoordinator
        coordinator.onSave = { [weak host] in host?.applyConfig($0, versions: coordinator.configVersions) }
        host.start()
        defer { host.stop() }
        host.observation?.cancel()
        host.observation = nil
        let file = try SettingsFileAccess.canonicalURL(for: shell.appendingPathComponent("shell.luau")).path
        let replaced = file + ".sb-replaced"
        let height = 41.0
        try await coordinator.set(height, key: "height")
        XCTAssertEqual(host.config.barOverride?.settings.height, height)
        XCTAssertTrue(host.settlesOwnWrites(at: [replaced, file]))
        XCTAssertFalse(host.settlesOwnWrites(at: [file, file + "/../lib/size.luau"]))

        try write("return { profiles = { default = { trailing = {} } } }\n", to: "shell.luau")
        XCTAssertFalse(host.settlesOwnWrites(at: [replaced, file]))
    }

    func testAScanOvertakenByANewConfigurationIsRepeated() async throws {
        let (host, changes) = makeHost()
        host.start()
        defer { host.stop() }
        host.observation?.cancel()
        host.observation = nil
        await changes.wait { host.slots(for: Self.bar.monitor).first?.size.width == 12 }

        let library = shell.appendingPathComponent("lib/size.luau")
        let source = try Data(contentsOf: library)
        try FileManager.default.removeItem(at: library)
        XCTAssertEqual(mkfifo(library.path, S_IRUSR | S_IWUSR), 0)
        host.scanSources()
        let reading = await Self.writerOnceRead(library)
        try FileManager.default.removeItem(at: library)
        try source.write(to: library)
        try write("return { profile = \"look\" }\n", to: "shell.luau")
        host.reloadConfig()
        XCTAssertNotNil(host.widgets["second"])
        try reading.write(contentsOf: source)
        try reading.close()
        await host.scanning.task?.value
        XCTAssertNil(host.scanning.task)
        XCTAssertEqual(host.config.profile, "look")
        XCTAssertNotNil(host.widgets["second"])
        await changes.wait { host.slots(for: Self.bar.monitor).map(\.id) == ["second"] }
    }

    func testASelectedStyleIsAppliedBeforeTheSaveCompletes() async throws {
        let (host, changes) = makeHost()
        let coordinator = host.configurationCoordinator
        var saved: [String] = []
        coordinator.onLoad = { [weak host] in await host?.adopt($0) }
        coordinator.onSave = { [weak host] in
            saved.append(host?.config.profile ?? "")
            host?.applyConfig($0, versions: coordinator.configVersions)
        }
        host.start()
        defer { host.stop() }
        host.observation?.cancel()
        host.observation = nil
        await changes.wait { host.slots(for: Self.bar.monitor).first?.size.width == 12 }

        let selected = try await coordinator.selectProfile("look")
        XCTAssertTrue(selected)
        XCTAssertEqual(saved, ["look"])
        XCTAssertEqual(host.config, coordinator.config)
        XCTAssertNotNil(host.widgets["second"])
    }

    func testASaveOvertakenByAnotherEditEndsWithTheNewerFile() async throws {
        let (host, _) = makeHost()
        let coordinator = host.configurationCoordinator
        let height = 41.0
        var overtaken = false
        coordinator.onLoad = { [unowned self, weak host] loaded in
            await host?.adopt(loaded)
            guard !overtaken else { return }
            overtaken = true
            try? write(
                "return { profiles = { default = { trailing = {}, workspaceBar = { height = \(height) } } } }\n",
                to: "shell.luau"
            )
            host?.reloadConfig()
        }
        coordinator.onSave = { [weak host] in host?.applyConfig($0, versions: coordinator.configVersions) }
        host.start()
        defer { host.stop() }
        host.observation?.cancel()
        host.observation = nil

        _ = try await coordinator.selectProfile("look")
        XCTAssertTrue(overtaken)
        XCTAssertEqual(coordinator.config.barOverride?.settings.height, height)
        XCTAssertEqual(host.config, coordinator.config)
        XCTAssertNil(host.widgets["second"])
    }

    func testNetworkDeclarationsFollowTheComponentsTheyWereReadFor() async throws {
        let host = "api.example"
        try write("function render() return ui.box{} end", to: "widgets/island/init.luau")
        try write("return { views = { compact = function() return ui.box{} end } }", to: "widgets/part/component.luau")
        try write("return { title = \"Part\", views = { \"compact\" } }", to: "widgets/part/component.manifest.luau")
        func configure(enabled: Bool) throws {
            try write("""
            return { profiles = { default = { island = { root = "island", components = {
                { id = "part", widget = "part", enabled = \(enabled), capabilities = { network = { "\(host)" } } },
            } } } } }
            """, to: "shell.luau")
        }
        try configure(enabled: true)
        let coordinator = ShellConfigurationCoordinator(shellDirectory: shell)
        coordinator.onLoad = { [weak coordinator] in coordinator?.adopt($0.config) }
        try await coordinator.refresh()
        func overrides() -> Set<String> {
            coordinator.networkDeclarations.reduce(into: []) { $0.formUnion($1.overrideHosts) }
        }
        XCTAssertEqual(overrides(), [host])
        try configure(enabled: false)
        try await coordinator.refresh()
        XCTAssertEqual(overrides(), [])
    }

    private static let bar = ShellBarKey(monitor: Monitor.ID(displayId: 92_311))

    private static func writerOnceRead(_ pipe: URL) async -> FileHandle {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: FileHandle(
                    fileDescriptor: open(pipe.path, O_WRONLY),
                    closeOnDealloc: true
                ))
            }
        }
    }

    private func makeHost() -> (ShellWidgetHost, AsyncStream<Void>) {
        let (changes, changed) = boundedChanges()
        let host = ShellWidgetHost(
            configDirectory: root, resources: ShellResources(motion: MotionPolicy(animationsEnabled: false)),
            resourceStore: ShellResourceStore(directory: root.appendingPathComponent("resources")),
            world: { ShellWorldData() }, vars: { [:] }, bars: { [Self.bar: ShellBarData()] },
            onLayoutChange: { changed.yield() }, onCommand: { _, _ in }, onMenu: { _ in }, onPreview: { _ in },
            onDrag: { _ in }, onPopoutChange: {}, onTitleDemandChange: { _ in }
        )
        return (host, changes)
    }

    private func write(_ text: String, to path: String) throws {
        let url = shell.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
}
