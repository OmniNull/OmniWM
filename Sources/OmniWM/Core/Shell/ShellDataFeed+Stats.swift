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

    func receiveStats(_ sample: SlowSample) -> Bool {
        var changed = false
        if sample.read.contains(.cpuDetail), demands(.cpuDetail) {
            changed = Self.update(&data.cpuDetail, to: sample.cpu.map(\.detail)) || changed
            if demands(.cpu) {
                changed = Self.update(&data.cpu, to: sample.cpu.map(\.busy)) || changed
            }
        }
        if sample.read.contains(.memoryDetail), demands(.memoryDetail) {
            changed = Self.update(&data.memoryDetail, to: sample.memory) || changed
        }
        if sample.read.contains(.diskActivity), demands(.diskActivity) {
            changed = Self.update(&data.diskActivity, to: sample.storage) || changed
        }
        if sample.read.contains(.sensors), demands(.sensors) {
            changed = Self.update(&data.sensors, to: sample.sensors) || changed
        }
        return changed
    }

    private static func update<Value: Equatable>(_ field: inout Value?, to reading: ShellMeterReading<Value>) -> Bool {
        switch reading {
        case .warming: false
        case .failed: update(&field, to: nil)
        case let .measured(value): update(&field, to: value)
        }
    }

    private static func update<Value: Equatable>(_ field: inout Value?, to value: Value?) -> Bool {
        guard field != value else { return false }
        field = value
        return true
    }
}
