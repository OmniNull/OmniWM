// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ShellComponentLoadingTests: XCTestCase {
    @MainActor
    private final class BarSource {
        var bars: [ShellBarKey: ShellBarData] = [:]
    }

    private enum BarBox {
        static let width = 31
        static let height = 12
        static let waitingWidth = 8
        static let readyWidth = 21
        static let repliedWidth = 35
        static let size = CGSize(width: width, height: height)
    }

    private enum OptionBox {
        static let defaultSize = 17
        static let savedSize = 23
        static let changedSize = 29
        static let waitingHeight = 7
        static let invalidSize = "'wide'"
        static let malformedSize = "{\(savedSize)}"
    }

    func testLaneDiscoversAndPreviewsAComponentBarViewAlongsideACustomIslandRoot() async throws {
        let shell = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: shell) }
        try write("function render() return ui.box{} end", at: shell, path: "widgets/my-island/init.luau")
        try write("return {views={'compact'}}", at: shell, path: "widgets/compact-only/component.manifest.luau")
        try write("return {views={compact=function() end}}", at: shell, path: "widgets/compact-only/component.luau")
        try write("""
        return {views={'bar'},options={width={type='number',default=\(BarBox.width)}}}
        """, at: shell, path: "widgets/vpn/component.manifest.luau")
        try write("return \(BarBox.height)", at: shell, path: "widgets/vpn/height.luau")
        try write("""
        local height = require("@self/height")
        return {views={bar=function(ctx)
            assert(ctx.instance.id == "vpn" and ctx.instance.widget == "vpn")
            return ui.box{w=ctx.instance.options.width,h=height}
        end}}
        """, at: shell, path: "widgets/vpn/component.luau")
        var config = ShellConfig()
        config.directories = [shell]
        config.island = ShellIslandConfig(root: "my-island")
        let addable = ShellBarLayout(config: config, shellDirectory: shell).addable
        XCTAssertEqual(addable, [.init(name: "vpn", source: .yours, isBarComponent: true)])
        config.trailing = ["vpn"]
        let input = try XCTUnwrap(ShellSettingsPreview.input("vpn", config: config))
        let trees = try await ShellSettingsPreviewRenderer.shared.render(
            inputs: [input], values: [:], settings: [:], expanded: nil
        )
        XCTAssertEqual(trees.map(\.name), ["vpn"])
        let tree = try XCTUnwrap(trees.first)
        XCTAssertEqual(tree.packages["vpn"], shell.appendingPathComponent("widgets/vpn", isDirectory: true))
        let layout = ShellWidgetLayout()
        XCTAssertTrue(layout.apply(tree.wire, text: ShellTextStore()))
        XCTAssertEqual(layout.size, BarBox.size)
        try write("function render() return ui.box{} end", at: shell, path: "widgets/vpn/init.luau")
        XCTAssertEqual(ShellSettingsPreview.input("vpn", config: config)?.sourceURL.lastPathComponent, "init.luau")
    }

    func testTheFirstBarLoadsAComponentWhenNoOtherWidgetsAreRunning() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try write("return {profiles={default={trailing={'button'}}}}", at: shell, path: "shell.luau")
        try write("return {views={'bar'}}", at: shell, path: "widgets/button/component.manifest.luau")
        try write(
            "return {views={bar=function() return ui.box{w=\(BarBox.width),h=\(BarBox.height)} end}}",
            at: shell, path: "widgets/button/component.luau"
        )
        let source = BarSource()
        let key = ShellBarKey(monitor: .init(displayId: 81))
        let (changes, changed) = boundedChanges()
        let host = host(root, bars: { source.bars }, onLayoutChange: { changed.yield() })
        host.start()
        defer { host.stop() }
        XCTAssertTrue(host.widgets.isEmpty)

        source.bars[key] = ShellBarData()
        host.updateBars()
        await changes.wait("the first bar loads the configured component") {
            host.slots(for: key.monitor).first?.size == BarBox.size
        }

        source.bars.removeAll()
        host.updateBars()
        XCTAssertTrue(host.widgets.isEmpty)
    }

    func testBarButtonsShareTheirOwnApprovedProviderAcrossDisplaysUntilRemovedOrDisabled() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        let names = ["vpn", "tmux"]
        for name in names { try writeBarProvider(name, in: shell) }
        try write("function render() return ui.box{} end", at: shell, path: "widgets/my-island/init.luau")
        func configure(_ lane: [String]) throws {
            let names = lane.map { SettingsLuauValue.quoted($0) }.joined(separator: ",")
            try write(
                "return {profiles={default={trailing={\(names)},island={root='my-island'}}}}",
                at: shell,
                path: "shell.luau"
            )
        }
        try configure(names)
        let displays = [ShellBarKey(monitor: .init(displayId: 81)), ShellBarKey(monitor: .init(displayId: 82))]
        let source = BarSource()
        let (changes, changed) = boundedChanges()
        let host = host(root, bars: { source.bars }, onLayoutChange: { changed.yield() })
        host.onApprovalsChange = { changed.yield() }
        host.start()
        defer { host.stop() }
        XCTAssertNil(host.widgets["vpn"])
        source.bars = Dictionary(uniqueKeysWithValues: displays.map { ($0, ShellBarData()) })
        host.updateBars()
        let island = try XCTUnwrap(host.widgets["my-island"])
        for name in names { _ = try XCTUnwrap(host.widgets[name]) }
        await changes.wait("both buttons requested program trust") { host.providerApprovals.count == 2 }
        let approvals = host.providerApprovals.values
        func starts(_ name: String) -> [pid_t] {
            let file = shell.appendingPathComponent("widgets/\(name)/starts")
            return ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n")
                .compactMap { pid_t($0) }
        }
        for approval in approvals {
            let name = approval.principal.name
            XCTAssertTrue(names.contains(name))
            XCTAssertEqual(approval.principal, ShellWidgetPrincipal(
                role: .component, name: name, folder: shell.appendingPathComponent("widgets/\(name)")
            ))
            XCTAssertTrue(starts(name).isEmpty)
        }
        let vpnApproval = try XCTUnwrap(approvals.first { $0.principal.name == "vpn" })
        let tmuxApproval = try XCTUnwrap(approvals.first { $0.principal.name == "tmux" })
        var decisions = ShellPermissionDecisions()
        decisions.setProgram(.allowed, for: vpnApproval)
        host.permissions.update(decisions: decisions)
        host.permissionsChanged()
        await changes.wait("only the approved button's program starts") {
            host.slots(for: displays[0].monitor).first?.size.width == CGFloat(BarBox.readyWidth)
        }
        XCTAssertTrue(starts("tmux").isEmpty)
        decisions.setProgram(.allowed, for: tmuxApproval)
        host.permissions.update(decisions: decisions)
        host.permissionsChanged()
        func showing(_ width: Int) -> Bool {
            displays.allSatisfy { key in
                let slots = host.slots(for: key.monitor)
                return slots.map(\.id) == names
                    && slots.allSatisfy { $0.size.width == CGFloat(width) && $0.failure == nil }
            }
        }
        await changes.wait("both programs published state to both bars") { showing(BarBox.readyWidth) }
        for (name, key) in zip(names, displays) {
            _ = try XCTUnwrap(host.surfaceView(widget: name, key: key, scale: 1))
            let surface = try XCTUnwrap(host.widgets[name]?.instances[key]?.surface)
            let inside = CGPoint(x: CGFloat(BarBox.readyWidth) / 2, y: BarBox.size.height / 2)
            surface.press(at: inside)
            surface.release(at: inside)
        }
        await changes.wait("both displays received each button's own action result") {
            showing(BarBox.repliedWidth)
        }
        let pids = try names.map { name in
            let launches = starts(name)
            XCTAssertEqual(launches.count, 1)
            return try XCTUnwrap(launches.first)
        }
        XCTAssertNotEqual(pids[0], pids[1])
        source.bars.removeValue(forKey: displays[0])
        host.updateBars()
        try configure(["tmux"])
        host.reloadConfig()
        await ShellWidgetHost.flushRetiredWork()
        XCTAssertNil(host.widgets["vpn"])
        XCTAssertEqual(kill(pids[0], 0), -1)
        XCTAssertEqual(kill(pids[1], 0), 0)
        XCTAssertEqual(starts("tmux"), [pids[1]])
        source.bars.removeAll()
        host.updateBars()
        await ShellWidgetHost.flushRetiredWork()
        XCTAssertNil(host.widgets["tmux"])
        XCTAssertEqual(kill(pids[1], 0), -1)
        XCTAssertTrue(host.widgets["my-island"] === island)
        source.bars[displays[1]] = ShellBarData()
        host.updateBars()
        await changes.wait("re-enabling the bar uses the saved approval") {
            host.slots(for: displays[1].monitor).first?.size.width == CGFloat(BarBox.readyWidth)
        }
        XCTAssertEqual(starts("tmux").count, 2)
        XCTAssertTrue(host.providerApprovals.isEmpty)
        let executable = shell.appendingPathComponent("widgets/tmux/provider")
        let replacement = try Data(contentsOf: executable) + Data("\n# revised program\n".utf8)
        try replacement.write(to: executable)
        await changes.wait("changing the executable requests new trust") {
            host.providerApprovals[tmuxApproval.key].map { $0.sha256 != tmuxApproval.sha256 } == true
        }
        XCTAssertEqual(starts("tmux").count, 2)
        host.stop()
        await ShellWidgetHost.flushRetiredWork()
    }

    func testBarComponentGetsItsSavedOptionsInItsViewProviderAndPreview() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try writeOptionComponent(in: shell)
        let host = host(root)
        host.config = try optionConfig(size: String(OptionBox.savedSize), in: shell)
        XCTAssertEqual(host.config.widgetIntervals["vpn"], ShellWidgetDeclaration.maximumInterval)
        let source = try host.widgetSource(of: optionState(in: shell))
        let saved = Double(OptionBox.savedSize)
        XCTAssertEqual(
            source.components,
            [ShellComponentInstance(id: "vpn", widget: "vpn", options: ["size": .number(saved)])]
        )
        let provider = try ShellProviderConfiguration(
            instance: XCTUnwrap(source.components.first),
            descriptor: XCTUnwrap(source.componentDescriptors.first),
            permissions: ShellNetworkPermissions()
        )
        XCTAssertEqual(try JSONDecoder().decode([String: Double].self, from: provider.options), ["size": saved])
        let input = try XCTUnwrap(ShellSettingsPreview.input("vpn", config: host.config))
        let trees = try await ShellSettingsPreviewRenderer.shared.render(
            inputs: [input], values: [:], settings: host.config.widgetSettings, expanded: nil
        )
        let layout = ShellWidgetLayout()
        XCTAssertTrue(try layout.apply(XCTUnwrap(trees.first).wire, text: ShellTextStore()))
        XCTAssertEqual(layout.size, CGSize(width: OptionBox.savedSize, height: OptionBox.waitingHeight))
    }

    func testChangingABarComponentOptionRestartsItsProviderWithTheNewValue() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try writeOptionComponent(in: shell)
        try writeOptionConfig(size: String(OptionBox.savedSize), in: shell)
        let source = BarSource()
        let key = ShellBarKey(monitor: .init(displayId: 83))
        let (changes, changed) = boundedChanges()
        let host = host(root, bars: { source.bars }, onLayoutChange: { changed.yield() })
        host.onApprovalsChange = { changed.yield() }
        host.start()
        defer { host.stop() }
        source.bars[key] = ShellBarData()
        host.updateBars()
        await changes.wait("the component's program asked for trust") { host.providerApprovals.count == 1 }
        let approval = try XCTUnwrap(host.providerApprovals.values.first)
        var decisions = ShellPermissionDecisions()
        decisions.setProgram(.allowed, for: approval)
        host.permissions.update(decisions: decisions)
        host.permissionsChanged()
        func shown() -> String {
            "view width and program value \(String(describing: host.slots(for: key.monitor).first?.size))"
        }
        func echoes(_ size: Int) -> Bool {
            host.slots(for: key.monitor).first?.size == CGSize(width: size, height: size)
        }
        await changes.wait("the saved option, \(shown())") { echoes(OptionBox.savedSize) }
        try writeOptionConfig(size: String(OptionBox.changedSize), in: shell)
        host.reloadConfig()
        await changes.wait("the changed option after a restart, \(shown())") { echoes(OptionBox.changedSize) }
        let starts = providerStarts(in: shell)
        XCTAssertEqual(starts.count, 2)
        let replaced = try XCTUnwrap(starts.first)
        XCTAssertEqual(kill(replaced, 0), -1)
        host.stop()
        await ShellWidgetHost.flushRetiredWork()
    }

    func testSavingStagedSettingsOptionsRestartsTheRunningProviderOncePerSave() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try writeOptionComponent(in: shell)
        let configuration = ShellConfigurationCoordinator(shellDirectory: shell)
        try await configuration.ensureLoaded()
        try write("""
        return {profiles={default={leading={},center={},trailing={'vpn'},
            widgets={vpn={size=\(OptionBox.savedSize),interval=\(ShellWidgetDeclaration.maximumInterval)}}}}}
        """, at: shell, path: "shell.luau")
        try await configuration.refresh()
        let source = BarSource()
        let key = ShellBarKey(monitor: .init(displayId: 83))
        let (changes, changed) = boundedChanges()
        let host = host(root, configuration: configuration, bars: { source.bars }, onLayoutChange: { changed.yield() })
        configuration.onSave = { host.applyConfig($0, problems: configuration.configProblems) }
        host.onApprovalsChange = { changed.yield() }
        host.start()
        defer { host.stop() }
        source.bars[key] = ShellBarData()
        host.updateBars()
        await changes.wait("the component's program asked for trust") { host.providerApprovals.count == 1 }
        let approval = try XCTUnwrap(host.providerApprovals.values.first)
        var decisions = ShellPermissionDecisions()
        decisions.setProgram(.allowed, for: approval)
        host.permissions.update(decisions: decisions)
        host.permissionsChanged()
        func slot() -> CGSize? {
            host.slots(for: key.monitor).first { $0.id == "vpn" }?.size
        }
        func shown() -> String {
            "view width and program value \(String(describing: slot()))"
        }
        func echoes(_ size: Int) -> Bool {
            slot() == CGSize(width: size, height: size)
        }
        await changes.wait("the saved option, \(shown())") { echoes(OptionBox.savedSize) }
        let editor = settingsEditor(configuration, in: root)
        await editor.reload()
        await editor.beginOptionsDraft("vpn")
        for size in OptionBox.savedSize + 1 ... OptionBox.changedSize {
            editor.stageOption("vpn", key: "size", value: .number(Double(size)))
        }
        let firstSave = await editor.saveDraft(.options("vpn"))
        XCTAssertTrue(firstSave)
        await changes.wait("the first saved option after a restart, \(shown())") { echoes(OptionBox.changedSize) }
        XCTAssertEqual(providerStarts(in: shell).count, 2)
        let bytes = try Data(contentsOf: shell.appendingPathComponent("shell.luau"))
        await editor.beginOptionsDraft("vpn")
        editor.stageOption("vpn", key: "size", value: .number(Double(OptionBox.savedSize)))
        editor.cancelDraft(.options("vpn"))
        XCTAssertEqual(try Data(contentsOf: shell.appendingPathComponent("shell.luau")), bytes)
        await editor.beginOptionsDraft("vpn")
        editor.stageOption("vpn", key: "size", value: .number(Double(OptionBox.defaultSize)))
        let secondSave = await editor.saveDraft(.options("vpn"))
        XCTAssertTrue(secondSave)
        await changes.wait("the second saved option after a restart, \(shown())") { echoes(OptionBox.defaultSize) }
        let starts = providerStarts(in: shell)
        XCTAssertEqual(starts.count, 3)
        for replaced in starts.dropLast() {
            XCTAssertEqual(kill(replaced, 0), -1)
        }
        host.stop()
        await ShellWidgetHost.flushRetiredWork()
    }

    func testFixingAnInvalidSavedOptionLoadsTheFailedBarComponent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try writeOptionComponent(in: shell)
        try writeOptionConfig(size: OptionBox.invalidSize, in: shell)
        let source = BarSource()
        let key = ShellBarKey(monitor: .init(displayId: 84))
        let (changes, changed) = boundedChanges()
        let host = host(root, bars: { source.bars }, onLayoutChange: { changed.yield() })
        host.start()
        defer { host.stop() }
        source.bars[key] = ShellBarData()
        host.updateBars()
        func shown() -> String {
            String(describing: host.slots(for: key.monitor).first)
        }
        await changes.wait("the invalid saved option stops the component loading, \(shown())") {
            host.slots(for: key.monitor).first?.failure != nil
        }
        XCTAssertNil(try XCTUnwrap(host.widgets["vpn"]).package)
        try writeOptionConfig(size: String(OptionBox.savedSize), in: shell)
        host.reloadConfig()
        await changes.wait("the fixed option loads the component, \(shown())") {
            host.slots(for: key.monitor).first.map {
                $0.failure == nil && $0.size == CGSize(width: OptionBox.savedSize, height: OptionBox.waitingHeight)
            } == true
        }
        host.stop()
        await ShellWidgetHost.flushRetiredWork()
    }

    func testAnInvalidOptionStaysReportedWhileTheOldVersionDraws() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try writeOptionComponent(in: shell)
        try writeOptionConfig(size: String(OptionBox.savedSize), in: shell)
        let source = BarSource()
        let key = ShellBarKey(monitor: .init(displayId: 84))
        let (changes, changed) = boundedChanges()
        let host = host(root, bars: { source.bars }, onLayoutChange: { changed.yield() })
        host.start()
        defer { host.stop() }
        source.bars[key] = ShellBarData()
        host.updateBars()
        func drawn(_ size: Int) -> Bool {
            host.slots(for: key.monitor).first?.size.width == CGFloat(size)
        }
        await changes.wait("the saved option") { drawn(OptionBox.savedSize) }
        let state = try XCTUnwrap(host.widgets["vpn"])

        try writeOptionConfig(size: OptionBox.invalidSize, in: shell)
        host.reloadConfig()
        let invalid = try XCTUnwrap(state.lastFailure)
        XCTAssertFalse(host.clearFailure(state))
        host.report(state, ShellScriptFailure(kind: .runtime, message: "from the old version"))
        XCTAssertEqual(state.lastFailure, invalid)

        try writeOptionConfig(size: String(OptionBox.changedSize), in: shell)
        host.reloadConfig()
        XCTAssertNil(state.lastFailure)
        await changes.wait("the fixed option") { drawn(OptionBox.changedSize) }
        XCTAssertNil(host.slots(for: key.monitor).first?.failure)
        host.stop()
        await ShellWidgetHost.flushRetiredWork()
    }

    func testABrokenIslandRootStaysReportedUntilItLoadsAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        let name = "my-island"
        let first = 10
        let second = 20
        func save(_ width: Int?) throws {
            let body = width.map { "return ui.box{ w = \($0), h = \(first) }" } ?? "return ("
            try write("function render() \(body) end", at: shell, path: "widgets/\(name)/init.luau")
        }
        try save(first)
        try write(
            "return {profiles={default={trailing={'\(name)'},island={root='\(name)'}}}}", at: shell, path: "shell.luau"
        )
        let key = ShellBarKey(monitor: .init(displayId: 85))
        let (changes, changed) = boundedChanges()
        let host = host(root, bars: { [key: ShellBarData()] }, onLayoutChange: { changed.yield() })
        host.start()
        defer { host.stop() }
        host.observation?.cancel()
        host.observation = nil
        func shows(_ width: Int) -> Bool {
            host.slots(for: key.monitor).first.map { $0.size.width == CGFloat(width) && $0.failure == nil } == true
        }
        await changes.wait("the first version") { shows(first) }
        let state = try XCTUnwrap(host.widgets[name])
        for width in [first, second] {
            try save(nil)
            host.rescan()
            await changes.wait("the broken version") { state.lastFailure != nil }
            XCTAssertEqual(state.failureStage, .loading)
            try save(width)
            host.rescan()
            await changes.wait("the repaired version") { shows(width) }
        }
        host.stop()
        await ShellWidgetHost.flushRetiredWork()
    }

    func testAMalformedSavedOptionFailsTheBarComponentInsteadOfUsingTheDefault() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try writeOptionComponent(in: shell)
        let host = host(root)
        host.config = try optionConfig(size: OptionBox.malformedSize, in: shell)
        host.outbox = ShellWidgetOutbox { _ in }
        let state = optionState(in: shell)
        host.widgets[state.name] = state
        host.load(state)
        XCTAssertEqual(state.lastFailure?.message, "vpn: invalid option size for vpn")
        XCTAssertNil(state.loadingPackage)
    }

    func testUnreadableSavedOptionsFailTheBarComponent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try writeOptionComponent(in: shell)
        let host = host(root)
        host.config = try optionConfig(size: String(OptionBox.savedSize), in: shell)
        host.config.widgetSettings["vpn"]?.removeLast()
        host.outbox = ShellWidgetOutbox { _ in }
        let state = optionState(in: shell)
        host.widgets[state.name] = state
        host.load(state)
        XCTAssertEqual(state.lastFailure?.message, "vpn: its saved options could not be read")
        XCTAssertNil(state.loadingPackage)
    }

    func testAnInvalidEditKeepsItsErrorWhenAnEarlierValidLoadFinishesAfterIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try writeOptionComponent(in: shell)
        let host = host(root)
        host.config = try optionConfig(size: String(OptionBox.savedSize), in: shell)
        let invalid = try optionConfig(size: OptionBox.invalidSize, in: shell)
        let outbox = ShellWidgetOutbox { _ in }
        host.outbox = outbox
        let state = optionState(in: shell)
        host.widgets[state.name] = state
        let source = try host.widgetSource(of: state)
        host.nextGeneration += 1
        let pending = ShellWidgetPackage(name: state.name, generation: host.nextGeneration, outbox: outbox)
        let loaded = await pending.load(source)
        XCTAssertNil(loaded)
        let declaration = await pending.declaration
        state.loadingPackage = pending
        state.loadingGeneration = pending.generation
        state.loadingAdmissionGeneration = host.configurationCoordinator.packageAdmissionGeneration
        host.applyConfig(invalid)
        let reported = try XCTUnwrap(state.lastFailure)
        XCTAssertThrowsError(try host.widgetSource(of: state)) { error in
            XCTAssertEqual(reported.message, error.localizedDescription)
        }
        host.finishLoad(state: state, package: pending, source: source, failure: nil, declaration: declaration)
        XCTAssertEqual(state.lastFailure, reported)
        XCTAssertNil(state.package)
        host.stop()
        await ShellWidgetHost.flushRetiredWork()
    }

    func testMetadataScansResolveABarComponentWhoseSavedOptionIsInvalid() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell", isDirectory: true)
        try writeOptionComponent(in: shell, uses: "{'base'}")
        try write("return {views={'compact'}}", at: shell, path: "widgets/base/component.manifest.luau")
        try write("return {views={compact=function() end}}", at: shell, path: "widgets/base/component.luau")
        let host = host(root)
        host.config = try optionConfig(size: OptionBox.invalidSize, in: shell)
        let state = optionState(in: shell)
        XCTAssertThrowsError(try host.widgetSource(of: state))
        XCTAssertTrue(host.packageFiles(of: state.sourceURL).contains { $0.path == "widgets/base/component.luau" })
        let manifest = shell.appendingPathComponent("widgets/base/component.manifest.luau")
        XCTAssertNotNil(host.fingerprint(of: state.sourceURL)[manifest.path])
    }

    private func providerStarts(in shell: URL) -> [pid_t] {
        ((try? String(contentsOf: shell.appendingPathComponent("widgets/vpn/starts"), encoding: .utf8)) ?? "")
            .split(separator: "\n").compactMap { pid_t($0) }
    }

    private func settingsEditor(_ configuration: ShellConfigurationCoordinator, in root: URL) -> ShellDesktopEditor {
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
        return ShellDesktopEditor(
            configuration: configuration, settings: settings, controller: WMController(settings: settings)
        )
    }

    private func optionState(in shell: URL) -> ShellWidgetHost.WidgetState {
        ShellWidgetHost.WidgetState(name: "vpn", sourceURL: shell.appendingPathComponent("widgets/vpn/component.luau"))
    }

    private func optionConfig(size: String, in shell: URL) throws -> ShellConfig {
        try writeOptionConfig(size: size, in: shell)
        var problems: [String] = []
        let config = try XCTUnwrap(ShellConfig.load(shellDirectory: shell, problems: &problems))
        XCTAssertEqual(problems, [])
        return config
    }

    private func writeOptionComponent(in shell: URL, uses: String = "{}") throws {
        let path = "widgets/vpn/"
        try write("""
        return {views={'bar'},uses=\(uses),options={size={type='number',default=\(OptionBox.defaultSize)}},
            capabilities={provider=true},provider={command={'provider'}}}
        """, at: shell, path: path + "component.manifest.luau")
        try write("""
        return { views = { bar = function(ctx)
            local provider = ctx.instance.provider
            return ui.box{ w = ctx.instance.options.size,
                h = provider and provider.state.size or \(OptionBox.waitingHeight) }
        end } }
        """, at: shell, path: path + "component.luau")
        try write(#"""
        #!/usr/bin/perl
        use JSON::PP;
        $| = 1;
        open(my $starts, '>>', "$ENV{OMNIWM_WIDGET_DIR}/starts") or die $!;
        print $starts "$$\n"; close($starts);
        print encode_json(['state', 'size', decode_json($ENV{OMNIWM_PROVIDER_OPTIONS})->{size}]), "\n";
        while (<STDIN>) {}
        """#, at: shell, path: path + "provider")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: shell.appendingPathComponent(path + "provider").path
        )
    }

    private func writeOptionConfig(size: String, in shell: URL) throws {
        try write("""
        return {profiles={default={trailing={'vpn'},
            widgets={vpn={size=\(size),interval=\(ShellWidgetDeclaration.maximumInterval)}}}}}
        """, at: shell, path: "shell.luau")
    }

    private func writeBarProvider(_ name: String, in shell: URL) throws {
        let path = "widgets/\(name)/"
        try write(
            "return {views={'bar'},capabilities={provider=true},provider={command={'provider'}}}",
            at: shell,
            path: path + "component.manifest.luau"
        )
        try write("""
        return { init = function(instance) instance.state.initialized = true end, views = { bar = function(ctx)
            local instance = ctx.instance
            assert(instance.state.initialized)
            return ui.box{ h = \(BarBox.height),
                w = if instance.state.reply then \(BarBox.repliedWidth)
                    elseif instance.provider.state.ready == instance.id then \(BarBox.readyWidth)
                    else \(BarBox.waitingWidth),
                onClick = function()
                    assert(omniwm.provider.send("identify", {widget=instance.id}, nil, function(result)
                        assert(result.ok and result.value == instance.id .. "/" .. instance.id)
                        instance.state.reply = true
                    end))
                end,
            }
        end } }
        """, at: shell, path: path + "component.luau")
        try write(#"""
        #!/usr/bin/perl
        use JSON::PP;
        $| = 1;
        open(my $starts, '>>', "$ENV{OMNIWM_WIDGET_DIR}/starts") or die $!;
        print $starts "$$\n"; close($starts);
        print encode_json(['state', 'ready', $ENV{OMNIWM_INSTANCE}]), "\n";
        while (<STDIN>) {
            my ($type, $id, $action, $args) = @{decode_json($_)};
            print encode_json(['result', $id, JSON::PP::true, "$ENV{OMNIWM_WIDGET}/$args->{widget}"]), "\n";
        }
        """#, at: shell, path: path + "provider")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: shell.appendingPathComponent(path + "provider").path
        )
    }

    func testComponentsMountAtRootLayerWithTransitiveUsesAndIndependentAssetFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell")
        try write("function render(ctx) return ui.box{} end", at: shell, path: "look/widgets/lake/init.luau")
        try write("return {}", at: shell, path: "lib/lake/init.luau")
        try write("return {}", at: shell, path: "widgets/custom/component.luau")
        try write(
            "return { views = { \"compact\" }, uses = { \"base\" } }",
            at: shell,
            path: "widgets/custom/component.manifest.luau"
        )
        try write("return {}", at: shell, path: "default/widgets/base/component.luau")
        try write("return { views = { \"compact\" } }", at: shell, path: "default/widgets/base/component.manifest.luau")
        let host = host(root)
        host.config.directories = [shell, shell.appendingPathComponent("look"), shell.appendingPathComponent("default")]
        host.config.island = ShellIslandConfig(
            root: "lake", components: [ShellComponentInstance(id: "customized", widget: "custom")]
        )
        let state = ShellWidgetHost.WidgetState(
            name: "lake",
            sourceURL: shell.appendingPathComponent("look/widgets/lake/init.luau")
        )
        let source = try host.widgetSource(of: state)
        XCTAssertEqual(source.moduleLimit, 512)
        XCTAssertEqual(
            Set(source.modules.map(\.path)),
            ["look/lib/lake/init.luau", "look/widgets/custom/component.luau", "look/widgets/base/component.luau"]
        )
        XCTAssertEqual(source.components.map(\.id), ["customized"])
        XCTAssertEqual(source.componentDescriptors.map(\.widget), ["base", "custom"])
        XCTAssertEqual(
            source.assetPackages["custom"],
            shell.appendingPathComponent("widgets/custom", isDirectory: true)
        )
        XCTAssertEqual(
            source.assetPackages["base"],
            shell.appendingPathComponent("default/widgets/base", isDirectory: true)
        )
        XCTAssertEqual(source.assetPackages["lake"], state.sourceURL.deletingLastPathComponent())
        let before = host.fingerprint(of: state.sourceURL)
        try write(
            "return { views = { \"compact\", \"expanded\" } }",
            at: shell,
            path: "widgets/custom/component.manifest.luau"
        )
        XCTAssertNotEqual(before, host.fingerprint(of: state.sourceURL))
    }

    func testModuleLimitsRejectRatherThanTruncateAndRootGetsExpandedLimit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell")
        try write("function render(ctx) return ui.box{} end", at: shell, path: "widgets/lake/init.luau")
        for index in 0 ..< 64 {
            try write("return 1", at: shell, path: "lib/\(index).luau")
        }
        let host = host(root)
        host.config.directories = [shell]
        let state = ShellWidgetHost.WidgetState(
            name: "lake",
            sourceURL: shell.appendingPathComponent("widgets/lake/init.luau")
        )
        XCTAssertEqual(host.packageFiles(of: state.sourceURL).count, 65)
        XCTAssertThrowsError(try host.widgetSource(of: state)) { error in
            XCTAssertTrue((error as? ShellScriptFailure)?.message.contains("limit is 64") == true)
        }
        host.config.island = ShellIslandConfig(root: state.name)
        XCTAssertEqual(try host.widgetSource(of: state).modules.count, 64)
        for index in 64 ..< 512 {
            try write("return 1", at: shell, path: "lib/\(index).luau")
        }
        XCTAssertThrowsError(try host.widgetSource(of: state)) { error in
            XCTAssertTrue((error as? ShellScriptFailure)?.message.contains("limit is 512") == true)
        }
    }

    func testManagedEjectCopiesComponentAndLibraryToUserLayer() throws {
        let shell = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: shell) }
        try write("{}", at: shell, path: "look/.manifest.json")
        try write("return {}", at: shell, path: "look/widgets/component/component.luau")
        try write(
            "return { views = { \"compact\" } }",
            at: shell,
            path: "look/widgets/component/component.manifest.luau"
        )
        try write("return {}", at: shell, path: "look/lib/lake/policy.luau")
        var config = ShellConfig()
        config.profile = "look"
        config.directories = [shell, shell.appendingPathComponent("look")]
        XCTAssertEqual(
            try ShellProfiles.eject("component", config: config, shellDirectory: shell),
            shell.appendingPathComponent("widgets/component", isDirectory: true)
        )
        XCTAssertTrue(
            FileManager.default
                .fileExists(atPath: shell.appendingPathComponent("widgets/component/component.manifest.luau").path)
        )
        XCTAssertEqual(
            try ShellProfiles.eject("lib/lake/policy.luau", config: config, shellDirectory: shell),
            shell.appendingPathComponent("lib/lake/policy.luau")
        )
        XCTAssertNil(try ShellProfiles.eject("component", config: config, shellDirectory: shell))
        XCTAssertThrowsError(try ShellProfiles.eject("lib/../../escape", config: config, shellDirectory: shell))
    }

    func testFinishingAnInflightLoadAppliesLatestComponentOptionsBeforeFirstTree() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("shell")
        try write("""
        function render(ctx)
            local children = {}
            for _, component in ctx.data.components do
                if component.enabled then
                    children[#children + 1] = ui.component{ id = component.id, view = "compact" }
                end
            end
            return ui.row(children)
        end
        """, at: shell, path: "widgets/lake/init.luau")
        try write("""
        return { views = { compact = function(ctx)
            return ui.box{ w = ctx.instance.options.width, h = 10 }
        end } }
        """, at: shell, path: "widgets/box/component.luau")
        try write("""
        return {
            views = { "compact" },
            options = { width = { type = "number", default = 12 } },
        }
        """, at: shell, path: "widgets/box/component.manifest.luau")
        let host = host(root)
        host.config.directories = [shell]
        host.config.leading = ["lake"]
        host.config.island = ShellIslandConfig(root: "lake", components: [
            ShellComponentInstance(id: "first", widget: "box", options: ["width": .number(12)]),
            ShellComponentInstance(id: "second", widget: "box", options: ["width": .number(99)])
        ])
        let key = ShellBarKey(monitor: Monitor.ID(displayId: 93401))
        host.bars = [key: ShellBarData()]
        let state = ShellWidgetHost.WidgetState(
            name: "lake",
            sourceURL: shell.appendingPathComponent("widgets/lake/init.luau")
        )
        state.loadingGeneration = 7
        host.widgets["lake"] = state
        let original = try host.widgetSource(of: state)
        let firstTree = expectation(description: "first tree uses latest component configuration")
        let outbox = ShellWidgetOutbox { batch in
            guard let delivery = batch["lake"] else { return }
            XCTAssertNil(delivery.failure)
            guard let tree = delivery.trees[ShellTreeKey(bar: key, view: .bar)] else { return }
            XCTAssertEqual(tree.sequence, 1)
            let widths = tree.nodes.withUnsafeBytes { bytes in
                let header = bytes.loadUnaligned(as: omni_wire_header.self)
                return (0 ..< Int(header.node_count)).map { index in
                    bytes.loadUnaligned(
                        fromByteOffset: MemoryLayout<omni_wire_header>.stride
                            + index * MemoryLayout<omni_wire_node>.stride,
                        as: omni_wire_node.self
                    ).width
                }
            }
            XCTAssertTrue(widths.contains(47), "\(widths)")
            XCTAssertFalse(widths.contains(12), "\(widths)")
            XCTAssertFalse(widths.contains(99), "\(widths)")
            firstTree.fulfill()
        }
        let package = ShellWidgetPackage(name: "lake", generation: 7, outbox: outbox)
        let failure = await package.load(original)
        XCTAssertNil(failure)
        let declaration = await package.declaration
        host.config.island?.components[0].options["width"] = .number(47)
        host.config.island?.components[1].enabled = false
        host.finishLoad(state: state, package: package, source: original, failure: failure, declaration: declaration)
        await fulfillment(of: [firstTree], timeout: failureBound)
        XCTAssertTrue(state.package === package)
        XCTAssertEqual(state.generation, 7)
        host.stop()
        await package.close()
    }

    func testReloadKeepsCommandsAlreadyAcceptedInTheSameDelivery() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var commands: [ShellRequest] = []
        let host = host(root, onCommand: { request, _ in commands.append(request) })
        let state = ShellWidgetHost.WidgetState(
            name: "lake", sourceURL: root.appendingPathComponent("shell/widgets/lake/init.luau")
        )
        state.generation = 7
        host.widgets["lake"] = state
        let delivered = expectation(description: "coalesced command and reload")
        let outbox = ShellWidgetOutbox { batch in
            XCTAssertEqual(batch["lake"]?.reload, true)
            XCTAssertEqual(batch["lake"]?.requests.count, 1)
            host.receive(batch)
            delivered.fulfill()
        }
        outbox.request(name: "lake", generation: 7, requests: [ShellWidgetScriptRequest(
            source: .init(instance: .bar(ShellBarKey(monitor: Monitor.ID(displayId: 93401)))),
            text: "switch-workspace 2"
        )])
        outbox.reload(name: "lake", generation: 7)
        await fulfillment(of: [delivered], timeout: failureBound)
        XCTAssertEqual(commands, [.command(.init(.workspace(.switchTo(workspaceNumber: 2))))])
    }

    private func host(
        _ root: URL,
        configuration: ShellConfigurationCoordinator? = nil,
        bars: @escaping @MainActor () -> [ShellBarKey: ShellBarData] = { [:] },
        onLayoutChange: @escaping @MainActor () -> Void = {},
        onCommand: @escaping @MainActor (ShellRequest, ShellCommandOrigin) -> Void = { _, _ in }
    ) -> ShellWidgetHost {
        ShellWidgetHost(
            configDirectory: root,
            configurationCoordinator: configuration,
            resources: ShellResources(motion: MotionPolicy(animationsEnabled: false)),
            world: { ShellWorldData() }, vars: { [:] }, bars: bars, onLayoutChange: onLayoutChange,
            onCommand: onCommand, onMenu: { _ in }, onPreview: { _ in }, onDrag: { _ in },
            onPopoutChange: {}, onTitleDemandChange: { _ in }
        )
    }

    private func write(_ text: String, at root: URL, path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
}
