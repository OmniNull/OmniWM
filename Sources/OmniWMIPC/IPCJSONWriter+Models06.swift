// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation

extension IPCJSONWriter {
    mutating func value(_ value: borrowing [IPCDwindleActionDescriptor]) throws {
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

    mutating func value(_ value: borrowing IPCShellActionName) throws {
        try self.value(value.rawValue)
    }

    mutating func value(_ value: borrowing IPCShellActionDescriptor) throws {
        begin(123)
        var first = true
        self.key("arguments", &first)
        try self.value(value.arguments)
        self.key("name", &first)
        try self.value(value.name)
        self.key("path", &first)
        try self.value(value.path)
        self.key("summary", &first)
        try self.value(value.summary)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCShellActionDescriptor]) throws {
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

    mutating func value(_ value: borrowing IPCWindowActionName) throws {
        try self.value(value.rawValue)
    }

    mutating func value(_ value: borrowing IPCWindowActionDescriptor) throws {
        begin(123)
        var first = true
        self.key("arguments", &first)
        try self.value(value.arguments)
        self.key("name", &first)
        try self.value(value.name)
        self.key("path", &first)
        try self.value(value.path)
        self.key("summary", &first)
        try self.value(value.summary)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCWindowActionDescriptor]) throws {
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

    mutating func value(_ value: borrowing IPCWindowGatherActionDescriptor) throws {
        begin(123)
        var first = true
        self.key("arguments", &first)
        try self.value(value.arguments)
        self.key("path", &first)
        try self.value(value.path)
        self.key("summary", &first)
        try self.value(value.summary)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCWindowGatherActionDescriptor]) throws {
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

    mutating func value(_ value: borrowing IPCWindowMarkActionName) throws {
        try self.value(value.rawValue)
    }

    mutating func value(_ value: borrowing IPCWindowMarkActionDescriptor) throws {
        begin(123)
        var first = true
        self.key("arguments", &first)
        try self.value(value.arguments)
        self.key("name", &first)
        try self.value(value.name)
        self.key("path", &first)
        try self.value(value.path)
        self.key("summary", &first)
        try self.value(value.summary)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCWindowMarkActionDescriptor]) throws {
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

    mutating func value(_ value: borrowing IPCWorkspaceActionName) throws {
        try self.value(value.rawValue)
    }

    mutating func value(_ value: borrowing IPCWorkspaceActionDescriptor) throws {
        begin(123)
        var first = true
        self.key("actionWords", &first)
        try self.value(value.actionWords)
        self.key("arguments", &first)
        try self.value(value.arguments)
        self.key("name", &first)
        try self.value(value.name)
        self.key("optionalFlags", &first)
        try self.value(value.optionalFlags)
        self.key("path", &first)
        try self.value(value.path)
        self.key("summary", &first)
        try self.value(value.summary)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCWorkspaceActionDescriptor]) throws {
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

    mutating func value(_ value: borrowing IPCCommandsQueryResult) throws {
        begin(123)
        var first = true
        self.key("commands", &first)
        try self.value(value.commands)
        self.key("dwindleActions", &first)
        try self.value(value.dwindleActions)
        self.key("shellActions", &first)
        try self.value(value.shellActions)
        self.key("windowActions", &first)
        try self.value(value.windowActions)
        self.key("windowGatherActions", &first)
        try self.value(value.windowGatherActions)
        self.key("windowMarkActions", &first)
        try self.value(value.windowMarkActions)
        self.key("workspaceActions", &first)
        try self.value(value.workspaceActions)
        end(125)
    }

    mutating func value(_ value: borrowing IPCSubscriptionChannel) throws {
        try self.value(value.rawValue)
    }

    mutating func value(_ value: borrowing IPCSubscriptionDescriptor) throws {
        begin(123)
        var first = true
        self.key("channel", &first)
        try self.value(value.channel)
        self.key("resultKind", &first)
        try self.value(value.resultKind)
        self.key("summary", &first)
        try self.value(value.summary)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCSubscriptionDescriptor]) throws {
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

    mutating func value(_ value: borrowing IPCSubscriptionsQueryResult) throws {
        begin(123)
        var first = true
        self.key("subscriptions", &first)
        try self.value(value.subscriptions)
        end(125)
    }

    mutating func value(_ value: borrowing IPCCaptureActionName) throws {
        try self.value(value.rawValue)
    }

    mutating func value(_ value: borrowing IPCCaptureActionDescriptor) throws {
        begin(123)
        var first = true
        self.key("arguments", &first)
        try self.value(value.arguments)
        self.key("name", &first)
        try self.value(value.name)
        self.key("path", &first)
        try self.value(value.path)
        self.key("summary", &first)
        try self.value(value.summary)
        end(125)
    }

    mutating func value(_ value: borrowing [IPCCaptureActionDescriptor]) throws {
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
