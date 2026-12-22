// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation

extension IPCJSONWriter {
    mutating func value(_ value: borrowing IPCProcessResourceMetrics) throws {
        begin(123)
        var first = true
        self.key("energyNanojoules", &first)
        try self.value(value.energyNanojoules)
        self.key("interruptWakeups", &first)
        try self.value(value.interruptWakeups)
        self.key("packageIdleWakeups", &first)
        try self.value(value.packageIdleWakeups)
        self.key("physicalFootprintBytes", &first)
        try self.value(value.physicalFootprintBytes)
        self.key("residentSizeBytes", &first)
        try self.value(value.residentSizeBytes)
        self.key("systemTimeNanoseconds", &first)
        try self.value(value.systemTimeNanoseconds)
        self.key("userTimeNanoseconds", &first)
        try self.value(value.userTimeNanoseconds)
        end(125)
    }

    mutating func value(_ value: borrowing IPCMetricsQueryResult) throws {
        begin(123)
        var first = true
        self.key("axWrites", &first)
        try self.value(value.axWrites)
        self.key("displayTicks", &first)
        try self.value(value.displayTicks)
        self.key("layoutBuilds", &first)
        try self.value(value.layoutBuilds)
        if let fieldValue = value.process {
            self.key("process", &first)
            try self.value(fieldValue)
        }
        self.key("traceCaptureActive", &first)
        try self.value(value.traceCaptureActive)
        end(125)
    }

    mutating func value(_ value: borrowing IPCShellWidget) throws {
        begin(123)
        var first = true
        if let fieldValue = value.error {
            self.key("error", &first)
            try self.value(fieldValue)
        }
        self.key("name", &first)
        try self.value(value.name)
        self.key("placements", &first)
        try self.value(value.placements)
        self.key("source", &first)
        try self.value(value.source)
        self.key("state", &first)
        try self.value(value.state)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCShellWidget]) throws {
        begin(91)
        var first = true
        let span = value.span
        var index = 0
        while index < span.count {
            item(&first)
            try self.value(span[index])
            index += 1
        }
        end(93)
    }

    mutating func value(_ value: borrowing IPCShellWidgetsQueryResult) throws {
        begin(123)
        var first = true
        self.key("problems", &first)
        try self.value(value.problems)
        self.key("profile", &first)
        try self.value(value.profile)
        self.key("widgets", &first)
        try self.value(value.widgets)
        end(125)
    }

    mutating func value(_ value: borrowing IPCDwindleNodeKind) throws {
        try self.value(value.rawValue)
    }

    mutating func value(_ value: borrowing IPCResizeAxis) throws {
        try self.value(value.rawValue)
    }

    mutating func value(_ value: borrowing IPCDwindleNode) throws {
        begin(123)
        var first = true
        if let fieldValue = value.active {
            self.key("active", &first)
            try self.value(fieldValue)
        }
        self.key("kind", &first)
        try self.value(value.kind)
        if let fieldValue = value.members {
            self.key("members", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.orientation {
            self.key("orientation", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.ratio {
            self.key("ratio", &first)
            try self.value(fieldValue)
        }
        end(125)
    }

    mutating func value(_ value: borrowing [IPCDwindleNode]) throws {
        begin(91)
        var first = true
        let span = value.span
        var index = 0
        while index < span.count {
            item(&first)
            try self.value(span[index])
            index += 1
        }
        end(93)
    }

    mutating func value(_ value: borrowing IPCDirection) throws {
        try self.value(value.rawValue)
    }

    mutating func value(_ value: borrowing IPCDwindleTree) throws {
        begin(123)
        var first = true
        self.key("nodes", &first)
        try self.value(value.nodes)
        if let fieldValue = value.preselect {
            self.key("preselect", &first)
            try self.value(fieldValue)
        }
        self.key("revision", &first)
        try self.value(value.revision)
        self.key("workspaceId", &first)
        try self.value(value.workspaceId)
        end(125)
    }

    mutating func value(_ value: borrowing IPCDwindleTreeQueryResult) throws {
        begin(123)
        var first = true
        self.key("tooLarge", &first)
        try self.value(value.tooLarge)
        if let fieldValue = value.tree {
            self.key("tree", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.workspace {
            self.key("workspace", &first)
            try self.value(fieldValue)
        }
        end(125)
    }

    mutating func value(_ value: borrowing IPCInactiveDimmingDirection) throws {
        try self.value(value.rawValue)
    }

    mutating func value(_ value: borrowing IPCInactiveDimmingQueryResult) throws {
        begin(123)
        var first = true
        self.key("direction", &first)
        try self.value(value.direction)
        self.key("enabled", &first)
        try self.value(value.enabled)
        self.key("strength", &first)
        try self.value(value.strength)
        end(125)
    }

    mutating func value(_ value: borrowing IPCExternalClaimsDisplay) throws {
        begin(123)
        var first = true
        self.key("id", &first)
        try self.value(value.id)
        if let fieldValue = value.uuid {
            self.key("uuid", &first)
            try self.value(fieldValue)
        }
        end(125)
    }

    mutating func value(_ value: borrowing [IPCExternalClaimsDisplay]) throws {
        begin(91)
        var first = true
        let span = value.span
        var index = 0
        while index < span.count {
            item(&first)
            try self.value(span[index])
            index += 1
        }
        end(93)
    }

    mutating func value(_ value: borrowing IPCExternalClaimsWindow) throws {
        begin(123)
        var first = true
        self.key("id", &first)
        try self.value(value.id)
        self.key("ownerPID", &first)
        try self.value(value.ownerPID)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCExternalClaimsWindow]) throws {
        begin(91)
        var first = true
        let span = value.span
        var index = 0
        while index < span.count {
            item(&first)
            try self.value(span[index])
            index += 1
        }
        end(93)
    }

    mutating func value(_ value: borrowing IPCExternalClaimsProducer) throws {
        begin(123)
        var first = true
        self.key("displayReservations", &first)
        try self.value(value.displayReservations)
        self.key("displays", &first)
        try self.value(value.displays)
        self.key("generation", &first)
        try self.value(value.generation)
        self.key("id", &first)
        try self.value(value.id)
        if let fieldValue = value.name {
            self.key("name", &first)
            try self.value(fieldValue)
        }
        self.key("ownerReservations", &first)
        try self.value(value.ownerReservations)
        self.key("pid", &first)
        try self.value(value.pid)
        self.key("windows", &first)
        try self.value(value.windows)
        end(125)
    }
}
