// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension IPCJSONWriter {
    mutating func value(_ value: borrowing IPCExternalClaimProducerSummary) throws {
        begin(123)
        var first = true
        self.key("displayCount", &first)
        try self.value(value.displayCount)
        self.key("generation", &first)
        try self.value(value.generation)
        self.key("id", &first)
        try self.value(value.id)
        if let fieldValue = value.name {
            self.key("name", &first)
            try self.value(fieldValue)
        }
        self.key("pid", &first)
        try self.value(value.pid)
        self.key("reservationCount", &first)
        try self.value(value.reservationCount)
        self.key("windowCount", &first)
        try self.value(value.windowCount)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCExternalClaimProducerSummary]) throws {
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

    mutating func value(_ value: borrowing IPCExternalClaimDisplayEntry) throws {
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

    mutating func value(_ value: borrowing [IPCExternalClaimDisplayEntry]) throws {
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

    mutating func value(_ value: borrowing IPCExternalClaimReservationEntry) throws {
        begin(123)
        var first = true
        self.key("name", &first)
        try self.value(value.name)
        self.key("productID", &first)
        try self.value(value.productID)
        self.key("serialNumber", &first)
        try self.value(value.serialNumber)
        self.key("token", &first)
        try self.value(value.token)
        self.key("vendorID", &first)
        try self.value(value.vendorID)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCExternalClaimReservationEntry]) throws {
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

    mutating func value(_ value: borrowing IPCExternalClaimWindowEntry) throws {
        begin(123)
        var first = true
        self.key("id", &first)
        try self.value(value.id)
        self.key("ownerPID", &first)
        try self.value(value.ownerPID)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCExternalClaimWindowEntry]) throws {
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

    mutating func value(_ value: borrowing IPCExternalClaimsQueryResult) throws {
        begin(123)
        var first = true
        self.key("activeProducerCount", &first)
        try self.value(value.activeProducerCount)
        self.key("boundWindowClaimCount", &first)
        try self.value(value.boundWindowClaimCount)
        self.key("effectiveDisplays", &first)
        try self.value(value.effectiveDisplays)
        self.key("enabled", &first)
        try self.value(value.enabled)
        self.key("notYetBoundWindows", &first)
        try self.value(value.notYetBoundWindows)
        self.key("producers", &first)
        try self.value(value.producers)
        self.key("protocolVersion", &first)
        try self.value(value.protocolVersion)
        self.key("refusedMainDisplays", &first)
        try self.value(value.refusedMainDisplays)
        self.key("requestedDisplays", &first)
        try self.value(value.requestedDisplays)
        self.key("reservations", &first)
        try self.value(value.reservations)
        self.key("revision", &first)
        try self.value(value.revision)
        if let fieldValue = value.session {
            self.key("session", &first)
            try self.value(fieldValue)
        }
        end(125)
    }
}
