// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension IPCJSONWriter {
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

    mutating func value(_ value: borrowing IPCRuleBorderPlacement) throws {
        try self.value(value.rawValue)
    }

    mutating func value(_ value: borrowing IPCRuleLayout) throws {
        try self.value(value.rawValue)
    }

    mutating func value(_ value: borrowing [String]) throws {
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

    mutating func fields0(_ value: borrowing IPCRuleSnapshot, _ first: inout Bool) throws {
        if let fieldValue = value.appNameSubstring {
            self.key("appNameSubstring", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.assignToWorkspace {
            self.key("assignToWorkspace", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.assignToWorkspaceForAllWindows {
            self.key("assignToWorkspaceForAllWindows", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.axRole {
            self.key("axRole", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.axSubrole {
            self.key("axSubrole", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.borderPlacement {
            self.key("borderPlacement", &first)
            try self.value(fieldValue)
        }
    }

    mutating func fields1(_ value: borrowing IPCRuleSnapshot, _ first: inout Bool) throws {
        self.key("bundleId", &first)
        try self.value(value.bundleId)
        if let fieldValue = value.exemptFromInactiveDimming {
            self.key("exemptFromInactiveDimming", &first)
            try self.value(fieldValue)
        }
        self.key("id", &first)
        try self.value(value.id)
        if let fieldValue = value.initialContainerPrimarySpan {
            self.key("initialContainerPrimarySpan", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.invalidRegexMessage {
            self.key("invalidRegexMessage", &first)
            try self.value(fieldValue)
        }
        self.key("isValid", &first)
        try self.value(value.isValid)
    }

    mutating func fields2(_ value: borrowing IPCRuleSnapshot, _ first: inout Bool) throws {
        self.key("layout", &first)
        try self.value(value.layout)
        if let fieldValue = value.minHeight {
            self.key("minHeight", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.minWidth {
            self.key("minWidth", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.passThrough {
            self.key("passThrough", &first)
            try self.value(fieldValue)
        }
        self.key("position", &first)
        try self.value(value.position)
        if let fieldValue = value.scratchpad {
            self.key("scratchpad", &first)
            try self.value(fieldValue)
        }
    }

    mutating func fields3(_ value: borrowing IPCRuleSnapshot, _ first: inout Bool) throws {
        self.key("specificity", &first)
        try self.value(value.specificity)
        if let fieldValue = value.titleRegex {
            self.key("titleRegex", &first)
            try self.value(fieldValue)
        }
        if let fieldValue = value.titleSubstring {
            self.key("titleSubstring", &first)
            try self.value(fieldValue)
        }
        self.key("validationMessages", &first)
        try self.value(value.validationMessages)
    }

    mutating func value(_ value: borrowing IPCRuleSnapshot) throws {
        begin(123)
        var first = true
        try fields0(value, &first)
        try fields1(value, &first)
        try fields2(value, &first)
        try fields3(value, &first)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCRuleSnapshot]) throws {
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

    mutating func value(_ value: borrowing IPCRuleLayoutSuppression) throws {
        begin(123)
        var first = true
        self.key("manualOverride", &first)
        try self.value(value.manualOverride)
        self.key("windowId", &first)
        try self.value(value.windowId)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCRuleLayoutSuppression]) throws {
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

    mutating func value(_ value: borrowing IPCRulesQueryResult) throws {
        begin(123)
        var first = true
        self.key("rules", &first)
        try self.value(value.rules)
        if let fieldValue = value.suppressedLayouts {
            self.key("suppressedLayouts", &first)
            try self.value(fieldValue)
        }
        end(125)
    }

    mutating func value(_ value: borrowing IPCRuleActionName) throws {
        try self.value(value.rawValue)
    }

    mutating func value(_ value: borrowing IPCRuleActionOptionDescriptor) throws {
        begin(123)
        var first = true
        if let fieldValue = value.exclusiveGroup {
            self.key("exclusiveGroup", &first)
            try self.value(fieldValue)
        }
        self.key("flag", &first)
        try self.value(value.flag)
        self.key("summary", &first)
        try self.value(value.summary)
        if let fieldValue = value.valuePlaceholder {
            self.key("valuePlaceholder", &first)
            try self.value(fieldValue)
        }
        end(125)
    }

    mutating func value(_ value: borrowing [IPCRuleActionOptionDescriptor]) throws {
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

    mutating func value(_ value: borrowing IPCRuleActionDescriptor) throws {
        begin(123)
        var first = true
        self.key("arguments", &first)
        try self.value(value.arguments)
        self.key("name", &first)
        try self.value(value.name)
        self.key("options", &first)
        try self.value(value.options)
        self.key("path", &first)
        try self.value(value.path)
        self.key("summary", &first)
        try self.value(value.summary)
        end(125)
    }
}
