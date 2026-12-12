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

struct ShellMemoryCounters: Sendable {
    var pageSize: UInt64
    var total: UInt64
    var free: UInt64
    var active: UInt64
    var inactive: UInt64
    var speculative: UInt64
    var wired: UInt64
    var compressed: UInt64
    var purgeable: UInt64
    var external: UInt64
    var pageIns: UInt64
    var pageOuts: UInt64
    var swap: (used: UInt64, total: UInt64)?
    var level: Int32?
}

struct ShellMemoryDetail: Equatable, Sendable, ShellValueWritable {
    var total: UInt64 = 0
    var free: UInt64 = 0
    var active: UInt64 = 0
    var inactive: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var app: UInt64 = 0
    var cache: UInt64 = 0
    var usedPercent: UInt8 = 0
    var swapUsed: UInt64?
    var swapTotal: UInt64?
    var pageIns: UInt64 = 0
    var pageOuts: UInt64 = 0
    var pressure: UInt8?

    init() {}

    init(_ counters: ShellMemoryCounters) {
        let page = counters.pageSize
        let resident = counters.active + counters.inactive + counters.speculative
        let reclaimable = counters.purgeable + counters.external
        total = counters.total
        free = (counters.free > counters.speculative ? counters.free - counters.speculative : 0) * page
        active = counters.active * page
        inactive = counters.inactive * page
        wired = counters.wired * page
        compressed = counters.compressed * page
        app = (resident > reclaimable ? resident - reclaimable : 0) * page
        cache = reclaimable * page
        let used = Double(app + wired + compressed)
        usedPercent = total > 0 ? UInt8(min((used / Double(total) * 100).rounded(), 100)) : 0
        swapUsed = counters.swap?.used
        swapTotal = counters.swap?.total
        pageIns = counters.pageIns
        pageOuts = counters.pageOuts
        pressure = counters.level.flatMap { (0 ... 100).contains($0) ? UInt8(100 - $0) : nil }
    }

    func write(into writer: inout ShellValueWriter) {
        writer.map(13)
        writer.field("total", total)
        writer.key("usedPercent")
        writer.number(Double(usedPercent))
        writer.field("free", free)
        writer.field("active", active)
        writer.field("inactive", inactive)
        writer.field("wired", wired)
        writer.field("compressed", compressed)
        writer.field("app", app)
        writer.field("cache", cache)
        writer.field("pageIns", pageIns)
        writer.field("pageOuts", pageOuts)
        writer.key("swap")
        if let swapUsed, let swapTotal {
            writer.map(2)
            writer.key("used")
            writer.number(Double(swapUsed))
            writer.key("total")
            writer.number(Double(swapTotal))
        } else {
            writer.null()
        }
        writer.key("pressure")
        pressure.map { writer.number(Double($0)) } ?? writer.null()
    }
}

struct ShellDiskName: Equatable, Sendable, CustomStringConvertible {
    typealias Bytes = InlineArray<16, UInt8>

    private var bytes = Bytes(repeating: 0)
    private var count = 0

    init() {}

    init?(_ name: String) {
        guard name.utf8.count <= Bytes.count else { return nil }
        for (index, byte) in name.utf8.enumerated() {
            bytes[index] = byte
        }
        count = name.utf8.count
    }

    var description: String {
        withUnsafeBytes(of: bytes) { String(decoding: $0.prefix(count), as: UTF8.self) }
    }

    func write(into writer: inout ShellValueWriter) {
        withUnsafeBytes(of: bytes) { writer.string(bytes: $0.prefix(count)) }
    }
}

struct ShellDiskDevice: Equatable, Sendable {
    var name = ShellDiskName()
    var isInternal = false
    var read = 0.0
    var write = 0.0
    var readTotal: UInt64 = 0
    var writeTotal: UInt64 = 0
}

struct ShellDiskActivity: Equatable, Sendable, ShellValueWritable {
    typealias Devices = InlineArray<8, ShellDiskDevice>

    var read = 0.0
    var write = 0.0
    var devices = Devices(repeating: ShellDiskDevice())
    var deviceCount = 0

    func write(into writer: inout ShellValueWriter) {
        writer.map(3)
        writer.key("read")
        writer.number(read)
        writer.key("write")
        writer.number(write)
        writer.key("devices")
        writer.array(deviceCount)
        for index in 0 ..< deviceCount {
            let device = devices[index]
            writer.map(6)
            writer.key("name")
            device.name.write(into: &writer)
            writer.key("internal")
            writer.bool(device.isInternal)
            writer.key("read")
            writer.number(device.read)
            writer.key("write")
            writer.number(device.write)
            writer.field("readTotal", device.readTotal)
            writer.field("writeTotal", device.writeTotal)
        }
    }
}

struct ShellFan: Equatable, Sendable {
    var rpm: Float?
    var min: Float?
    var max: Float?
}

struct ShellSensors: Equatable, Sendable, ShellValueWritable {
    typealias Fans = InlineArray<4, ShellFan>

    var fans = Fans(repeating: ShellFan())
    var fanCount = 0
    var system: Double?
    var adapter: Double?

    func write(into writer: inout ShellValueWriter) {
        writer.map(3)
        writer.key("fans")
        writer.array(fanCount)
        for index in 0 ..< fanCount {
            let fan = fans[index]
            writer.map(3)
            writer.key("rpm")
            fan.rpm.map { writer.number(Double($0)) } ?? writer.null()
            writer.key("min")
            fan.min.map { writer.number(Double($0)) } ?? writer.null()
            writer.key("max")
            fan.max.map { writer.number(Double($0)) } ?? writer.null()
        }
        writer.key("system")
        system.map { writer.number($0) } ?? writer.null()
        writer.key("adapter")
        adapter.map { writer.number($0) } ?? writer.null()
    }
}

struct ShellCPUSample: Equatable, Sendable {
    var detail: ShellCPUDetail
    var busy: Double
}

enum ShellMeterReading<Value> {
    case failed
    case warming
    case measured(Value)

    func map<Other>(_ transform: (Value) -> Other) -> ShellMeterReading<Other> {
        switch self {
        case .failed: .failed
        case .warming: .warming
        case let .measured(value): .measured(transform(value))
        }
    }
}

extension ShellMeterReading: Sendable where Value: Sendable {}

extension ShellMeterReading: Equatable where Value: Equatable {}

extension ShellValueWriter {
    mutating func field(_ name: String, _ value: UInt64) {
        key(name)
        number(Double(value))
    }
}
