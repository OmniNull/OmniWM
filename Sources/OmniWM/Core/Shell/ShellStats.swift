// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

struct ShellLoadAverage: Equatable, Sendable {
    var one = 0.0
    var five = 0.0
    var fifteen = 0.0
}

struct ShellCPUDetail: Equatable, Sendable, ShellValueWritable {
    typealias Cores = InlineArray<64, UInt8>

    var cores = Cores(repeating: 0)
    var coreCount = 0
    var user: UInt8 = 0
    var system: UInt8 = 0
    var idle: UInt8 = 0
    var load: ShellLoadAverage?

    func write(into writer: inout ShellValueWriter) {
        writer.map(5)
        writer.key("cores")
        writer.array(coreCount)
        for index in 0 ..< coreCount {
            writer.number(Double(cores[index]))
        }
        writer.key("user")
        writer.number(Double(user))
        writer.key("system")
        writer.number(Double(system))
        writer.key("idle")
        writer.number(Double(idle))
        writer.key("load")
        guard let load else { return writer.array(0) }
        writer.array(3)
        writer.number(load.one)
        writer.number(load.five)
        writer.number(load.fifteen)
    }
}

struct ShellCPUSample: Equatable, Sendable {
    var detail: ShellCPUDetail
    var busy: Double
}
