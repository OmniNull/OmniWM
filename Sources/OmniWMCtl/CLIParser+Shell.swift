// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMIPC

extension CLIParser {
    static let shellRenderPopoutFlag = "--popout"

    static func parseShellRequest(id: String, arguments: [String]) throws -> IPCRequest {
        guard let action = arguments.first.flatMap(IPCShellActionName.init(rawValue:)), arguments.count >= 2 else {
            throw CLIParseError.usage(usageText)
        }
        let key = arguments[1]
        let request: IPCShellRequest
        switch action {
        case .set:
            guard arguments.count >= 3 else { throw CLIParseError.usage(usageText) }
            request = .set(key: key, value: arguments.dropFirst(2).joined(separator: " "))
        case .unset:
            guard arguments.count == 2 else { throw CLIParseError.usage(usageText) }
            request = .unset(key: key)
        case .toggle:
            guard arguments.count == 2 else { throw CLIParseError.usage(usageText) }
            request = .toggle(widget: key)
        case .profile:
            guard arguments.count == 2 else { throw CLIParseError.usage(usageText) }
            request = .profile(name: key)
        case .theme:
            guard arguments.count <= 3 else { throw CLIParseError.usage(usageText) }
            request = .theme(name: key, scheme: arguments.count == 3 ? arguments[2] : nil)
        case .eject:
            guard arguments.count == 2 else { throw CLIParseError.usage(usageText) }
            request = .eject(widget: key)
        case .initialize:
            guard arguments.count == 2 else { throw CLIParseError.usage(usageText) }
            request = .initialize(widget: key)
        case .trigger:
            guard arguments.count >= 3 else { throw CLIParseError.usage(usageText) }
            let value = arguments.dropFirst(3).joined(separator: " ")
            request = .trigger(widget: key, name: arguments[2], value: arguments.count > 3 ? value : nil)
        case .render:
            request = try renderRequest(arguments.dropFirst())
        }
        return IPCRequest(id: id, shell: request)
    }

    private static func renderRequest(_ arguments: ArraySlice<String>) throws -> IPCShellRequest {
        let names = arguments.filter { !$0.hasPrefix("--") }
        let flags = arguments.filter { $0.hasPrefix("--") }
        guard names.count == 2, flags.isEmpty || flags == [shellRenderPopoutFlag] else {
            throw CLIParseError.usage(usageText)
        }
        guard IPCShellRequest.isPicture(names[1]) else {
            throw CLIParseError.usage("omniwmctl: the picture's name must end in .png: \(names[1])")
        }
        let path = URL(fileURLWithPath: names[1]).standardizedFileURL.path
        return .render(widget: names[0], path: path, popout: !flags.isEmpty)
    }
}
