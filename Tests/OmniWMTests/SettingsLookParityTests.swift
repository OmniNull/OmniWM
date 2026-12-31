// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class SettingsLookParityTests: XCTestCase {
    func testClickingTheEdgeIsAvailableEvenWithoutHoverFocus() {
        let fixture = SettingsControlFixture(prefix: "SettingsLook")
        defer { fixture.close() }
        let focus = fixture.settings.focus
        let context = fixture.context()
        focus.edgeNavigationEnabled = true
        for follows in [true, false] {
            focus.followsMouse = follows
            for fullyVisible in [true, false] {
                focus.followsMouseOnlyFullyVisible = fullyVisible
                XCTAssertTrue(context.isRelevant(.mouseEdge))
                XCTAssertEqual(context.isRelevant(.mouseEdgeTime), follows && !fullyVisible)
                XCTAssertEqual(context.isActive(.mouseRaise), follows)
            }
        }
    }

    func testGesturesCanBeConfiguredBeforeEnablingThem() {
        let fixture = SettingsControlFixture(prefix: "SettingsLook")
        defer { fixture.close() }
        let gestures = fixture.settings.gestures
        gestures.scrollEnabled = false
        gestures.workspaceSwipeEnabled = false
        gestures.windowMoveEnabled = false
        gestures.windowResizeEnabled = false
        let context = fixture.context()
        for key in TrackpadSettingsPage.groups.flatMap(\.keys) {
            XCTAssertTrue(context.isRelevant(key), key.rawValue)
            XCTAssertTrue(context.isActive(key), key.rawValue)
        }
    }

    func testUndoRestoresMissingBorderEffects() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsLook")
        defer { fixture.close() }
        let context = fixture.context()
        let borders = fixture.settings.borders
        borders.glow = nil
        borders.gradient = nil
        guard case let .toggle(glow) = context.value(of: .glowOn),
              case let .choice(style, labels) = context.value(of: .borderStyle)
        else { return XCTFail("Missing border effects") }
        context.choose(true, in: glow)
        context.choose(try XCTUnwrap(labels.firstIndex(of: "Gradient")), in: style)
        XCTAssertEqual(borders.glow?.enabled, true)
        XCTAssertEqual(borders.gradient?.enabled, true)
        fixture.undo.undo()
        XCTAssertNil(borders.gradient)
        fixture.undo.undo()
        XCTAssertNil(borders.glow)
    }

    func testUndoRestoresAnAbsentDisplaysDimmingRow() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsLook")
        defer { fixture.close() }
        let context = fixture.context()
        let borders = fixture.settings.borders
        let saved = MonitorBorderSettings(monitorName: "Away", inactiveWindowDimming: false)
        borders.monitorOverrides = [saved]
        let choices = MonitorOverrideTarget.choices(monitors: fixture.monitors, layers: [borders.monitorOverrides])
        let display = try XCTUnwrap(choices.first { $0.monitor == nil })
        context.choose(true, in: context.dimming(on: display))
        XCTAssertTrue(borders.monitorOverrides.isEmpty)
        fixture.undo.undo()
        XCTAssertEqual(borders.monitorOverrides, [saved])
    }
}
