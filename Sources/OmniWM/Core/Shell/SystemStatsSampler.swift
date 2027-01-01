// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
import IOKit
import IOKit.ps
import SystemConfiguration

struct CPUTicks: Equatable, Sendable {
    var busy: UInt64
    var idle: UInt64
}

struct CPUMeter {
    static let window: TimeInterval = 0.5

    private var previous: (ticks: CPUTicks, time: TimeInterval)?

    func isDue(at time: TimeInterval) -> Bool {
        previous.map { time - $0.time >= Self.window } ?? true
    }

    mutating func usage(of ticks: CPUTicks?, at time: TimeInterval) -> Double? {
        defer { previous = ticks.map { ($0, time) } }
        return SystemStatsSampler.cpuUsage(previous: previous?.ticks, current: ticks)
    }

    mutating func reset() {
        previous = nil
    }
}

enum MemoryPressureLevel: String, Equatable, Sendable {
    case normal
    case warning
    case critical
}

struct SystemStatsHostInfo: Equatable, Sendable {
    let chip: String
    let modelIdentifier: String
    let osVersion: String
    let hostname: String
}

enum SystemStatsSampler {
    private static let host = mach_host_self()
    private static let physicalMemory = ProcessInfo.processInfo.physicalMemory

    nonisolated static func cpuUsage(previous: CPUTicks?, current: CPUTicks?) -> Double? {
        guard let previous, let current else { return nil }
        let busy = current.busy &- previous.busy
        let idle = current.idle &- previous.idle
        let total = busy &+ idle
        guard total > 0, busy <= total else { return nil }
        return Double(busy) / Double(total)
    }

    nonisolated static func memoryUsed(
        activePages: UInt64,
        wiredPages: UInt64,
        compressedPages: UInt64,
        pageSize: UInt64
    ) -> UInt64 {
        (activePages + wiredPages + compressedPages) * pageSize
    }

    nonisolated static func pressureLevel(fromSysctlValue value: Int32?) -> MemoryPressureLevel? {
        switch value {
        case 1: .normal
        case 2: .warning
        case 4: .critical
        default: nil
        }
    }

    static func currentCPUTicks() -> CPUTicks? {
        processorLoad { info, processors in
            var busy: UInt64 = 0
            var idle: UInt64 = 0
            for cpu in 0 ..< processors {
                let ticks = coreTicks(info, cpu)
                busy += UInt64(ticks.user) + UInt64(ticks.system) + UInt64(ticks.nice)
                idle += UInt64(ticks.idle)
            }
            return CPUTicks(busy: busy, idle: idle)
        }
    }

    static func processorTicks(into ticks: inout [CPUCoreTicks]) -> Bool {
        processorLoad { info, processors in
            ticks.removeAll(keepingCapacity: true)
            for cpu in 0 ..< processors {
                ticks.append(coreTicks(info, cpu))
            }
            return true
        } ?? false
    }

    static func loadAverage() -> ShellLoadAverage? {
        typealias Averages = InlineArray<3, Double>
        var averages = Averages(repeating: 0)
        let read = withUnsafeMutablePointer(to: &averages) { pointer in
            pointer.withMemoryRebound(to: Double.self, capacity: Averages.count) {
                getloadavg($0, Int32(Averages.count))
            }
        }
        guard read == Averages.count else { return nil }
        return ShellLoadAverage(one: averages[0], five: averages[1], fifteen: averages[2])
    }

    static func internalBattery() -> Bool? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        return sources.contains { source in
            let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            return description?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }

    private static func coreTicks(_ info: UnsafeBufferPointer<integer_t>, _ cpu: Int) -> CPUCoreTicks {
        let base = cpu * Int(CPU_STATE_MAX)
        return CPUCoreTicks(
            user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
            system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
            idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
            nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
        )
    }

