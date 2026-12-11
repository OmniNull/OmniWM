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
    }

    struct SlowSample: Sendable {
        var gpu: Double?
        var disk: (used: Int64, total: Int64)?
        var network: (bytes: (received: UInt64, sent: UInt64)?, time: TimeInterval)?

        nonisolated init(_ request: SlowRequest, readers: ShellStatsReaders) {
            gpu = request.contains(.gpu) ? SystemStatsSampler.gpuUtilization() : nil
            disk = request.contains(.disk) ? SystemStatsSampler.diskSample() : nil
            if request.contains(.network) {
                let bytes = readers.network()
                network = (bytes, readers.uptime())
            }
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
        return request
    }

    private func sampleProviders() -> Bool {
        let wantsDisk = demands(.disk) || demands(.system)
        let readsDisk = wantsDisk && (!diskWanted || diskBytes == nil || tick.isMultiple(of: 30))
        diskWanted = wantsDisk
        data.disk = diskPercent
        if !wantsNetwork {
            data.network = nil
            data.networkHistory = nil
            previousNetwork = nil
        }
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
        Self.slowSampler.async { [weak self, stats] in
            let sample = SlowSample(request, readers: stats)
            DispatchQueue.main.async { [weak self] in
                self?.finishSlowSample(request, sample)
            }
        }
        return true
    }

    private func finishSlowSample(_ request: SlowRequest, _ sample: SlowSample) {
        slowSampling = false
        guard started else { return }
        var changed = false
        if request.contains(.gpu), demands(.gpu) {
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
        if request.contains(.network), wantsNetwork, let network = sample.network {
            changed = receiveNetwork(network.bytes, at: network.time) || changed
        }
        let pending = pendingSlowRequest.intersection(slowDemand)
        pendingSlowRequest = []
        if !paused, !pending.isEmpty {
            sampleSlowly(pending)
        }
        if changed || tickChanged {
            publish()
        }
    }

    private func receiveNetwork(_ bytes: (received: UInt64, sent: UInt64)?, at now: TimeInterval) -> Bool {
        let previousRate = data.network
        guard let bytes else {
            let cleared = previousRate != nil || data.networkHistory != nil
            data.network = nil
            data.networkHistory = nil
            previousNetwork = nil
            return cleared
        }
        let history = demands(.networkHistory)
        var samples = history ? data.networkHistory ?? ShellNetworkHistory() : nil
        samples?.received = bytes.received
        samples?.sent = bytes.sent
        if let previous = previousNetwork, now > previous.time {
            let elapsed = now - previous.time
            let rate = ShellNetworkRate(
                down: (Double(bytes.received &- previous.bytes.received) / elapsed).rounded(),
                up: (Double(bytes.sent &- previous.bytes.sent) / elapsed).rounded()
            )
            data.network = demands(.network) ? rate : nil
            samples?.append(rate)
        }
        let changed = data.network != previousRate || data.networkHistory != samples
        data.networkHistory = samples
        previousNetwork = (bytes, now)
        return changed
    }

    @discardableResult
    func sampleSystem() -> Bool {
        let dispatched = sampleProviders()
        if demands(.cpu) {
            let now = ProcessInfo.processInfo.systemUptime
            if cpuMeter.isDue(at: now), let usage = cpuMeter.usage(of: SystemStatsSampler.currentCPUTicks(), at: now) {
                data.cpu = (usage * 100).rounded()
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
