// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ShellLocalApprovals: Codable, Equatable {
    enum Grant: Codable, Hashable {
        case host(ShellWidgetPrincipal, String)
        case link(ShellWidgetPrincipal)
        case program(ShellWidgetPrincipal, command: [String], version: String?, payload: String?, sha256: String)

        init(program key: ShellProviderApproval.Key, sha256: String) {
            self = .program(
                key.principal,
                command: key.command,
                version: key.version,
                payload: key.payload,
                sha256: sha256
            )
        }
    }

    static let fileName = "shell-approvals.json"
    var grants: Set<Grant> = []

    static func read(in directory: URL) throws -> Self {
        let url = directory.appendingPathComponent(fileName)
        do {
            let contents = try SettingsFileAccess.readContents(at: url, maximumBytes: ConfigScriptLoader.sourceLimit)
            return try JSONDecoder().decode(Self.self, from: contents.data)
        } catch let error as POSIXError where error.code == .ENOENT {
            return Self()
        }
    }

    func save(in directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= ConfigScriptLoader.sourceLimit else { throw POSIXError(.EFBIG) }
        try SettingsFileAccess.replacePrivately(data, at: directory.appendingPathComponent(Self.fileName))
    }

    mutating func removeProgram(_ key: ShellProviderApproval.Key) {
        grants = grants.filter { grant in
            guard case let .program(principal, command, version, payload, _) = grant else { return true }
            return principal != key.principal || command != key.command || version != key.version || payload != key
                .payload
        }
    }

    mutating func keepGrants(in decisions: ShellPermissionDecisions) {
        guard !grants.isEmpty else { return }
        let widgets = ShellNetworkPermissions.widgets(decisions)
        let links = ShellNetworkPermissions.links(decisions)
        let programs = ShellNetworkPermissions.programs(decisions)
        grants = grants.filter { grant in
            switch grant {
            case let .host(principal, host):
                guard let hosts = widgets[principal] else { return false }
                return hosts.allowed.contains(host) && !hosts.denied.contains(host)
            case let .link(principal):
                return links[principal] == true
            case let .program(principal, command, version, payload, digest):
                let key = ShellProviderApproval.Key(
                    subject: .saved(principal), command: command, version: version, payload: payload
                )
                return programs[key] == ShellNetworkPermissions.ProgramTrust(sha256: digest, denied: false)
            }
        }
    }
}
