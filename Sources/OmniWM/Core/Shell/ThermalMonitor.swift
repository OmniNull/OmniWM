// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import IOKit
import Metal
import Synchronization

struct ShellThermal: Equatable, Sendable, ShellValueWritable {
    var cpu: Double?
    var gpu: Double?
    var gpuName: String?

    func write(into writer: inout ShellValueWriter) {
        writer.map(3)
        writer.key("cpu")
        cpu.map { writer.number($0) } ?? writer.null()
        writer.key("gpu")
        gpu.map { writer.number($0) } ?? writer.null()
        writer.key("gpuName")
        gpuName.map { writer.string($0) } ?? writer.null()
    }
}

final class ShellSMC: Sendable {
    enum Sensor: Equatable, Sendable {
        case cpu
        case gpu
    }

    struct Key: Equatable, Sendable {
        let code: UInt32
        let size: UInt32
        let type: UInt32
    }

    private typealias Message = InlineArray<80, UInt8>
    private static let valueOffset = 48
    private static let floatType = code("flt ")
    private static let byteType = code("ui8 ")
    private let connection: io_connect_t

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        self.connection = connection
    }

    deinit {
        IOServiceClose(connection)
    }

    static func sensor(_ key: String) -> Sensor? {
        if key.hasPrefix("Tp") || key.hasPrefix("Te") {
            return .cpu
        }
        return key.hasPrefix("Tg") ? .gpu : nil
    }

    static func plausible(_ value: Double) -> Bool {
        (10 ... 110).contains(value)
    }

    func temperatureKeys() -> [(key: Key, sensor: Sensor)] {
        guard let index = key(Self.code("#KEY")), index.size >= 4, let message = value(of: index) else { return [] }
        let count = (0 ..< 4).reduce(UInt32(0)) { $0 << 8 | UInt32(message[Self.valueOffset + $1]) }
        var keys: [(key: Key, sensor: Sensor)] = []
        for index in 0 ..< count {
            var input = Message(repeating: 0)
            input[42] = 8
            withUnsafeBytes(of: index) { bytes in
                for offset in 0 ..< 4 { input[44 + offset] = bytes[offset] }
            }
            guard let output = call(input) else { continue }
            let code = withUnsafeBytes(of: output) { $0.loadUnaligned(as: UInt32.self) }
            guard let sensor = Self.sensor(Self.name(code)), let key = key(code), key.type == Self.floatType
            else { continue }
            keys.append((key, sensor))
        }
        return keys
    }

    func temperature(_ key: Key) -> Double? {
        guard let value = float(key) else { return nil }
        return Self.plausible(value) ? value : nil
    }

    func float(_ key: Key) -> Double? {
        guard key.type == Self.floatType, key.size >= 4, let message = value(of: key) else { return nil }
        let value = withUnsafeBytes(of: message) { $0.loadUnaligned(fromByteOffset: Self.valueOffset, as: Float.self) }
        return Double(value)
    }

    func byte(_ key: Key) -> UInt8? {
        guard key.type == Self.byteType, key.size >= 1, let message = value(of: key) else { return nil }
        return message[Self.valueOffset]
    }

    func key(_ code: UInt32) -> Key? {
        var input = Message(repeating: 0)
        store(code, at: 0, in: &input)
        input[42] = 9
        guard let output = call(input) else { return nil }
        return withUnsafeBytes(of: output) { bytes in
            Key(
                code: code,
                size: bytes.loadUnaligned(fromByteOffset: 28, as: UInt32.self),
                type: bytes.loadUnaligned(fromByteOffset: 32, as: UInt32.self)
            )
        }
    }

    private func value(of key: Key) -> Message? {
        var input = Message(repeating: 0)
        store(key.code, at: 0, in: &input)
        store(key.size, at: 28, in: &input)
        input[42] = 5
        return call(input)
    }

    private func store(_ value: UInt32, at offset: Int, in message: inout Message) {
        withUnsafeBytes(of: value) { bytes in
            for index in 0 ..< 4 { message[offset + index] = bytes[index] }
        }
    }

    private func call(_ input: Message) -> Message? {
        var input = input
        var output = Message(repeating: 0)
        var outputSize = MemoryLayout<Message>.size
        let result = withUnsafeBytes(of: &input) { inputBytes in
            withUnsafeMutableBytes(of: &output) { outputBytes in
                IOConnectCallStructMethod(
                    connection,
                    2,
                    inputBytes.baseAddress,
                    inputBytes.count,
                    outputBytes.baseAddress,
                    &outputSize
                )
            }
        }
        return result == KERN_SUCCESS && output[40] == 0 ? output : nil
    }

    static func code(_ text: String) -> UInt32 {
        text.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }

    static func name(_ code: UInt32) -> String {
        String(decoding: withUnsafeBytes(of: code.bigEndian) { Array($0) }, as: UTF8.self)
    }
}

@MainActor
final class ThermalMonitor: ShellDeviceSource {
    static let interval = DispatchTimeInterval.seconds(2)
    private nonisolated static let queue = DispatchQueue(label: "com.barut.OmniWM.shell.thermal", qos: .utility)
    private struct Sensors: Sendable {
        let smc: ShellSMC?
        let keys: [(key: ShellSMC.Key, sensor: ShellSMC.Sensor)]
        let gpuName: String?
    }

    private nonisolated static let sensors = Mutex<Sensors?>(nil)

    private(set) var value: ShellThermal?
    var onChange: ((ShellThermal?) -> Void)?
    private var timer: DispatchSourceTimer?

    func setListening(_ listening: Bool) {
        guard listening != (timer != nil) else { return }
        timer?.cancel()
        timer = nil
        guard listening else {
            value = nil
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: Self.queue)
        timer.schedule(deadline: .now(), repeating: Self.interval, leeway: .milliseconds(500))
        timer.setEventHandler { @Sendable [weak self] in
            let reading = Self.sample()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.received(reading)
                }
            }
        }
        timer.resume()
        self.timer = timer
    }

    private func received(_ reading: ShellThermal) {
        guard timer != nil, reading != value else { return }
        value = reading
        onChange?(reading)
    }

    private nonisolated static func sample() -> ShellThermal {
        let sensors = sensors.withLock { cached in
            if cached == nil {
                let smc = ShellSMC()
                cached = Sensors(
                    smc: smc,
                    keys: smc?.temperatureKeys() ?? [],
                    gpuName: MTLCreateSystemDefaultDevice()?.name
                )
            }
            return cached
        }
        func average(_ sensor: ShellSMC.Sensor) -> Double? {
            guard let sensors, let smc = sensors.smc else { return nil }
            var total = 0.0
            var count = 0
            for entry in sensors.keys where entry.sensor == sensor {
                guard let value = smc.temperature(entry.key) else { continue }
                total += value
                count += 1
            }
            return count == 0 ? nil : total / Double(count)
        }
        return ShellThermal(cpu: average(.cpu), gpu: average(.gpu), gpuName: sensors?.gpuName)
    }
}
