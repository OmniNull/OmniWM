// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension IPCJSONWriter {
    mutating func fields0(_ value: borrowing IPCDisplayQuerySnapshot, _ first: inout Bool) throws {
        if let fieldValue = value.activeWorkspace {
            self.key("activeWorkspace", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.barFrames {
            self.key("barFrames", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.externallyClaimed {
            self.key("externallyClaimed", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.frame {
            self.key("frame", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.fullscreenUsesOuterGaps {
            self.key("fullscreenUsesOuterGaps", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.hasNotch {
            self.key("hasNotch", &first)
            try self.value(fieldValue)
        }
    }

    mutating func fields1(_ value: borrowing IPCDisplayQuerySnapshot, _ first: inout Bool) throws {
        if let fieldValue = value.id {
            self.key("id", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.innerGap {
            self.key("innerGap", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.isCurrent {
            self.key("isCurrent", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.isMain {
            self.key("isMain", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.menuBarHeight {
            self.key("menuBarHeight", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.name {
            self.key("name", &first)
            try self.value(fieldValue)
        }
    }

    mutating func fields2(_ value: borrowing IPCDisplayQuerySnapshot, _ first: inout Bool) throws {
        if let fieldValue = value.notch {
            self.key("notch", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.orientation {
            self.key("orientation", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.outerGapBottom {
            self.key("outerGapBottom", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.outerGapLeft {
            self.key("outerGapLeft", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.outerGapRight {
            self.key("outerGapRight", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.outerGapTop {
            self.key("outerGapTop", &first)
            try self.value(fieldValue)
        }
    }

    mutating func fields3(_ value: borrowing IPCDisplayQuerySnapshot, _ first: inout Bool) throws {
        if let fieldValue = value.reservedInsets {
            self.key("reservedInsets", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.uuid {
            self.key("uuid", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.visibleFrame {
            self.key("visibleFrame", &first)
            try self.value(fieldValue)
        }
    }

    mutating func value(_ value: borrowing IPCDisplayQuerySnapshot) throws {
        begin(123)
        var first = true
        try fields0(value, &first)
        try fields1(value, &first)
        try fields2(value, &first)
        try fields3(value, &first)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCDisplayQuerySnapshot]) throws {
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

    mutating func value(_ value: borrowing IPCDisplaysQueryResult) throws {
        begin(123)
        var first = true
        self.key("displays", &first)
        try self.value(value.displays)
        end(125)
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
}
