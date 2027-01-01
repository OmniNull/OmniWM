// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class SettingsDisplayUndoTests: XCTestCase {
    private func fixture() -> SettingsControlFixture {
        let fixture = SettingsControlFixture(prefix: "SettingsDisplayUndo", displays: ["Desk", "Side"])
        addTeardownBlock { @MainActor in fixture.close() }
        return fixture
    }

    func testUndoEnablingACustomMapRemovesOnlyTheNewArrangement() throws {
        let fixture = fixture()
        let settings = fixture.settings.monitors
        let context = fixture.context()
        let first = try XCTUnwrap(fixture.monitors.first)
        settings.storeRoutingLayout(MonitorRouting.seedLayout(from: [first]), for: [first])
        let before = settings.export()
        context.choose(true, in: context.customMap { fixture.monitors })
        XCTAssertEqual(settings.routingMode, .custom)
        XCTAssertNotNil(MonitorRouting.exactArrangementIndex(for: fixture.monitors, in: settings.arrangements))
        fixture.undo.undo()
        XCTAssertEqual(settings.export(), before)
    }

    func testUndoDisablingACustomMapDoesNotSeedOneForTheConnectedDisplays() {
        let fixture = fixture()
        let context = fixture.context()
        let settings = fixture.settings.monitors
        settings.routingMode = .custom
        let before = settings.export()
        context.choose(false, in: context.customMap { fixture.monitors })
        XCTAssertEqual(settings.routingMode, .macOS)
        fixture.undo.undo()
        XCTAssertEqual(settings.export(), before)
    }

    func testUndoOrientationRestoresTheSessionRowAlongsideThePersistentOne() throws {
        let fixture = fixture()
        let context = fixture.context()
        let settings = fixture.settings.monitors
        let displays = SettingsDisplays(monitors: fixture.monitors, settings: fixture.settings)
        let side = try XCTUnwrap(fixture.monitors.last)
        let session = MonitorOrientationSettings(
            monitorName: side.name, monitorDisplayId: side.displayId, orientation: .horizontal
        )
        var permanent = session
        permanent.monitorDisplayUUID = try XCTUnwrap(side.displayUUID)
        let before = [session, permanent]
        settings.orientationOverrides = before
        context.choose(.vertical, in: displays.direction(of: side, in: context))
        XCTAssertEqual(settings.effectiveOrientation(for: side), .vertical)
        fixture.undo.undo()
        XCTAssertEqual(settings.orientationOverrides, before)
    }
}
