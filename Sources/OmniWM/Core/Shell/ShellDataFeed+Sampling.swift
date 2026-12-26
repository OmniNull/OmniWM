// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreAudio
import IOKit.ps

extension ShellDataFeed {
    struct SlowRequest: OptionSet, Sendable {
        let rawValue: UInt8

        static let gpu = SlowRequest(rawValue: 1 << 0)
        static let disk = SlowRequest(rawValue: 1 << 1)
        static let network = SlowRequest(rawValue: 1 << 2)
        static let cpuDetail = SlowRequest(rawValue: 1 << 3)
        static let memoryDetail = SlowRequest(rawValue: 1 << 4)
        static let diskActivity = SlowRequest(rawValue: 1 << 5)
        static let sensors = SlowRequest(rawValue: 1 << 6)
    }

    struct SlowSample: Sendable {
        let generation: UInt32
        var read: SlowRequest = []
        var gpu: Double?
        var disk: (used: Int64, total: Int64)?
        var network: ShellNetworkReading?
        var cpu = ShellMeterReading<ShellCPUSample>.warming
        var memory: ShellMemoryDetail?
        var storage = ShellMeterReading<ShellDiskActivity>.warming
        var sensors: ShellSensors?

        nonisolated init(
            _ request: SlowRequest,
            reset: SlowRequest,
            generation: UInt32,
            sampler: ShellStatsSampler
        ) {
            self.generation = generation
            var read: SlowRequest = []
            func next(_ kind: SlowRequest) -> Bool {
                guard request.contains(kind), sampler.allows(kind, generation: generation) else { return false }
                read.insert(kind)
                return true
            }
            if next(.gpu) { gpu = SystemStatsSampler.gpuUtilization() }
            if next(.disk) { disk = SystemStatsSampler.diskSample() }
            if next(.network) { network = sampler.network(reset: reset.contains(.network)) }
            if next(.cpuDetail) { cpu = sampler.cpu(reset: reset.contains(.cpuDetail)) }
            if next(.memoryDetail) { memory = sampler.memory() }
            if next(.diskActivity) { storage = sampler.storage(reset: reset.contains(.diskActivity)) }
            if next(.sensors) { sensors = sampler.sensors(reset: reset.contains(.sensors)) }
            self.read = read
        }
    }

    func updateBattery() {
        let wanted = !paused && (demands(.battery) || demands(.charging) || demands(.power))
        guard wanted != observesPowerSources else {
            if wanted, (data.power != nil) != demands(.power) {
                sampleBattery()
            }
            return
        }
        if wanted {
            sampleBattery()
            observePowerSources()
        } else {
            removePowerSource()
        }
    }

    private var wantsNetwork: Bool {
        demands(.network) || demands(.networkHistory)
    }

    private var slowDemand: SlowRequest {
        var request: SlowRequest = []
        if demands(.gpu) { request.insert(.gpu) }
        if demands(.disk) || demands(.system) { request.insert(.disk) }
        if wantsNetwork { request.insert(.network) }
        return request.union(statsDemand)
    }

    private func sampleProviders() -> Bool {
        let wantsDisk = demands(.disk) || demands(.system)
        let readsDisk = wantsDisk && (!diskWanted || diskBytes == nil || tick - diskTick >= Self.diskInterval)
        diskWanted = wantsDisk
        if readsDisk { diskTick = tick }
        data.disk = diskPercent
        if !wantsNetwork {
            data.network = nil
            data.networkHistory = nil
            staleMeters.insert(.network)
        }
        releaseStats()
        var request = slowDemand
        if !readsDisk { request.remove(.disk) }
        return sampleSlowly(request)
    }

    private var diskPercent: Double? {
        guard demands(.disk), let diskBytes, diskBytes.total > 0 else { return nil }
        return (Double(diskBytes.used) / Double(diskBytes.total) * 100).rounded()
    }

    @discardableResult
    private func sampleSlowly(_ request: SlowRequest) -> Bool {
        guard !request.isEmpty else { return false }
        guard !slowSampling else {
            pendingSlowRequest.formUnion(request)
            return false
        }
        slowSampling = true
        let reset = staleMeters.intersection(request)
        staleMeters.subtract(reset)
        let generation = samplingGeneration
        Self.slowSampler.async { [weak self, sampler] in
            let sample = SlowSample(request, reset: reset, generation: generation, sampler: sampler)
            DispatchQueue.main.async { [weak self] in
                self?.finishSlowSample(sample, reset: reset)
            }
        }
        return true
    }

