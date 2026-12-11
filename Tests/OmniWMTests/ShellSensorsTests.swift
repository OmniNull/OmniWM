// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class ShellSensorsTests: XCTestCase {
    private static let fanSpeeds: [(actual: Double, min: Double, max: Double)] = [
        (1_174, 1_000, 3_625),
        (1_176, 1_000, 3_625)
    ]

    private static func fans(_ speeds: [(actual: Double, min: Double, max: Double)]) -> [String: [Double]] {
        var keys: [String: [Double]] = [:]
        for (index, fan) in speeds.enumerated() {
            keys["F\(index)Ac"] = [fan.actual]
            keys["F\(index)Mn"] = [fan.min]
            keys["F\(index)Mx"] = [fan.max]
        }
        return keys
    }

    private static func watts(_ value: Double) -> Double {
        (value * ShellSensorsMeter.wattPrecision).rounded() / ShellSensorsMeter.wattPrecision
    }

    private static func varying(_ base: Double, count: Int) -> [Double] {
        (0 ..< count).map { base + Double($0) / ShellSensorsMeter.wattPrecision }
    }

    private static let discoveryReads = 1

    func testFansAndPowerComeFromKeysLookedUpOnce() throws {
        let samples = 3
        let system = Self.varying(11.178_347, count: Self.discoveryReads + samples)
        let adapter = Self.varying(11.111_216, count: Self.discoveryReads + samples)
        let smc = FixtureSMC(
            floats: Self.fans(Self.fanSpeeds).merging(["PSTR": system, "PDTR": adapter, "PD0R": adapter]) { $1 },
            bytes: ["FNum": UInt8(Self.fanSpeeds.count)]
        )
        var meter = ShellSensorsMeter()
        let first = meter.sample { smc }
        let lookups = smc.lookups
        XCTAssertEqual(first.fanCount, Self.fanSpeeds.count)
        for (index, fan) in Self.fanSpeeds.enumerated() {
            XCTAssertEqual(
                first.fans[index],
                ShellFan(rpm: Float(fan.actual), min: Float(fan.min), max: Float(fan.max))
            )
        }
        for sample in 0 ..< samples {
            let sensors = sample == 0 ? first : meter.sample { smc }
            XCTAssertEqual(sensors.system, Self.watts(system[Self.discoveryReads + sample]))
            XCTAssertEqual(sensors.adapter, Self.watts(adapter[Self.discoveryReads + sample]))
        }
        XCTAssertEqual(smc.lookups, lookups)
        XCTAssertEqual(smc.reads("PD0R"), 1)
        XCTAssertEqual(smc.reads("F0Mn"), 1)
    }

    func testADesktopThatReadsZeroFromPSTRAndPDTRUsesPD0R() {
        let desktop = Self.varying(6.54, count: 2)
        let smc = FixtureSMC(floats: ["PSTR": [0], "PDTR": [0], "PD0R": desktop])
        var meter = ShellSensorsMeter()
        _ = meter.sample { smc }
        let sensors = meter.sample { smc }
        XCTAssertEqual(sensors.system, Self.watts(desktop[1]))
        XCTAssertEqual(sensors.adapter, Self.watts(desktop[1]))
        XCTAssertEqual(sensors.fanCount, 0)
        XCTAssertEqual(smc.reads("PSTR"), 1)
        XCTAssertEqual(smc.reads("PDTR"), 1)
    }

    func testALaptopOnBatteryReadsZeroAdapterPowerWithoutFreezing() {
        let samples = 2 * ShellSensorsMeter.frozenSamples
        let system = Self.varying(8.2, count: Self.discoveryReads + samples)
        let smc = FixtureSMC(floats: ["PSTR": system, "PDTR": [0]])
        var meter = ShellSensorsMeter()
        for sample in 0 ..< samples {
            let sensors = meter.sample { smc }
            XCTAssertEqual(sensors.adapter, 0, "sample \(sample)")
            XCTAssertEqual(sensors.system, Self.watts(system[Self.discoveryReads + sample]), "sample \(sample)")
        }
    }

    func testAFrozenPowerKeyBecomesUnavailableAndIsNotPolled() {
        let stuck = 12.5
        let smc = FixtureSMC(floats: [
            "PSTR": [stuck],
            "PDTR": Self.varying(stuck, count: 3 * ShellSensorsMeter.frozenSamples)
        ])
        var meter = ShellSensorsMeter()
        for _ in 1 ..< ShellSensorsMeter.frozenSamples {
            XCTAssertEqual(meter.sample { smc }.system, stuck)
        }
        XCTAssertNil(meter.sample { smc }.system)
        let reads = smc.reads("PSTR")
        let later = meter.sample { smc }
        XCTAssertNil(later.system)
        XCTAssertNotNil(later.adapter)
        XCTAssertEqual(smc.reads("PSTR"), reads)

        meter.reset()
        XCTAssertEqual(meter.sample { smc }.system, stuck)
    }

    func testMissingKeysAndAMissingSMCReadAsUnavailable() {
        let fan = Self.fanSpeeds[0]
        let smc = FixtureSMC(floats: ["F0Mn": [fan.min], "F0Mx": [fan.max]], bytes: ["FNum": 1])
        var meter = ShellSensorsMeter()
        let sensors = meter.sample { smc }
        XCTAssertEqual(sensors.fanCount, 1)
        XCTAssertEqual(sensors.fans[0], ShellFan(rpm: nil, min: Float(fan.min), max: Float(fan.max)))
        XCTAssertNil(sensors.system)
        XCTAssertNil(sensors.adapter)

        var opens = 0
        var missing = ShellSensorsMeter()
        XCTAssertEqual(missing.sample {
            opens += 1
            return nil
        }, ShellSensors())
        XCTAssertEqual(missing.sample {
            opens += 1
            return nil
        }, ShellSensors())
        XCTAssertEqual(opens, 1)
    }

    func testSensorsAreSampledOffTheMainThread() async throws {
        let power = Self.varying(9, count: Self.discoveryReads + 1)
        let smc = FixtureSMC(floats: ["PSTR": power], bytes: ["FNum": 0])
        let fixture = StatsFixture(smc: smc)
        let deliveries = Deliveries()
        let (changes, changed) = boundedChanges()
        let feed = ShellDataFeed(stats: fixture.readers, deliver: {
            deliveries.data.append($0)
            changed.yield()
        })
        defer { feed.stop() }
        feed.start()
        feed.setDemand(ShellDataKey.sensors.bit, cadence: .of([]))
        await changes.wait { deliveries.data.contains { $0.sensors != nil } }
        XCTAssertEqual(
            deliveries.data.first { $0.sensors != nil }?.sensors?.system,
            Self.watts(power[Self.discoveryReads])
        )
        XCTAssertGreaterThan(smc.reads, 0)
        XCTAssertEqual(fixture.readsOnMain, 0)
    }

    func testTheMacSMCReportsItsFansAndPower() throws {
        guard let smc = ShellSMC() else { return }
        let fans = smc.key(ShellSMC.code("FNum")).flatMap { smc.byte($0) }.map(Int.init) ?? 0
        var meter = ShellSensorsMeter()
        let sensors = meter.sample { smc }
        XCTAssertEqual(sensors.fanCount, min(fans, ShellSensors.Fans.count))
        let powered = ["PSTR", "PDTR", "PD0R"].contains { name in
            smc.key(ShellSMC.code(name)).flatMap { smc.float($0) }.map { $0 > 0 } ?? false
        }
        XCTAssertEqual(sensors.system != nil, powered)
    }
}
