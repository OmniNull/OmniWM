// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class InactiveWindowDimmingSettingsTests: XCTestCase {
    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("InactiveWindowDimmingSettingsTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func monitor(_ displayId: CGDirectDisplayID) -> Monitor {
        let frame = CGRect(origin: .zero, size: CGSize(width: 1600, height: 1000))
        return Monitor(
            id: .init(displayId: displayId), displayId: displayId, frame: frame, visibleFrame: frame,
            hasNotch: false, name: "Display \(displayId)", displayUUID: UUID().uuidString
        )
    }

    func testDimmingDefaultsOffTowardDarkAndRoundTripsThroughLuau() throws {
        let defaults = try XCTUnwrap(SettingsExport.defaults().borders.inactiveWindowDimming)
        XCTAssertFalse(defaults.enabled)
        XCTAssertEqual(defaults.direction, .dark)
        var export = SettingsExport.defaults()
        let custom = InactiveWindowDimming(
            enabled: true, direction: .light, strength: InactiveWindowDimming.strengthRange.upperBound
        )
        export.borders.inactiveWindowDimming = custom

        let data = try SettingsLuauDocument.initialSource(export)

        XCTAssertNotNil(try SettingsLuauFixture.fields(in: data)["borders"]?["inactiveWindowDimming"])
        XCTAssertEqual(try SettingsLuauFixture.decode(data).borders.inactiveWindowDimming, custom)
    }

    func testPartialDimmingTableTakesTheOtherValuesFromDefaults() throws {
        var root = try SettingsLuauValue.record(SettingsLuauFixture.fields())
        root.set(.record(["enabled": .boolean(true)]), at: ["borders", "inactiveWindowDimming"][...])
        guard case let .record(fields) = root else { return XCTFail("Expected a settings record") }

        let decoded = try XCTUnwrap(
            SettingsLuauFixture.decode(SettingsLuauFixture.source(fields)).borders.inactiveWindowDimming
        )

        var expected = InactiveWindowDimming.default
        expected.enabled = true
        XCTAssertEqual(decoded, expected)
    }

    func testStrengthIsClampedAndNonFiniteValuesKeepThePreviousStrength() {
        let settings = BorderSettings()
        let range = InactiveWindowDimming.strengthRange
        var values = SettingsExport.Borders.defaults()
        let kept = (range.lowerBound + range.upperBound) / 2

        values.inactiveWindowDimming?.strength = range.upperBound.nextUp
        settings.apply(values)
        XCTAssertEqual(settings.inactiveWindowDimming.strength, range.upperBound)
        values.inactiveWindowDimming?.strength = range.lowerBound.nextDown
        settings.apply(values)
        XCTAssertEqual(settings.inactiveWindowDimming.strength, range.lowerBound)
        values.inactiveWindowDimming?.strength = kept
        settings.apply(values)
        values.inactiveWindowDimming?.strength = .nan
        settings.apply(values)
        XCTAssertEqual(settings.inactiveWindowDimming.strength, kept)
        values.inactiveWindowDimming = nil
        settings.apply(values)
        XCTAssertEqual(settings.inactiveWindowDimming, .default)
    }

    func testDisplayOverridesRoundTripAndRowsWithoutOverridesAreDropped() throws {
        let display = monitor(916_001)
        let row = MonitorBorderSettings(
            monitorName: display.name, monitorDisplayUUID: display.displayUUID, inactiveWindowDimming: false
        )
        var export = SettingsExport.defaults()
        export.monitorBorderSettings = [row, MonitorBorderSettings(monitorName: display.name)]

        let data = try SettingsLuauDocument.initialSource(export)
        XCTAssertEqual(try SettingsLuauFixture.decode(data).monitorBorderSettings, export.monitorBorderSettings)

        let directory = temporaryDirectory()
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: directory.appendingPathComponent("config", isDirectory: true),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: RuntimeStateStore(
                directory: directory.appendingPathComponent("state", isDirectory: true),
                deferSaves: false
            ),
            autosaveEnabled: false
        )
        settings.applyExport(export)
        XCTAssertEqual(settings.borders.monitorOverrides, [row])
        XCTAssertEqual(settings.toExport().monitorBorderSettings, [row])
    }

    func testDisplayOverridesResolvePerDisplay() {
        let excluded = monitor(916_001)
        let other = monitor(916_002)
        var enabled = InactiveWindowDimming.default
        enabled.enabled = true
        let exclusion = InactiveDimmingConfiguration(
            dimming: enabled,
            monitorOverrides: [MonitorBorderSettings(
                monitorName: excluded.name, monitorDisplayUUID: excluded.displayUUID, inactiveWindowDimming: false
            )]
        )
        XCTAssertFalse(exclusion.dims(on: excluded))
        XCTAssertTrue(exclusion.dims(on: other))
        XCTAssertTrue(exclusion.dimsAnyDisplay)

        let included = [MonitorBorderSettings(
            monitorName: other.name, monitorDisplayUUID: other.displayUUID, inactiveWindowDimming: true
        )]
        let globalOff = InactiveDimmingConfiguration(dimming: .default, monitorOverrides: included)
        XCTAssertFalse(globalOff.dims(on: other))
        XCTAssertFalse(globalOff.dims(on: excluded))
        XCTAssertFalse(globalOff.dimsAnyDisplay)

        let globalOn = InactiveDimmingConfiguration(dimming: enabled, monitorOverrides: included)
        XCTAssertTrue(globalOn.dims(on: other))
        XCTAssertTrue(globalOn.dims(on: excluded))
        XCTAssertTrue(globalOn.dimsAnyDisplay)

        var transparent = enabled
        transparent.strength = InactiveWindowDimming.strengthRange.lowerBound
        XCTAssertFalse(InactiveDimmingConfiguration(dimming: transparent).dimsAnyDisplay)
        XCTAssertFalse(InactiveDimmingConfiguration(dimming: .default).dimsAnyDisplay)
    }

    func testDisplaySwitchStoresOnlyAnExclusionAndForgetsItWhenTurnedBackOn() throws {
        let borders = BorderSettings()
        borders.inactiveWindowDimming.enabled = true
        let connected = monitor(916_001)
        let display = MonitorOverrideTarget.connected(connected)
        XCTAssertTrue(borders.dimsInactiveWindows(on: display))

        borders.setDimsInactiveWindows(false, on: display)
        XCTAssertFalse(borders.dimsInactiveWindows(on: display))
        XCTAssertEqual(borders.monitorOverrides.map(\.inactiveWindowDimming), [false])
        XCTAssertFalse(InactiveDimmingConfiguration(borders).dims(on: connected))

        borders.setDimsInactiveWindows(true, on: display)
        XCTAssertTrue(borders.dimsInactiveWindows(on: display))
        XCTAssertEqual(borders.monitorOverrides, [])
        XCTAssertTrue(InactiveDimmingConfiguration(borders).dims(on: connected))

        let gone = monitor(916_002)
        borders.monitorOverrides = [MonitorBorderSettings(
            monitorName: gone.name, monitorDisplayUUID: gone.displayUUID, inactiveWindowDimming: false
        )]
        let saved = try XCTUnwrap(
            MonitorOverrideTarget.choices(monitors: [connected], layers: [borders.monitorOverrides]).last
        )
        XCTAssertNil(saved.monitor)
        XCTAssertFalse(borders.dimsInactiveWindows(on: saved))
        borders.setDimsInactiveWindows(true, on: saved)
        XCTAssertEqual(borders.monitorOverrides, [])
    }

    func testRecoveryRecordsPersistAcrossLaunches() {
        let directory = temporaryDirectory()
        let store = RuntimeStateStore(directory: directory, deferSaves: false)
        let records = [InactiveDimmingRecord(windowId: 916_101, pid: 916_102, start: 916_103)]

        store.inactiveDimmingRecords = records

        XCTAssertGreaterThanOrEqual(store.persistedRevision, store.latestRevision)
        XCTAssertEqual(RuntimeStateStore(directory: directory, deferSaves: false).inactiveDimmingRecords, records)
    }
}