    func allowSampling() {
        let allowed = started && !paused ? slowDemand : []
        if !allowedSampling.subtracting(allowed).isEmpty {
            samplingGeneration &+= 1
        }
        allowedSampling = allowed
        sampler.allow(allowed, generation: samplingGeneration)
    }

    private func finishSlowSample(_ sample: SlowSample, reset: SlowRequest) {
        slowSampling = false
        staleMeters.formUnion(reset.subtracting(sample.read))
        defer { onSample?() }
        guard started, !paused else {
            pendingSlowRequest = []
            return
        }
        let changed = sample.generation == samplingGeneration && merge(sample)
        let pending = pendingSlowRequest.intersection(slowDemand)
        pendingSlowRequest = []
        if !pending.isEmpty {
            sampleSlowly(pending)
        }
        if changed || tickChanged {
            publish()
        }
    }

    private func merge(_ sample: SlowSample) -> Bool {
        var changed = false
        if sample.read.contains(.gpu), demands(.gpu) {
            let gpu = sample.gpu.map { ($0 * 100).rounded() }
            if data.gpu != gpu {
                data.gpu = gpu
                changed = true
            }
        }
        if let disk = sample.disk {
            let previous = (data.disk, data.system)
            diskBytes = disk
            data.disk = diskPercent
            refreshSystem(
                memory: data.system.map { ($0.memoryUsed, $0.memoryTotal) } ?? SystemStatsSampler
                    .memorySample()
            )
            changed = changed || previous != (data.disk, data.system)
        }
        if sample.read.contains(.network), wantsNetwork {
            changed = receiveNetwork(sample.network) || changed
        }
        return receiveStats(sample) || changed
    }

    private func receiveNetwork(_ reading: ShellNetworkReading?) -> Bool {
        let previousRate = data.network
        guard let reading else {
            let cleared = previousRate != nil || data.networkHistory != nil
            data.network = nil
            data.networkHistory = nil
            return cleared
        }
        var samples = demands(.networkHistory) ? data.networkHistory ?? ShellNetworkHistory() : nil
        samples?.received = reading.received
        samples?.sent = reading.sent
        if let rate = reading.rate {
            data.network = demands(.network) ? rate : nil
            samples?.append(rate)
        }
        let changed = data.network != previousRate || data.networkHistory != samples
        data.networkHistory = samples
        return changed
    }

    @discardableResult
    func sampleSystem() -> Bool {
        let dispatched = sampleProviders()
        if demands(.cpu) {
            if demands(.cpuDetail) {
                cpuMeter.reset()
            } else {
                let now = ProcessInfo.processInfo.systemUptime
                if cpuMeter.isDue(at: now),
                   let usage = cpuMeter.usage(of: SystemStatsSampler.currentCPUTicks(), at: now)
                {
                    data.cpu = (usage * 100).rounded()
                }
            }
        } else {
            data.cpu = nil
            cpuMeter.reset()
        }
        let memory = demands(.memory) || demands(.system) ? SystemStatsSampler.memorySample() : (used: 0, total: 0)
        data.memory = demands(.memory) && memory.total > 0
            ? (Double(memory.used) / Double(memory.total) * 100).rounded() : 0
        refreshSystem(memory: memory)
        return dispatched
    }

    private func refreshSystem(memory: (used: UInt64, total: UInt64)) {
        guard demands(.system), let diskBytes else {
            data.system = nil
            return
        }
        var system = data.system ?? ShellSystemData(host: host, displays: NSScreen.screens.map { screen in
            ShellSystemDisplay(
                width: Int(screen.frame.width * screen.backingScaleFactor),
                height: Int(screen.frame.height * screen.backingScaleFactor),
                refresh: screen.maximumFramesPerSecond
            )
        })
        system.memoryUsed = memory.used
        system.memoryTotal = memory.total
        system.pressure = SystemStatsSampler.memoryPressure()
        system.diskUsed = diskBytes.used
        system.diskTotal = diskBytes.total
        system.uptime = SystemStatsSampler.uptime().rounded(.down)
        data.system = system
    }
}
