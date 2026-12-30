// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class BarSettingsTests: XCTestCase {
    private struct NoSwitch: Error {
        let key: SettingsControlKey
    }

    private struct Fixture {
        let desktop: ShellDesktopEditor
        let context: SettingsControlContext

        @MainActor func settle() async {
            await desktop.flush()
            await desktop.follow()
        }
    }

    private func makeFixture(styles: [String] = [], shared source: String? = nil) async throws -> Fixture {
        let directory = TestTemporaryDirectory.makeProcessScoped(prefix: "BarSettings")
        let config = directory.appendingPathComponent("config")
        let persistence = SettingsFilePersistence(
            directory: config, startWatching: false, deferSaves: source != nil
        )
        if let source {
            try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
            try Data(source.utf8).write(to: persistence.fileURL)
        }
        let settings = SettingsStore(
            persistence: persistence,
            runtimeState: RuntimeStateStore(directory: directory.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: source != nil
        )
        let controller = WMController(settings: settings)
        let bars = controller.workspaceBarManager
        let shell = bars.shellConfiguration.shellDirectory
        XCTAssertTrue(shell.path.hasPrefix(directory.path), "The test must not touch real settings")
        for style in styles { _ = try ShellStyleFixture.install(style, into: shell) }
        try await bars.shellConfiguration.refresh()
        let desktop = bars.desktopEditor(for: controller)
        await desktop.follow()
        let undo = SettingsUndo()
        desktop.pauseWhileSwitching(undo)
        return Fixture(
            desktop: desktop, context: SettingsControlContext(settings: settings, controller: controller, undo: undo)
        )
    }

    private func toggle(_ key: SettingsControlKey, in context: SettingsControlContext) throws -> SettingsField<Bool> {
        guard case let .toggle(field) = context.control(key).value(of: key) else { throw NoSwitch(key: key) }
        return field
    }

    func testEveryBarSwitchIsSavedAndIsOneStepBack() async throws {
        let fixture = try await makeFixture()
        let keys = SettingsControlKey.bar.keys.filter { SettingsControlKey.switches.contains($0) }
            .filter { ![.barOn, .islandOn].contains($0) }
        XCTAssertFalse(keys.isEmpty)
        for key in keys {
            let context = fixture.context.control(key)
            let field = try toggle(key, in: fixture.context)
            let before = field.value
            context.choose(!before, in: field)
            XCTAssertEqual(try toggle(key, in: fixture.context).value, !before, key.rawValue)
            await fixture.settle()
            XCTAssertEqual(try toggle(key, in: fixture.context).value, !before, key.rawValue)
            XCTAssertNotNil(context.undo.name, key.rawValue)
            context.undo.undo()
            await fixture.settle()
            XCTAssertEqual(try toggle(key, in: fixture.context).value, before, key.rawValue)
        }
    }

    func testADisplayCanHaveItsOwnValueAndGoBack() async throws {
        let fixture = try await makeFixture()
        let monitor = try XCTUnwrap(fixture.desktop.monitors.first)
        let own = fixture.context.targeting(.connected(monitor))
        for key in [SettingsControlKey.barReserve, .barHideEmpty, .barAutoHide] {
            let shared = try toggle(key, in: fixture.context)
            let field = try toggle(key, in: own)
            XCTAssertFalse(field.isOwn, key.rawValue)
            XCTAssertEqual(field.value, shared.value, key.rawValue)
            own.control(key).choose(!shared.value, in: field)
            await fixture.settle()
            XCTAssertTrue(try toggle(key, in: own).isOwn, key.rawValue)
            XCTAssertEqual(try toggle(key, in: own).value, !shared.value, key.rawValue)
            XCTAssertEqual(try toggle(key, in: fixture.context).value, shared.value, key.rawValue)
            try XCTUnwrap(toggle(key, in: own).reset)()
            await fixture.settle()
            XCTAssertFalse(try toggle(key, in: own).isOwn, key.rawValue)
        }
    }

    func testAColorCanBeSetAndGoBackToTheStyle() async throws {
        let fixture = try await makeFixture()
        let red = SettingsColor(red: 1, green: 0, blue: 0, alpha: 1)
        for key in [SettingsControlKey.barAccent, .barText] {
            func shown() -> SettingsField<SettingsColor?>? {
                guard case let .color(value) = fixture.context.control(key).value(of: key) else { return nil }
                return value.field
            }
            let field = try XCTUnwrap(shown())
            XCTAssertNil(field.value, key.rawValue)
            fixture.context.control(key).choose(red, in: field)
            await fixture.settle()
            XCTAssertEqual(shown()?.value, red, key.rawValue)
            fixture.context.undo.undo()
            await fixture.settle()
            XCTAssertEqual(shown().map(\.value), .some(nil), key.rawValue)
        }
    }

    func testTheBackgroundIsOneChoice() async throws {
        let fixture = try await makeFixture()
        let key = SettingsControlKey.barBackground
        func shown() -> Int? {
            guard case let .choice(field, _) = fixture.context.control(key).value(of: key) else { return nil }
            return field.value
        }
        for background in SettingsBarBackground.allCases {
            guard case let .choice(field, labels) = fixture.context.control(key).value(of: key) else {
                return XCTFail("no choice")
            }
            let index = try XCTUnwrap(labels.firstIndex(of: background.rawValue))
            fixture.context.control(key).choose(index, in: field)
            await fixture.settle()
            XCTAssertEqual(shown(), index)
        }
    }

    func testUndoRestoresAnExplicitBackgroundThatLooksLikeTheSharedOne() async throws {
        let fixture = try await makeFixture()
        let monitor = try XCTUnwrap(fixture.desktop.monitors.first)
        let key = SettingsControlKey.barBackground
        let context = fixture.context.targeting(.connected(monitor)).control(key)
        func background() throws -> SettingsField<Int> {
            guard case let .choice(field, _) = context.value(of: key) else { throw NoSwitch(key: key) }
            return field
        }
        let inherited = try background()
        inherited.write(inherited.value)
        await fixture.settle()
        let explicit = try background()
        XCTAssertTrue(explicit.isOwn)
        let reset = try XCTUnwrap(explicit.reset)
        context.change(explicit, reset)
        await fixture.settle()
        XCTAssertFalse(try background().isOwn)
        XCTAssertEqual(try background().value, inherited.value)
        context.undo.undo()
        await fixture.settle()
        XCTAssertTrue(try background().isOwn)
        XCTAssertEqual(try background().value, explicit.value)
    }

    func testUndoStaysWithItsStyle() async throws {
        let fixture = try await makeFixture(styles: ["nocturne"])
        let usual = fixture.desktop.styleInUse
        let key = SettingsControlKey.barHideEmpty
        let field = try toggle(key, in: fixture.context)
        fixture.context.control(key).choose(!field.value, in: field)
        await fixture.settle()
        XCTAssertNotNil(fixture.context.undo.name)
        fixture.desktop.use("nocturne")
        await fixture.settle()
        XCTAssertEqual(fixture.desktop.styleInUse, "nocturne")
        XCTAssertNil(fixture.context.undo.name)
        fixture.desktop.use(usual)
        await fixture.settle()
        XCTAssertNotNil(fixture.context.undo.name)
        fixture.context.undo.undo()
        await fixture.settle()
        XCTAssertEqual(try toggle(key, in: fixture.context).value, field.value)
    }

    func testTwoUndosWhileReturningToThePreviousStyleRestoreItsSetting() async throws {
        let fixture = try await makeFixture(styles: ["nocturne"])
        let context = fixture.context, desktop = fixture.desktop
        let previous = desktop.styleInUse
        let key = SettingsControlKey.barHideEmpty
        let field = try toggle(key, in: context)
        context.control(key).choose(!field.value, in: field)
        await fixture.settle()
        context.use("nocturne", in: desktop)
        XCTAssertTrue(desktop.isSwitching)
        await fixture.settle()
        XCTAssertEqual(desktop.styleInUse, "nocturne")
        context.undo.undo()
        context.undo.undo()
        await desktop.saves.flush()
        await fixture.settle()
        XCTAssertEqual(desktop.styleInUse, previous)
        XCTAssertEqual(try toggle(key, in: context).value, field.value)
        XCTAssertNil(context.undo.name)
    }

    private struct OwnDisplay {
        let fixture: Fixture
        let target: MonitorOverrideTarget
        let files: () throws -> [Data]
    }

    private func ownDisplay(offset: String) async throws -> OwnDisplay {
        let monitor = try XCTUnwrap(Monitor.current().first)
        let display = monitor.displayUUID.map { "monitorDisplayUUID = '\($0)'," } ?? ""
        let fixture = try await makeFixture(shared: """
        local function place() return 12 end
        return {
            monitorBarOverrides = {
                {
                    id = "\(UUID().uuidString)", monitorName = [==[\(monitor.name)]==],
                    \(display) monitorDisplayId = \(monitor.displayId), xOffset = \(offset),
                },
            },
        }
        """)
        let target = MonitorOverrideTarget.connected(monitor), key = SettingsControlKey.barHideEmpty
        let own = fixture.context.targeting(target)
        own.control(key).choose(!(try toggle(key, in: own).value), in: try toggle(key, in: own))
        await fixture.settle()
        XCTAssertTrue(try toggle(key, in: own).isOwn)
        XCTAssertNil(fixture.context.settings.configNotice)
        let row = try XCTUnwrap(fixture.desktop.sharedValues(on: target).value.first)
        XCTAssertEqual(row.xOffset, 12)
        fixture.context.settings.flushNow()
        let shell = fixture.desktop.configuration.shellDirectory.appendingPathComponent("shell.luau")
        let shared = fixture.context.settings.settingsFileURL
        return OwnDisplay(
            fixture: fixture, target: target, files: { try [Data(contentsOf: shell), Data(contentsOf: shared)] }
        )
    }

    private func question(_ confirmation: SettingsFormulaConfirmation) async -> SettingsFormulaConfirmation.Question? {
        if confirmation.question == nil {
            await withCheckedContinuation { continuation in
                withObservationTracking { _ = confirmation.question } onChange: { continuation.resume() }
            }
        }
        return confirmation.question
    }

    func testMatchingAllDisplaysIsOneStepBack() async throws {
        let display = try await ownDisplay(offset: "12")
        let fixture = display.fixture, target = display.target, before = try display.files()
        let desktop = fixture.desktop, undo = fixture.context.undo
        let shared = desktop.sharedValues(on: target).value
        await desktop.matchAllDisplays(target, name: "Match All Displays", undo: undo)
        XCTAssertFalse(desktop.hasOwnValues(on: target))
        XCTAssertNotEqual(try display.files()[0], before[0])
        XCTAssertNotEqual(try display.files()[1], before[1])
        XCTAssertEqual(undo.name, "Match All Displays")
        undo.undo()
        await fixture.settle()
        XCTAssertEqual(desktop.sharedValues(on: target).value, shared)
        XCTAssertTrue(try toggle(.barHideEmpty, in: fixture.context.targeting(target)).isOwn)
        XCTAssertEqual(try display.files()[0], before[0])
        XCTAssertNotEqual(undo.name, "Match All Displays")
    }

    func testMatchingAllDisplaysChangesBothFilesOrNone() async throws {
        let display = try await ownDisplay(offset: "place()")
        let fixture = display.fixture, target = display.target, before = try display.files()
        let desktop = fixture.desktop, undo = fixture.context.undo
        XCTAssertNotNil(undo.name)
        let confirmation = fixture.context.settings.formulaConfirmation
        confirmation.canPresent = { true }
        for replaces in [false, true] {
            async let matching: Void = desktop.matchAllDisplays(target, name: "Match All Displays", undo: undo)
            let asked = await question(confirmation)
            confirmation.answer(try XCTUnwrap(asked).id, replace: replaces)
            await matching
            XCTAssertEqual(desktop.hasOwnValues(on: target), !replaces)
            XCTAssertEqual(try display.files()[0] == before[0], !replaces)
            XCTAssertEqual(try display.files()[1] == before[1], !replaces)
            XCTAssertNotEqual(undo.name, "Match All Displays")
        }
        XCTAssertNil(desktop.problem)
    }

    func testCitiesKeepTheirOrderAndNames() async throws {
        let fixture = try await makeFixture()
        let cities = [
            BarCity(label: "Home", zone: "Europe/Zagreb"), BarCity(label: "Tokyo", zone: "Asia/Tokyo"),
            BarCity(label: "Work", zone: "America/New_York")
        ]
        fixture.desktop.setCities(cities)
        XCTAssertEqual(fixture.desktop.cities, cities)
        await fixture.settle()
        XCTAssertEqual(fixture.desktop.cities, cities)
    }
}

