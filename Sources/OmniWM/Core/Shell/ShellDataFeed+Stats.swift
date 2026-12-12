// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension ShellDataFeed {
    var statsDemand: SlowRequest {
        guard demands(any: Self.statsDetailDemand) else { return [] }
        var request: SlowRequest = []
        if demands(.cpuDetail) { request.insert(.cpuDetail) }
        if demands(.memoryDetail) { request.insert(.memoryDetail) }
        if demands(.diskActivity) { request.insert(.diskActivity) }
        if demands(.sensors) { request.insert(.sensors) }
        return request
    }

    func releaseStats() {
        guard holds(any: Self.statsDetailDemand) else {
            data.cpuDetail = nil
            data.memoryDetail = nil
            data.diskActivity = nil
            data.sensors = nil
            staleMeters.formUnion([.cpuDetail, .diskActivity, .sensors])
            return
        }
        if !holds(.cpuDetail) {
            data.cpuDetail = nil
            staleMeters.insert(.cpuDetail)
        }
        if !holds(.memoryDetail) {
            data.memoryDetail = nil
        }
        if !holds(.diskActivity) {
            data.diskActivity = nil
            staleMeters.insert(.diskActivity)
        }
        if !holds(.sensors) {
            data.sensors = nil
            staleMeters.insert(.sensors)
        }
    }

    func receiveStats(_ request: SlowRequest, _ sample: SlowSample) -> Bool {
        var changed = false
        if request.contains(.cpuDetail), demands(.cpuDetail), let cpu = sample.cpu {
            changed = Self.update(&data.cpuDetail, to: cpu.detail) || changed
            if demands(.cpu) {
                changed = Self.update(&data.cpu, to: cpu.busy) || changed
            }
        }
        if request.contains(.memoryDetail), demands(.memoryDetail), let memory = sample.memory {
            changed = Self.update(&data.memoryDetail, to: memory) || changed
        }
        if request.contains(.diskActivity), demands(.diskActivity), let storage = sample.storage {
            changed = Self.update(&data.diskActivity, to: storage) || changed
        }
        if request.contains(.sensors), demands(.sensors), let sensors = sample.sensors {
            changed = Self.update(&data.sensors, to: sensors) || changed
        }
        return changed
    }

    private static func update<Value: Equatable>(_ field: inout Value?, to value: Value) -> Bool {
        guard field != value else { return false }
        field = value
        return true
    }
}
