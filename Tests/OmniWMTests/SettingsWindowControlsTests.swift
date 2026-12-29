// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Observation
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class SettingsWindowControlsTests: XCTestCase {
    @Observable
    final class Scope {
        var target: MonitorOverrideTarget?
    }

    private struct Page: View {
        let key: SettingsControlKey
        let fixture: SettingsControlFixture
        let scope: Scope

        var body: some View {
            SettingsControlView(key: key, context: fixture.context(scope.target))
        }
    }

    func testCustomDimensionsAcceptFractionalPointsBeyondARegularDisplay() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsWindowControls")
        defer { fixture.close() }
        let original = SingleWindowFit(mode: .custom)
        fixture.settings.niri.singleWindowFit = original
        let host = SettingsControlHost(Page(key: .oneWindow, fixture: fixture, scope: Scope()))
        defer { host.close() }
        let width = try XCTUnwrap(host.numberFields.first)
        let input = original.width * 12 + 0.5
        try host.type(input.formatted(.number.grouping(.never)), into: width)
        host.finishTyping()
        XCTAssertEqual(fixture.settings.niri.singleWindowFit.width, input)
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.niri.singleWindowFit, original)
        let oversized = SingleWindowFit(mode: .custom, width: Double(Int.max))
        XCTAssertFalse(oversized.shortLabel.isEmpty)
    }

    func testAnotherChoiceSticksWhenANumberFieldGivesUpTheCursorAfterIt() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsWindowControls")
        defer { fixture.close() }
        let settings = fixture.settings
        for mode in SingleWindowFit.niriModes where mode != .custom {
            settings.niri.singleWindowFit = SingleWindowFit(mode: .custom, width: 1200, height: 900)
            let host = SettingsControlHost(Page(key: .oneWindow, fixture: fixture, scope: Scope()))
            defer { host.close() }
            let field = try XCTUnwrap(host.numberFields.last)
            try host.type("950", into: field)
            settings.niri.singleWindowFit.mode = mode
            host.finishTyping()
            XCTAssertEqual(settings.niri.singleWindowFit.mode, mode)
            XCTAssertFalse(host.numberFields.contains(field))
        }
    }

    func testAValueBetweenTheStepsStaysWhenItsFieldIsOnlyVisited() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsWindowControls")
        defer { fixture.close() }
        let gaps = fixture.settings.gaps
        gaps.size = 8.5
        let host = SettingsControlHost(Page(key: .space, fixture: fixture, scope: Scope()))
        defer { host.close() }
        let field = try XCTUnwrap(host.numberFields.first)
        try host.type(field.stringValue, into: field)
        host.finishTyping()
        XCTAssertEqual(gaps.size, 8.5)
        XCTAssertNil(fixture.undo.current)
    }

    func testTheOnlyDisplayGetsItsSplitSpaceDirectly() throws {
        for displays in [["Desk"], ["Desk", "Side"]] {
            let fixture = SettingsControlFixture(prefix: "SettingsWindowControls", displays: displays)
            defer { fixture.close() }
            let dwindle = fixture.settings.dwindle
            dwindle.useGlobalGaps = false
            let host = SettingsControlHost(Page(key: .splitSpace, fixture: fixture, scope: Scope()))
            defer { host.close() }
            guard displays.count == 1 else {
                XCTAssertTrue(host.numberFields.isEmpty)
                continue
            }
            let typed = fixture.settings.gaps.size + 1
            try host.type(typed.formatted(), into: XCTUnwrap(host.numberFields.first))
            host.finishTyping()
            XCTAssertEqual(dwindle.monitorOverrides.map(\.innerGap), [typed])
            XCTAssertEqual(dwindle.monitorOverrides.map(\.monitorDisplayUUID), fixture.monitors.map(\.displayUUID))
        }
    }

    func testOffRemembersHowManyColumnsThereWere() {
        var columns = SettingsVisibleColumns(count: 2, fits: false)
        XCTAssertEqual(columns.shown, 0)
        columns.shown = 4
        XCTAssertEqual(columns, SettingsVisibleColumns(count: 4, fits: true))
        columns.shown = 0
        XCTAssertEqual(columns, SettingsVisibleColumns(count: 4, fits: false))
    }

    func testAWidthByItselfFollowsTheEngine() {
        let fixture = SettingsControlFixture(prefix: "SettingsWindowControls")
        defer { fixture.close() }
        let niri = fixture.settings.niri
        niri.visibleContainerCount = 4
        niri.fitToVisibleContainerCount = true
        XCTAssertEqual(niri.automaticShare(niri.resolved(override: nil)), 1 / Double(niri.visibleContainerCount))
        niri.fitToVisibleContainerCount = false
        XCTAssertEqual(niri.automaticShare(niri.resolved(override: nil)), niri.containerPrimarySpanPresets[0])
    }

    func testEveryChangeOfTheWidthsReachesTheLayoutAtOnce() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsWindowControls")
        defer { fixture.close() }
        let niri = fixture.settings.niri
        fixture.controller.enableNiriLayout()
        let engine = try XCTUnwrap(fixture.controller.niriEngine)
        let control = SettingsWidths(context: fixture.context())
        let original = niri.containerPrimarySpanPresets
        func check() {
            XCTAssertEqual(engine.presetContainerPrimarySpans, niri.containerPrimarySpanPresets.map { .proportion($0) })
        }
        control.add()
        XCTAssertEqual(niri.containerPrimarySpanPresets.count, original.count + 1)
        check()
        control.remove(0)
        XCTAssertEqual(niri.containerPrimarySpanPresets.count, original.count)
        check()
        fixture.undo.undo()
        check()
        fixture.undo.undo()
        XCTAssertEqual(niri.containerPrimarySpanPresets, original)
        check()
    }

    func testARemovedWidthTakesItsUnfinishedNumberAlong() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsWindowControls")
        defer { fixture.close() }
        let niri = fixture.settings.niri
        niri.containerPrimarySpanPresets = [0.25, 0.5, 0.75]
        let host = SettingsControlHost(Page(key: .widthPresets, fixture: fixture, scope: Scope()))
        defer { host.close() }
        XCTAssertEqual(host.numberFields.count, niri.containerPrimarySpanPresets.count)
        try host.type("90", into: XCTUnwrap(host.numberFields.last))
        niri.containerPrimarySpanPresets.removeLast()
        host.finishTyping()
        XCTAssertEqual(niri.containerPrimarySpanPresets, [0.25, 0.5])
        try host.type("40", into: XCTUnwrap(host.numberFields.first))
        host.finishTyping()
        XCTAssertEqual(niri.containerPrimarySpanPresets, [0.4, 0.5])
    }

    func testANumberTypedForOneDisplayNeverReachesAnother() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsWindowControls", displays: ["Desk", "Side"])
        defer { fixture.close() }
        let gaps = fixture.settings.gaps
        let shared = gaps.size
        let scope = Scope()
        scope.target = .connected(fixture.monitors[0])
        let host = SettingsControlHost(Page(key: .space, fixture: fixture, scope: scope))
        defer { host.close() }
        let typed = shared + 5
        try host.type(typed.formatted(), into: XCTUnwrap(host.numberFields.first))
        scope.target = .connected(fixture.monitors[1])
        host.finishTyping()
        XCTAssertNil(gaps.settings(for: fixture.monitors[1]))
        XCTAssertEqual(gaps.size, shared)
        XCTAssertTrue([nil, typed].contains(gaps.settings(for: fixture.monitors[0])?.innerGap))
        try host.type(typed.formatted(), into: XCTUnwrap(host.numberFields.first))
        host.finishTyping()
        XCTAssertEqual(gaps.settings(for: fixture.monitors[1])?.innerGap, typed)
        XCTAssertEqual(gaps.size, shared)
    }

    func testEveryControlDrawsForAllDisplaysAndForOne() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsWindowControls")
        defer { fixture.close() }
        let width = SettingsGrid.narrowestColumn * 2
        for key in SettingsControlKey.allCases {
            for target in [nil, MonitorOverrideTarget.connected(fixture.monitors[0])] {
                let context = fixture.context(target)
                let host = NSHostingController(rootView: SettingsControlView(key: key, context: context))
                let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
                XCTAssertLessThanOrEqual(size.width, width, "\(key)")
                if !key.needsDisplay { XCTAssertGreaterThan(size.height, 0, "\(key)") }
            }
        }
    }
}
