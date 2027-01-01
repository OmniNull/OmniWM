// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class SystemStatsSamplerTests: XCTestCase {
    @MainActor
    func testTheFeedDeliversDiskUsageAndTotal() async {
        final class Latest {
            var data: ShellWidgetData?
        }
        let latest = Latest()
        let (changes, changed) = boundedChanges()
        let feed = ShellDataFeed(deliver: {
            latest.data = $0
            changed.yield()
        })
        defer { feed.stop() }
        feed.start()
        let keys = ShellDataKey.disk.bit | ShellDataKey.system.bit
        feed.setDemand(keys, cadence: .of([(keys, nil)]))
        await changes.wait { latest.data?.disk != nil && (latest.data?.system?.diskTotal ?? 0) > 0 }
        XCTAssertNotNil(latest.data?.disk)
        XCTAssertGreaterThan(latest.data?.system?.diskTotal ?? 0, 0)
    }

    func testFreeDiskSpaceFallsBackWhenMacOSReportsNothingToClear() {
        func free(_ plain: Int?, clearing: Int64?, of total: Int? = 100) -> Int64? {
            let disk = SystemStatsSampler.diskUsage(total: total, free: plain, freeWithClearing: clearing)
            return disk.total > 0 ? disk.total - disk.used : nil
        }
        XCTAssertEqual(free(30, clearing: 40), 40)
        XCTAssertEqual(free(30, clearing: 0), 30)
        XCTAssertEqual(free(30, clearing: nil), 30)
        XCTAssertEqual(free(0, clearing: 0), 0)
        XCTAssertEqual(free(30, clearing: 120), 100)
        XCTAssertNil(free(nil, clearing: nil))
        XCTAssertNil(free(30, clearing: 40, of: nil))
    }

    @MainActor
    func testTheFeedKeepsANetworkHistoryOnlyWhileAWidgetReadsIt() async {
        final class Latest {
            var data: ShellWidgetData?
        }
        let latest = Latest()
        let (changes, changed) = boundedChanges()
        let feed = ShellDataFeed(deliver: {
            latest.data = $0
            changed.yield()
        })
        defer { feed.stop() }
        feed.start()
        let keys = ShellDataKey.networkHistory.bit
        feed.setDemand(keys, cadence: .of([(keys, 0.1)]))
        await changes.wait { (latest.data?.networkHistory?.down.count ?? 0) >= 2 }
        XCTAssertGreaterThan(latest.data?.networkHistory?.received ?? 0, 0)
        XCTAssertEqual(latest.data?.networkHistory?.up.count, latest.data?.networkHistory?.down.count)
        XCTAssertNil(latest.data?.network)
        let clock = ShellDataKey.clock.bit
        feed.setDemand(clock, cadence: .of([(clock, nil)]))
        XCTAssertNil(feed.current.networkHistory)

        var history = ShellNetworkHistory()
        for value in 0 ..< 40 {
            history.append(ShellNetworkRate(down: Double(value), up: 1))
        }
        XCTAssertEqual(history.down.count, ShellNetworkHistory.length)
        XCTAssertEqual(history.down.first, 9)
        XCTAssertEqual(history.down.last, 39)
    }

    func testBatteryDetailsAndUptimeLowerBound() {
        var power = ShellPower()
        power.describe([
            "CycleCount": 120,
            "AppleRawMaxCapacity": 4500,
            "DesignCapacity": 5000,
            "Temperature": 3050,
            "Voltage": 12500,
            "InstantAmperage": -1200,
            "AdapterDetails": ["Watts": 96]
        ])
        XCTAssertEqual(power.cycles, 120)
        XCTAssertEqual(power.health, 90)
        XCTAssertEqual(power.temperature, 30.5)
        XCTAssertEqual(power.watts, -15)
        XCTAssertEqual(power.adapter, 96)

        var empty = ShellPower()
        empty.describe(["AdapterDetails": ["FamilyCode": 0]])
        XCTAssertNil(empty.cycles)
        XCTAssertNil(empty.health)
        XCTAssertNil(empty.watts)
        XCTAssertNil(empty.adapter)

        XCTAssertGreaterThanOrEqual(SystemStatsSampler.uptime(), ProcessInfo.processInfo.systemUptime - 1)
    }

    func testCPUMeterMeasuresOverAtLeastHalfASecond() {
        var meter = CPUMeter()
        XCTAssertTrue(meter.isDue(at: 10))
        XCTAssertNil(meter.usage(of: CPUTicks(busy: 100, idle: 100), at: 10))
        XCTAssertFalse(meter.isDue(at: 10.01))
        XCTAssertTrue(meter.isDue(at: 10.5))
        XCTAssertEqual(meter.usage(of: CPUTicks(busy: 150, idle: 150), at: 10.5), 0.5)
        meter.reset()
        XCTAssertTrue(meter.isDue(at: 10.6))
        XCTAssertNil(meter.usage(of: CPUTicks(busy: 400, idle: 150), at: 10.6))
    }

    func testCPUUsageFromTickDeltas() {
        let cases: [(label: String, previous: CPUTicks?, current: CPUTicks?, expected: Double?)] = [
            ("delta", CPUTicks(busy: 1000, idle: 3000), CPUTicks(busy: 1300, idle: 3900), 0.25),
            ("no previous", nil, CPUTicks(busy: 1, idle: 1), nil),
            ("no current", CPUTicks(busy: 1, idle: 1), nil, nil),
            ("zero delta", CPUTicks(busy: 500, idle: 500), CPUTicks(busy: 500, idle: 500), nil)
        ]
        for row in cases {
            XCTAssertEqual(
                SystemStatsSampler.cpuUsage(previous: row.previous, current: row.current),
                row.expected,
                row.label
            )
        }
    }

    func testGPUUtilizationReadsOnlyThePerformanceStatisticsProperty() {
        let key = "Device Utilization %"
        let percent = 37.0
        let above = 150.0
        let below = -5.0
        let rows: [(stats: [String: Any], expected: Double?)] = [
            ([key: percent], percent / 100),
            ([key: above], 1),
            ([key: below], 0),
            ([key: "\(percent)"], nil),
            (["Renderer Utilization %": percent], nil)
        ]
        for (index, row) in rows.enumerated() {
            let legacy = (row.stats[key] as? NSNumber).map { min(max($0.doubleValue / 100, 0), 1) }
            XCTAssertEqual(legacy, row.expected, "row \(index)")
            XCTAssertEqual(
                SystemStatsSampler.gpuUtilization(in: row.stats as CFDictionary),
                row.expected,
                "row \(index)"
            )
        }
        XCTAssertEqual(SystemStatsSampler.gpuUtilization() == nil, Self.legacyGPUUtilization() == nil)
    }

    private static func legacyGPUUtilization() -> Double? {
        var iterator = io_iterator_t(0)
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator)
            == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var properties: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dictionary = properties?.takeRetainedValue() as? [String: Any],
                  let stats = dictionary["PerformanceStatistics"] as? [String: Any],
                  let utilization = (stats["Device Utilization %"] as? NSNumber)?.doubleValue
            else { continue }
            return min(max(utilization / 100, 0), 1)
        }
        return nil
    }

    func testMemoryUsedFormula() {
        XCTAssertEqual(
            SystemStatsSampler.memoryUsed(activePages: 100, wiredPages: 50, compressedPages: 25, pageSize: 16384),
            175 * 16384
        )
    }

    func testMemoryPressureMapping() {
        XCTAssertEqual(SystemStatsSampler.pressureLevel(fromSysctlValue: 1), .normal)
        XCTAssertEqual(SystemStatsSampler.pressureLevel(fromSysctlValue: 2), .warning)
        XCTAssertEqual(SystemStatsSampler.pressureLevel(fromSysctlValue: 4), .critical)
        XCTAssertNil(SystemStatsSampler.pressureLevel(fromSysctlValue: 0))
        XCTAssertNil(SystemStatsSampler.pressureLevel(fromSysctlValue: 3))
        XCTAssertNil(SystemStatsSampler.pressureLevel(fromSysctlValue: -1))
        XCTAssertNil(SystemStatsSampler.pressureLevel(fromSysctlValue: nil))
    }
}
