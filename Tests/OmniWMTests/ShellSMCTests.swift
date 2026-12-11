// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import IOKit
@testable import OmniWM
import XCTest

final class ShellSMCTests: XCTestCase {
    private final class LegacySMC {
        private static let size = 80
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

        func temperatureKeys() -> [UInt32] {
            guard let count = read(ShellSMC.code("#KEY"), size: 4)
                .map({ $0.prefix(4).reduce(0) { $0 << 8 | UInt32($1) } })
            else { return [] }
            return (0 ..< count).compactMap { index in
                var input = [UInt8](repeating: 0, count: Self.size)
                input[42] = 8
                withUnsafeBytes(of: index) { input.replaceSubrange(44 ..< 48, with: $0) }
                guard let output = call(input) else { return nil }
                let key = output.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
                guard ShellSMC.sensor(ShellSMC.name(key)) != nil, info(key)?.type == ShellSMC.code("flt ")
                else { return nil }
                return key
            }
        }

        func temperature(_ key: UInt32) -> Double? {
            guard let bytes = read(key, size: 4) else { return nil }
            let value = Double(bytes.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
            return ShellSMC.plausible(value) ? value : nil
        }

        private func info(_ key: UInt32) -> (size: UInt32, type: UInt32)? {
            var input = [UInt8](repeating: 0, count: Self.size)
            withUnsafeBytes(of: key) { input.replaceSubrange(0 ..< 4, with: $0) }
            input[42] = 9
            guard let output = call(input) else { return nil }
            let size = output[28 ..< 32].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            let type = output[32 ..< 36].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            return (size, type)
        }

        private func read(_ key: UInt32, size: UInt32) -> ArraySlice<UInt8>? {
            guard let info = info(key) else { return nil }
            var input = [UInt8](repeating: 0, count: Self.size)
            withUnsafeBytes(of: key) { input.replaceSubrange(0 ..< 4, with: $0) }
            withUnsafeBytes(of: info.size) { input.replaceSubrange(28 ..< 32, with: $0) }
            input[42] = 5
            guard info.size >= size, let output = call(input) else { return nil }
            return output[48 ..< 48 + Int(min(info.size, 32))]
        }

        private func call(_ input: [UInt8]) -> [UInt8]? {
            var output = [UInt8](repeating: 0, count: Self.size)
            var outputSize = Self.size
            let result = input.withUnsafeBytes { inputBytes in
                output.withUnsafeMutableBytes { outputBytes in
                    IOConnectCallStructMethod(
                        connection, 2, inputBytes.baseAddress, Self.size, outputBytes.baseAddress, &outputSize
                    )
                }
            }
            return result == KERN_SUCCESS && output[40] == 0 ? output : nil
        }
    }

    func testCachedKeyInfoFindsAndReadsTheSameTemperatureKeys() {
        let smc = ShellSMC()
        let legacy = LegacySMC()
        XCTAssertEqual(smc == nil, legacy == nil)
        guard let smc, let legacy else { return }
        let keys = smc.temperatureKeys()
        XCTAssertEqual(keys.map(\.key.code), legacy.temperatureKeys())
        XCTAssertEqual(keys.map(\.sensor), keys.map { ShellSMC.sensor(ShellSMC.name($0.key.code)) })
        for entry in keys {
            XCTAssertEqual(entry.key.type, ShellSMC.code("flt "), ShellSMC.name(entry.key.code))
            XCTAssertEqual(
                smc.temperature(entry.key) == nil,
                legacy.temperature(entry.key.code) == nil,
                ShellSMC.name(entry.key.code)
            )
        }
    }
}
