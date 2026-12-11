// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension ShellDataFeed {
    var statsDemand: SlowRequest {
        var request: SlowRequest = []
        if demands(.cpuDetail) { request.insert(.cpuDetail) }
        if demands(.memoryDetail) { request.insert(.memoryDetail) }
        return request
    }

    func releaseStats() {
        if !holds(.cpuDetail) {
            data.cpuDetail = nil
            staleMeters.insert(.cpuDetail)
        }
        if !holds(.memoryDetail) {
            data.memoryDetail = nil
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
        return changed
    }

    private static func update<Value: Equatable>(_ field: inout Value?, to value: Value) -> Bool {
        guard field != value else { return false }
        field = value
        return true
    }
}