extension BarSettingsTests {
    func testUndoRestoresAForgottenDisplayWithoutChangingOtherDisplays() async throws {
        let fixture = try await makeFixture()
        let desktop = fixture.desktop, bar = fixture.context.settings.workspaceBar
        let forgotten = MonitorBarSettings(monitorName: "Office", monitorDisplayUUID: UUID().uuidString, autoHide: true)
        let kept = MonitorBarSettings(monitorName: "Home", monitorDisplayUUID: UUID().uuidString, enabled: false)
        bar.monitorOverrides = [kept, forgotten]
        let target = try XCTUnwrap(
            desktop.displayChoices
                .first { $0.name == forgotten.monitorName && $0.monitor == nil }
        )
        await desktop.matchAllDisplays(target, name: "Forget Office", undo: fixture.context.undo)
        XCTAssertEqual(bar.monitorOverrides, [kept])
        fixture.context.undo.undo()
        await fixture.settle()
        XCTAssertEqual(bar.monitorOverrides, [kept, forgotten])
    }

    func testUndoRestoresBothSharedRowsOfAConnectedDisplay() async throws {
        let fixture = try await makeFixture()
        let monitor = try XCTUnwrap(fixture.desktop.monitors.first)
        let bar = fixture.context.settings.workspaceBar
        let session = MonitorBarSettings(monitorName: monitor.name, monitorDisplayId: monitor.displayId, autoHide: true)
        var permanent = MonitorBarSettings(monitorName: monitor.name, enabled: false)
        permanent.monitorDisplayUUID = try XCTUnwrap(monitor.displayUUID)
        bar.monitorOverrides = [session, permanent]
        await fixture.desktop.matchAllDisplays(
            .connected(monitor),
            name: "Match All Displays",
            undo: fixture.context.undo
        )
        XCTAssertTrue(bar.monitorOverrides.isEmpty)
        fixture.context.undo.undo()
        await fixture.settle()
        XCTAssertEqual(bar.monitorOverrides, [session, permanent])
    }

    func testPendingLiteralDoesNotDelayTheSharedQuestionPastMatch() async throws {
        let display = try await ownDisplay(offset: "place()")
        let desktop = display.fixture.desktop, settings = desktop.settings
        let confirmation = settings.formulaConfirmation
        confirmation.canPresent = { true }
        let shared = desktop.sharedValues(on: display.target)
        let next = settings.gaps.size + 1
        withObservationTracking { _ = confirmation.question } onChange: {
            Task { @MainActor in
                if let question = confirmation.question { confirmation.answer(question.id, replace: true) }
            }
        }
        settings.gaps.size = next
        let cleared = await desktop.clearSharedValues(shared)
        XCTAssertTrue(cleared)
        XCTAssertTrue(shared.read().isEmpty)
        XCTAssertEqual(settings.gaps.size, next)
    }
}
