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
    private static let minuteOfSamples = 60 / ShellDataFeed.Cadence.of([(ShellDataKey.sensors.bit, nil)]).sampling

    private static func sample(
        _ meter: inout ShellSensorsMeter,
        _ smc: (any ShellSMCReading)?,
        battery: Bool? = false
    ) -> ShellSensors {
        meter.sample(open: { smc }, battery: { battery })
    }

    func testFansAndPowerComeFromKeysLookedUpOnce() throws {
        let samples = 3
        let system = Self.varying(11.178_347, count: Self.discoveryReads + samples)
        let adapter = Self.varying(11.111_216, count: Self.discoveryReads + samples)
        let smc = FixtureSMC(
            floats: Self.fans(Self.fanSpeeds).merging(["PSTR": system, "PDTR": adapter, "PD0R": adapter]) { $1 },
            bytes: ["FNum": UInt8(Self.fanSpeeds.count)]
        )
        var meter = ShellSensorsMeter()
        let first = Self.sample(&meter, smc)
        let lookups = smc.lookups
        XCTAssertEqual(first.fanCount, Self.fanSpeeds.count)
        for (index, fan) in Self.fanSpeeds.enumerated() {
            XCTAssertEqual(
                first.fans[index],
                ShellFan(rpm: Float(fan.actual), min: Float(fan.min), max: Float(fan.max))
            )
        }
        for sample in 0 ..< samples {
            let sensors = sample == 0 ? first : Self.sample(&meter, smc)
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
        _ = Self.sample(&meter, smc)
        let sensors = Self.sample(&meter, smc)
        XCTAssertEqual(sensors.system, Self.watts(desktop[1]))
        XCTAssertEqual(sensors.adapter, Self.watts(desktop[1]))
        XCTAssertEqual(sensors.fanCount, 0)
        XCTAssertEqual(smc.reads("PSTR"), 1)
        XCTAssertEqual(smc.reads("PDTR"), 1)
    }

    func testAFailedFirstPSTRReadKeepsReadingPSTR() {
        let system = Self.varying(14.2, count: Self.discoveryReads + 2)
        let input = Self.varying(31.4, count: Self.discoveryReads + 2)
        for battery in [true, false] {
            let smc = FixtureSMC(floats: ["PSTR": system, "PDTR": input], failures: ["PSTR": [0]])
            var meter = ShellSensorsMeter()
            for sample in 0 ..< 2 {
                let sensors = Self.sample(&meter, smc, battery: battery)
                let context = "battery \(battery), sample \(sample)"
                XCTAssertEqual(sensors.system, Self.watts(system[Self.discoveryReads + sample]), context)
                XCTAssertEqual(sensors.adapter, Self.watts(input[Self.discoveryReads + sample]), context)
            }
        }
    }

    func testZeroAfterAnUnreadablePSTRUsesDCInputOnlyOnAConfirmedDesktop() {
        let failedReads = Self.discoveryReads + 1
        let input = Self.varying(6.54, count: failedReads + 2)
        for battery in [false, true, nil] {
            let smc = FixtureSMC(
                floats: ["PSTR": [0], "PDTR": [0], "PD0R": input],
                failures: ["PSTR": Set(0 ..< failedReads)]
            )
            var meter = ShellSensorsMeter()
            let context = "battery \(String(describing: battery))"
            let unavailable = Self.sample(&meter, smc, battery: battery)
            XCTAssertNil(unavailable.system, context)
            XCTAssertEqual(unavailable.adapter, Self.watts(input[Self.discoveryReads]), context)

            let desktop = battery == false
            for sample in failedReads ..< input.count {
                let sensors = Self.sample(&meter, smc, battery: battery)
                let watts = Self.watts(input[sample])
                XCTAssertEqual(sensors.system, desktop ? watts : nil, context)
                XCTAssertEqual(sensors.adapter, watts, context)
            }
            XCTAssertEqual(smc.reads("PSTR"), desktop ? failedReads + 1 : input.count, context)
        }
    }

    func testADesktopWithoutPSTRUsesItsDCInput() {
        let input = Self.varying(6.54, count: Self.discoveryReads + 1)
        let smc = FixtureSMC(floats: ["PDTR": input])
        var meter = ShellSensorsMeter()
        let sensors = Self.sample(&meter, smc)
        XCTAssertEqual(sensors.system, Self.watts(input[Self.discoveryReads]))
        XCTAssertEqual(sensors.adapter, Self.watts(input[Self.discoveryReads]))
    }

    func testAFailedSMCOpenIsRetriedAfterAReset() {
        let power = Self.varying(9.5, count: Self.discoveryReads + 1)
        let smc = FixtureSMC(floats: ["PSTR": power])
        var opens = 0
        let open = { () -> (any ShellSMCReading)? in
            opens += 1
            return opens == 1 ? nil : smc
        }
        var meter = ShellSensorsMeter()
        XCTAssertEqual(meter.sample(open: open, battery: { false }), ShellSensors())
        XCTAssertEqual(meter.sample(open: open, battery: { false }), ShellSensors())
        XCTAssertEqual(opens, 1)
        meter.reset()
        XCTAssertEqual(meter.sample(open: open, battery: { false }).system, Self.watts(power[Self.discoveryReads]))
        XCTAssertEqual(opens, 2)
        meter.reset()
        _ = meter.sample(open: open, battery: { false })
        XCTAssertEqual(opens, 2, "a working SMC connection was opened again")
    }

    func testALaptopNeverReportsItsChargingInputAsSystemPower() {
        let input = Self.varying(31.4, count: Self.discoveryReads + 1)
        for battery in [true, nil] {
            let smc = FixtureSMC(floats: ["PSTR": [0], "PDTR": input])
            var meter = ShellSensorsMeter()
            let sensors = Self.sample(&meter, smc, battery: battery)
            let context = "battery \(String(describing: battery))"
            XCTAssertNil(sensors.system, context)
            XCTAssertEqual(sensors.adapter, Self.watts(input[Self.discoveryReads]), context)
        }
    }

    func testALaptopOnBatteryReadsZeroAdapterPower() {
        let samples = Self.minuteOfSamples
        let system = Self.varying(8.2, count: Self.discoveryReads + samples)
        let smc = FixtureSMC(floats: ["PSTR": system, "PDTR": [0]])
        var meter = ShellSensorsMeter()
        for sample in 0 ..< samples {
            let sensors = Self.sample(&meter, smc, battery: true)
            XCTAssertEqual(sensors.adapter, 0, "sample \(sample)")
            XCTAssertEqual(sensors.system, Self.watts(system[Self.discoveryReads + sample]), "sample \(sample)")
        }
    }

    func testSteadyPowerKeepsReportingUntilItChanges() {
        let steady = 12.5
        let next = steady + 1 / ShellSensorsMeter.wattPrecision
        let samples = Self.minuteOfSamples
        let smc = FixtureSMC(floats: [
            "PSTR": Array(repeating: steady, count: Self.discoveryReads + samples) + [next],
            "PDTR": [steady]
        ])
        var meter = ShellSensorsMeter()
        for sample in 0 ..< samples {
            let sensors = Self.sample(&meter, smc)
            XCTAssertEqual(sensors.system, Self.watts(steady), "sample \(sample)")
            XCTAssertEqual(sensors.adapter, Self.watts(steady), "sample \(sample)")
        }
        XCTAssertEqual(Self.sample(&meter, smc).system, Self.watts(next))
        XCTAssertEqual(smc.reads("PSTR"), Self.discoveryReads + samples + 1)
    }

    func testMissingKeysAndAMissingSMCReadAsUnavailable() {
        let fan = Self.fanSpeeds[0]
        let smc = FixtureSMC(floats: ["F0Mn": [fan.min], "F0Mx": [fan.max]], bytes: ["FNum": 1])
        var meter = ShellSensorsMeter()
        let sensors = Self.sample(&meter, smc)
        XCTAssertEqual(sensors.fanCount, 1)
        XCTAssertEqual(sensors.fans[0], ShellFan(rpm: nil, min: Float(fan.min), max: Float(fan.max)))
        XCTAssertNil(sensors.system)
        XCTAssertNil(sensors.adapter)

        var opens = 0
        var missing = ShellSensorsMeter()
        for _ in 0 ..< 2 {
            XCTAssertEqual(missing.sample(open: {
                opens += 1
                return nil
            }, battery: { false }), ShellSensors())
        }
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
        let battery = SystemStatsSampler.internalBattery()
        var meter = ShellSensorsMeter()
        let sensors = Self.sample(&meter, smc, battery: battery)
        XCTAssertEqual(sensors.fanCount, min(fans, ShellSensors.Fans.count))
        let positive = { (name: String) in
            smc.key(ShellSMC.code(name)).flatMap { smc.float($0) }.map { $0 > 0 } ?? false
        }
        let powered = positive("PSTR") || battery == false && (positive("PDTR") || positive("PD0R"))
        XCTAssertEqual(sensors.system != nil, powered)
    }
}