    private static func processorLoad<Result>(
        _ body: (UnsafeBufferPointer<integer_t>, Int) -> Result
    ) -> Result? {
        var processorCount: natural_t = 0
        var infoArray: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &processorCount, &infoArray, &infoCount)
        guard result == KERN_SUCCESS, let infoArray else { return nil }
        defer {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(UInt(bitPattern: infoArray)),
                vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.size)
            )
        }
        let info = UnsafeBufferPointer(start: infoArray, count: Int(infoCount))
        guard Int(processorCount) * Int(CPU_STATE_MAX) <= info.count else { return nil }
        return body(info, Int(processorCount))
    }

    static func memorySample() -> (used: UInt64, total: UInt64) {
        let total = physicalMemory
        guard let stats = vmStatistics() else { return (0, total) }
        let used = memoryUsed(
            activePages: UInt64(stats.active_count),
            wiredPages: UInt64(stats.wire_count),
            compressedPages: UInt64(stats.compressor_page_count),
            pageSize: pageSize
        )
        return (used, total)
    }

    static func memoryCounters() -> ShellMemoryCounters? {
        guard let stats = vmStatistics() else { return nil }
        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        let swapRead = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0
        var level: Int32 = 0
        var levelSize = MemoryLayout<Int32>.size
        let levelRead = sysctlbyname("kern.memorystatus_level", &level, &levelSize, nil, 0) == 0
        return ShellMemoryCounters(
            pageSize: pageSize,
            total: physicalMemory,
            free: UInt64(stats.free_count),
            active: UInt64(stats.active_count),
            inactive: UInt64(stats.inactive_count),
            speculative: UInt64(stats.speculative_count),
            wired: UInt64(stats.wire_count),
            compressed: UInt64(stats.compressor_page_count),
            purgeable: UInt64(stats.purgeable_count),
            external: UInt64(stats.external_page_count),
            pageIns: stats.pageins,
            pageOuts: stats.pageouts,
            swap: swapRead ? (used: swap.xsu_used, total: swap.xsu_total) : nil,
            level: levelRead && levelSize == MemoryLayout<Int32>.size ? level : nil
        )
    }

    private static var pageSize: UInt64 {
        UInt64(max(sysconf(_SC_PAGESIZE), 1))
    }

    private static func vmStatistics() -> vm_statistics64_data_t? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        return result == KERN_SUCCESS ? stats : nil
    }

    static func memoryPressure() -> MemoryPressureLevel? {
        pressureLevel(fromSysctlValue: rawMemoryPressure())
    }

    private static func rawMemoryPressure() -> Int32? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return nil }
        return level
    }

    static func gpuUtilization() -> Double? {
        var iterator = io_iterator_t(0)
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"),
            &iterator
        ) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let stats = ShellIORegistry.dictionary("PerformanceStatistics" as CFString, of: service),
                  let utilization = gpuUtilization(in: stats)
            else {
                continue
            }
            return utilization
        }
        return nil
    }

    static func gpuUtilization(in stats: CFDictionary) -> Double? {
        ShellIORegistry.double("Device Utilization %" as CFString, in: stats).map { min(max($0 / 100, 0), 1) }
    }

    static func uptime() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    static func networkInterfaces(into scratch: inout ShellNetworkScratch) -> Bool {
        scratch.interfaces.removeAll(keepingCapacity: true)
        var length = scratch.buffer.count
        if length == 0 || !interfaceList(into: &scratch.buffer, length: &length) {
            guard interfaceList(into: nil, length: &length), length > 0 else { return false }
            scratch.buffer = [UInt8](repeating: 0, count: length)
            guard interfaceList(into: &scratch.buffer, length: &length) else { return false }
        }
        scratch.buffer.withUnsafeBytes { bytes in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2,
                   offset + MemoryLayout<if_msghdr2>.size <= length
                {
                    let message = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    if message.ifm_flags & IFF_LOOPBACK == 0 {
                        scratch.interfaces.append(ShellInterfaceBytes(
                            index: Int(message.ifm_index),
                            received: message.ifm_data.ifi_ibytes,
                            sent: message.ifm_data.ifi_obytes
                        ))
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return true
    }

    private static func interfaceList(into buffer: UnsafeMutableRawPointer?, length: inout Int) -> Bool {
        var mib = (CTL_NET, PF_ROUTE, Int32(0), Int32(0), NET_RT_IFLIST2, Int32(0))
        let count = UInt32(MemoryLayout.size(ofValue: mib) / MemoryLayout<Int32>.size)
        return withUnsafeMutablePointer(to: &mib) { pointer in
            pointer.withMemoryRebound(to: Int32.self, capacity: Int(count)) {
                sysctl($0, count, buffer, &length, nil, 0) == 0
            }
        }
    }

    static func storageDevices(into scratch: inout ShellStorageScratch) -> Bool {
        scratch.devices.removeAll(keepingCapacity: true)
        var iterator = io_iterator_t(0)
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOBlockStorageDriver"),
            &iterator
        ) == KERN_SUCCESS else {
            return false
        }
        defer { IOObjectRelease(iterator) }
        scratch.generation &+= 1
        while case let driver = IOIteratorNext(iterator), driver != 0 {
            defer { IOObjectRelease(driver) }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(driver, &id) == KERN_SUCCESS else { continue }
            var device = scratch.known[id] ?? storageDevice(driver)
            device.generation = scratch.generation
            scratch.known[id] = device
            guard let name = device.name,
                  let stats = ShellIORegistry.dictionary("Statistics" as CFString, of: driver),
                  let read = ShellIORegistry.uint64("Bytes (Read)" as CFString, in: stats),
                  let written = ShellIORegistry.uint64("Bytes (Write)" as CFString, in: stats)
            else { continue }
            scratch.devices.append(ShellStorageCounters(
                id: id, name: name, isInternal: device.isInternal, read: read, written: written
            ))
        }
        if scratch.known.contains(where: { $0.value.generation != scratch.generation }) {
            scratch.known = scratch.known.filter { $0.value.generation == scratch.generation }
        }
        return true
    }

    private static func storageDevice(_ driver: io_registry_entry_t) -> ShellStorageScratch.Device {
        let characteristics = ShellIORegistry.search("Device Characteristics" as CFString, from: driver, parents: true)
        let protocols = ShellIORegistry.search("Protocol Characteristics" as CFString, from: driver, parents: true)
        let image = ShellIORegistry.string("Product Name" as CFString, in: characteristics) == "Disk Image"
        let location = ShellIORegistry.string("Physical Interconnect Location" as CFString, in: protocols)
        return ShellStorageScratch.Device(
            name: image ? nil : ShellIORegistry.string(
                ShellIORegistry.search("BSD Name" as CFString, from: driver, parents: false)
            ).flatMap(ShellDiskName.init),
            isInternal: location == "Internal"
        )
    }

    static func diskSample() -> (used: Int64, total: Int64) {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey
        ])
        return diskUsage(
            total: values?.volumeTotalCapacity, free: values?.volumeAvailableCapacity,
            freeWithClearing: values?.volumeAvailableCapacityForImportantUsage
        )
    }

    static func diskUsage(total: Int?, free: Int?, freeWithClearing: Int64?) -> (used: Int64, total: Int64) {
        let clearable = freeWithClearing.flatMap { $0 > 0 ? $0 : nil }
        guard let total = total.map(Int64.init), let free = clearable ?? free.map(Int64.init), free >= 0 else {
            return (0, 0)
        }
        return (total - min(free, total), total)
    }

    static func hostInfo() -> SystemStatsHostInfo {
        SystemStatsHostInfo(
            chip: sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon",
            modelIdentifier: sysctlString("hw.product") ?? "Mac",
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            hostname: SCDynamicStoreCopyComputerName(nil, nil) as String? ?? ProcessInfo.processInfo.hostName
        )
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
