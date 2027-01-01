// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class SettingsUndoTests: XCTestCase {
    func testUndoNamesTheLastChangeAndTakesItBack() {
        let fixture = SettingsControlFixture(prefix: "SettingsUndo")
        defer { fixture.close() }
        let original = fixture.settings.gaps.size
        XCTAssertNil(fixture.undo.current)
        fixture.setSpace(original)
        XCTAssertNil(fixture.undo.current)
        fixture.setSpace(original + 1)
        XCTAssertEqual(fixture.undo.current?.name, SettingsControlKey.space.info.undo)
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.gaps.size, original)
        XCTAssertEqual(fixture.controller.workspaceManager.gaps, original)
        XCTAssertNil(fixture.undo.current)
    }

    func testOneDragIsOneStep() {
        let fixture = SettingsControlFixture(prefix: "SettingsUndo")
        defer { fixture.close() }
        let original = fixture.settings.gaps.size
        fixture.context().begin(fixture.space())
        for offset in 1 ... 5 {
            fixture.setSpace(original + Double(offset))
            XCTAssertEqual(fixture.undo.name, SettingsControlKey.space.info.undo)
        }
        fixture.undo.end()
        XCTAssertEqual(fixture.undo.name, fixture.undo.current?.name)
        XCTAssertEqual(fixture.settings.gaps.size, original + 5)
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.gaps.size, original)
        XCTAssertNil(fixture.undo.current)
    }

    func testAStepIsSkippedOnceSomethingElseChangedItsValue() {
        let fixture = SettingsControlFixture(prefix: "SettingsUndo")
        defer { fixture.close() }
        let settings = fixture.settings
        let space = settings.gaps.size
        let loop = settings.niri.infiniteLoop
        let field = fixture.loop()
        fixture.context().withUndoName("Loop").change(field) { field.write(!loop) }
        fixture.setSpace(space + 1)
        settings.gaps.size = space + 2
        XCTAssertEqual(fixture.undo.current?.name, "Loop")
        fixture.undo.undo()
        XCTAssertEqual(settings.gaps.size, space + 2)
        XCTAssertEqual(settings.niri.infiniteLoop, loop)
        XCTAssertNil(fixture.undo.current)
    }

    func testAChangeFromOutsideDuringADragIsNotRecordedAsYours() {
        let fixture = SettingsControlFixture(prefix: "SettingsUndo")
        defer { fixture.close() }
        let settings = fixture.settings
        let original = settings.gaps.size
        fixture.context().begin(fixture.space())
        settings.gaps.size = original + 4
        fixture.undo.end()
        XCTAssertNil(fixture.undo.current)

        fixture.context().begin(fixture.space())
        fixture.setSpace(original + 1)
        settings.gaps.size = original + 6
        fixture.undo.end()
        XCTAssertNil(fixture.undo.current)
        fixture.undo.undo()
        XCTAssertEqual(settings.gaps.size, original + 6)
    }

    func testAnOutsideChangeInTheMiddleOfADragSurvivesUndo() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsUndo")
        defer { fixture.close() }
        let settings = fixture.settings
        let target = MonitorOverrideTarget.connected(fixture.monitors[0])
        let shared = settings.gaps.size
        fixture.context(target).begin(fixture.space(target))
        fixture.setSpace(shared + 1, on: target)
        settings.gaps.monitorOverrides[0].outerGapTop = settings.gaps.outerGapTop + 5
        let outside = settings.gaps.monitorOverrides
        fixture.setSpace(shared + 2, on: target)
        fixture.undo.end()
        XCTAssertEqual(settings.gaps.monitorOverrides[0].innerGap, shared + 2)
        fixture.undo.undo()
        XCTAssertEqual(settings.gaps.monitorOverrides, outside)
        fixture.undo.undo()
        XCTAssertEqual(settings.gaps.monitorOverrides, outside)
    }

    func testAMovementFromCodeWaitsForTheAnswer() throws {
        let root = TestTemporaryDirectory.makeProcessScoped(prefix: "SettingsUndo")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let storage = SettingsFilePersistence(directory: root, startWatching: false, deferSaves: false)
        try Data("local feel = \"gentle\"\nreturn { general = { animationFeel = feel } }\n".utf8)
            .write(to: storage.fileURL)
        let settings = SettingsStore(persistence: storage, runtimeState: RuntimeStateStore(directory: root))
        storage.confirmation.canPresent = { true }
        let controller = WMController(
            settings: settings, clipboardHistoryDirectory: root.appendingPathComponent("clipboard"),
            diagnosticsDirectory: root.appendingPathComponent("diagnostics"),
            ownedWindowRegistry: OwnedWindowRegistry()
        )
        defer { controller.layoutRefreshController.resetState() }
        controller.setAnimationFeel(settings.animationFeel, persist: false)
        XCTAssertEqual(controller.motionPolicy.animationFeel, .gentle)
        let context = SettingsControlContext(settings: settings, controller: controller, undo: SettingsUndo())
        let field = context.everywhere(
            read: { controller.motionPolicy.animationFeel }, write: { controller.setAnimationFeel($0) },
            field: .init(.generalAnimationFeel)
        )
        context.change(field) { field.write(.crisp) }
        XCTAssertNotNil(storage.confirmation.question)
        XCTAssertEqual(controller.motionPolicy.animationFeel, .gentle)
        XCTAssertNil(context.undo.current)
    }

    func testTwoSavedRowsForOneDisplayComeBackWithUndo() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsUndo")
        defer { fixture.close() }
        let settings = fixture.settings
        let other = MonitorGapSettings(monitorName: "Other", monitorDisplayUUID: UUID().uuidString, outerGapTop: 3)
        for (output, target) in [
            (OutputId(from: fixture.monitors[0]), MonitorOverrideTarget.connected(fixture.monitors[0])),
            (OutputId(displayUUID: UUID().uuidString, name: "Away"), nil)
        ] {
            let rows = [1.0, 2].map { offset in
                MonitorGapSettings(
                    monitorName: output.name, monitorDisplayUUID: output.displayUUID,
                    monitorDisplayId: output.displayId, outerGapLeft: settings.gaps.outerGapLeft + offset
                )
            }
            let saved = [rows[0], other, rows[1]]
            settings.gaps.monitorOverrides = saved
            let target = target ?? SettingsBlockDisplays(
                context: fixture.context(), monitors: fixture.monitors, pinned: []
            ).target(output)
            let value = settings.gaps.size + 1
            fixture.setSpace(value, on: target)
            fixture.setSpace(value + 1, on: target)
            XCTAssertEqual(settings.gaps.monitorOverrides.map(\.innerGap), [value + 1, nil])
            fixture.undo.undo()
            fixture.undo.undo()
            XCTAssertEqual(settings.gaps.monitorOverrides, [rows[0], rows[1], other])
            fixture.context(target).resetDisplay()
            XCTAssertEqual(settings.gaps.monitorOverrides, [other])
            fixture.undo.undo()
            XCTAssertEqual(Set(settings.gaps.monitorOverrides.map(\.id)), Set(saved.map(\.id)))
        }
    }

    func testOnlyTheLatestStepsAreKept() {
        let fixture = SettingsControlFixture(prefix: "SettingsUndo")
        defer { fixture.close() }
        var value = 0
        for _ in 0 ... SettingsUndo.limit {
            fixture.undo.perform("Count", capture: { .capture({ value }) { value = $0 } }) { value += 1 }
        }
        for _ in 0 ..< SettingsUndo.limit { fixture.undo.undo() }
        XCTAssertNil(fixture.undo.current)
        XCTAssertEqual(value, 1)
    }

    func testADisplaysOwnValueComesAndGoesWithoutTouchingTheSharedOne() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsUndo")
        defer { fixture.close() }
        let settings = fixture.settings
        let shared = settings.gaps.size
        let monitor = fixture.monitors[0]
        let target = MonitorOverrideTarget.connected(monitor)
        fixture.setSpace(shared + 3, on: target)
        let row = try XCTUnwrap(settings.gaps.settings(for: monitor))
        XCTAssertEqual(row.innerGap, shared + 3)
        XCTAssertEqual(settings.gaps.size, shared)
        XCTAssertTrue(fixture.space(target).isOwn)
        let reset = try XCTUnwrap(fixture.space(target).reset)
        fixture.context(target).change(fixture.space(target), reset)
        XCTAssertEqual(settings.gaps.monitorOverrides, [])
        XCTAssertFalse(fixture.space(target).isOwn)
        XCTAssertEqual(fixture.space(target).value, shared)
        fixture.undo.undo()
        XCTAssertEqual(settings.gaps.monitorOverrides, [row])
        fixture.undo.undo()
        XCTAssertEqual(settings.gaps.monitorOverrides, [])
        XCTAssertEqual(settings.gaps.size, shared)
    }

    func testChoosingWhatIsAlreadyChosenChangesNothing() {
        let fixture = SettingsControlFixture(prefix: "SettingsUndo")
        defer { fixture.close() }
        let target = MonitorOverrideTarget.connected(fixture.monitors[0])
        let field = fixture.loop(target)
        fixture.context(target).choose(field.value, in: field)
        XCTAssertEqual(fixture.settings.niri.monitorOverrides, [])
        XCTAssertNil(fixture.undo.current)
        fixture.context(target).choose(!field.value, in: field)
        XCTAssertEqual(fixture.settings.niri.monitorOverrides.count, 1)
        XCTAssertNotNil(fixture.undo.current)
    }

    func testUndoLeavesALaterChangeOfTheSameDisplayAlone() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsUndo")
        defer { fixture.close() }
        let settings = fixture.settings
        fixture.setSpace(settings.gaps.size + 1, on: .connected(fixture.monitors[0]))
        settings.gaps.monitorOverrides[0].outerGapTop = settings.gaps.outerGapTop + 1
        let rows = settings.gaps.monitorOverrides
        XCTAssertNil(fixture.undo.current)
        fixture.undo.undo()
        XCTAssertEqual(settings.gaps.monitorOverrides, rows)
    }

    func testADisplayThatIsNotConnectedKeepsOneFullRow() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsUndo")
        defer { fixture.close() }
        let settings = fixture.settings
        var saved = MonitorGapSettings(monitorName: "Away")
        saved.monitorDisplayUUID = UUID().uuidString
        saved.monitorDisplayId = 114_200
        saved.innerGap = settings.gaps.size + 1
        settings.gaps.monitorOverrides = [saved]
        let target = try XCTUnwrap(
            MonitorOverrideTarget.layoutChoices(monitors: fixture.monitors, settings: settings).last
        )
        XCTAssertNil(target.monitor)
        let field = fixture.loop(target)
        XCTAssertTrue(field.isAvailable)
        for value in [!field.value, field.value, !field.value] {
            let field = fixture.loop(target)
            fixture.context(target).change(field) { field.write(value) }
        }
        XCTAssertEqual(settings.niri.monitorOverrides.count, 1)
        let row = try XCTUnwrap(settings.niri.monitorOverrides.first)
        XCTAssertEqual(OutputId(override: row), OutputId(override: saved))
        XCTAssertEqual(row.monitorDisplayId, saved.monitorDisplayId)
        XCTAssertEqual(row.monitorName, saved.monitorName)
        XCTAssertEqual(MonitorOverrideTarget.layoutChoices(monitors: fixture.monitors, settings: settings).count, 2)
    }

    func testForgettingADisplayCanBeTakenBack() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsUndo")
        defer { fixture.close() }
        let settings = fixture.settings
        var saved = MonitorGapSettings(monitorName: "Away")
        saved.monitorDisplayUUID = UUID().uuidString
        saved.innerGap = settings.gaps.size + 1
        settings.gaps.monitorOverrides = [saved]
        var target = try XCTUnwrap(
            MonitorOverrideTarget.layoutChoices(monitors: fixture.monitors, settings: settings).last
        )
        fixture.loop(target).write(true)
        let rows = fixture.context().rows(of: target)
        XCTAssertEqual(rows.gaps, [saved])
        XCTAssertEqual(rows.niri.count, 1)
        fixture.context(target).resetDisplay()
        XCTAssertEqual(fixture.context().rows(of: target), SettingsDisplayRows())
        XCTAssertEqual(
            MonitorOverrideTarget.layoutChoices(monitors: fixture.monitors, settings: settings).map(\.monitor?.id),
            fixture.monitors.map(\.id)
        )
        fixture.undo.undo()
        target = try XCTUnwrap(
            MonitorOverrideTarget.layoutChoices(monitors: fixture.monitors, settings: settings).last
        )
        XCTAssertEqual(fixture.context().rows(of: target), rows)
    }

    func testARowWithoutADisplayCanOnlyBeRemoved() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsUndo")
        defer { fixture.close() }
        let settings = fixture.settings
        var nameless = MonitorGapSettings(monitorName: "Panel")
        nameless.innerGap = settings.gaps.size + 1
        settings.gaps.monitorOverrides = [nameless]
        let target = try XCTUnwrap(
            MonitorOverrideTarget.layoutChoices(monitors: fixture.monitors, settings: settings).last
        )
        XCTAssertFalse(target.isIdentified)
        XCTAssertTrue(fixture.space(target).isAvailable)
        XCTAssertFalse(fixture.loop(target).isAvailable)
        fixture.loop(target).write(true)
        XCTAssertEqual(settings.niri.monitorOverrides, [])
        fixture.context(target).resetDisplay()
        XCTAssertEqual(settings.gaps.monitorOverrides, [])
        fixture.undo.undo()
        XCTAssertEqual(settings.gaps.monitorOverrides, [nameless])
    }

    func testAValueSetByCodeIsNotRecorded() throws {
        let root = TestTemporaryDirectory.makeProcessScoped(prefix: "SettingsUndo")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let storage = SettingsFilePersistence(directory: root, startWatching: false, deferSaves: false)
        try Data("local gap = 4 * 2\nreturn { gaps = { size = gap } }\n".utf8).write(to: storage.fileURL)
        let settings = SettingsStore(persistence: storage, runtimeState: RuntimeStateStore(directory: root))
        let controller = WMController(
            settings: settings, clipboardHistoryDirectory: root.appendingPathComponent("clipboard"),
            diagnosticsDirectory: root.appendingPathComponent("diagnostics"),
            ownedWindowRegistry: OwnedWindowRegistry()
        )
        defer { controller.layoutRefreshController.resetState() }
        let undo = SettingsUndo()
        let context = SettingsControlContext(settings: settings, controller: controller, undo: undo, undoName: "Space")
        let field = context.everywhere(settings.gaps, \.size, field: .init(.gapsSize))
        XCTAssertTrue(context.isFromCode(field.mark))
        context.begin(field)
        context.change(field) { field.write(field.value + 1) }
        undo.end()
        XCTAssertNil(undo.current)
    }
}
