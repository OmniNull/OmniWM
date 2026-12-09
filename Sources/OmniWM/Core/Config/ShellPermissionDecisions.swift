// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Observation

@MainActor @Observable
final class ShellPermissionSettings {
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onDecisionsChange: (() -> Void)?

    private(set) var decisions = ShellPermissionDecisions() {
        didSet {
            guard decisions != oldValue else { return }
            onDecisionsChange?()
            onChange?()
        }
    }

    func setNetwork(
        _ decision: ShellPermissionDecisions.HostDecision?,
        hosts: some Sequence<String>,
        for principal: ShellWidgetPrincipal
    ) {
        decisions.setNetwork(decision, hosts: hosts, for: principal)
    }

    func export() -> ShellPermissionDecisions {
        decisions
    }

    func setProgram(
        _ decision: ShellPermissionDecisions.HostDecision?, for approval: ShellProviderApproval,
        runtimePermissions: ShellNetworkPermissions? = nil, onSessionDecisionsChange: @MainActor () -> Void = {}
    ) {
        guard approval.acceptsPrompt else { return }
        if case .saved = approval.key.subject {
            decisions.setProgram(decision, for: approval)
        } else if let decision {
            if runtimePermissions?.setSessionProgram(decision, for: approval) == true { onSessionDecisionsChange() }
        } else {
            resetProgram(
                approval.key,
                runtimePermissions: runtimePermissions,
                onSessionDecisionsChange: onSessionDecisionsChange
            )
        }
    }

    func resetProgram(
        _ key: ShellProviderApproval.Key, runtimePermissions: ShellNetworkPermissions? = nil,
        onSessionDecisionsChange: @MainActor () -> Void = {}
    ) {
        if case .saved = key.subject {
            decisions.removeProgram(key)
        } else if runtimePermissions?.resetSessionProgram(key) == true {
            onSessionDecisionsChange()
        }
    }

    func setLink(_ decision: ShellPermissionDecisions.HostDecision?, for principal: ShellWidgetPrincipal) {
        decisions.setLink(decision, for: principal)
    }

    func setServiceEnabled(_ enabled: Bool, service: ShellBuiltInService) {
        switch service {
        case .weather: decisions.services.weather = enabled
        case .lyrics: decisions.services.lyrics = enabled
        }
    }

    func apply(_ values: ShellPermissionDecisions) {
        decisions = values
    }
}

struct ShellPermissionDecisions: Codable, Equatable, Sendable {
    enum HostDecision: Sendable {
        case allowed
        case denied
    }

    struct Widget: Codable, Equatable, Sendable {
        var role: ShellWidgetPrincipal.Role
        var name: String
        var source: String
        var allowed: [String] = []
        var denied: [String] = []

        var principal: ShellWidgetPrincipal {
            ShellWidgetPrincipal(role: role, name: name, source: source)
        }
    }

    struct Program: Codable, Equatable, Sendable {
        var name: String
        var source: String
        var command: [String]
        var sha256: String?
        var denied = false
        var version: String?
        var payload: String?

        var key: ShellProviderApproval.Key {
            ShellProviderApproval.Key(
                subject: .saved(ShellWidgetPrincipal(role: .component, name: name, source: source)),
                command: command, version: version, payload: payload
            )
        }
    }

    struct Link: Codable, Equatable, Sendable {
        var role: ShellWidgetPrincipal.Role
        var name: String
        var source: String
        var allowed: Bool

        var principal: ShellWidgetPrincipal {
            ShellWidgetPrincipal(role: role, name: name, source: source)
        }
    }

    struct Services: Codable, Equatable, Sendable {
        var weather = true
        var lyrics = true
    }

    var widgets: [Widget] = []
    var programs: [Program] = []
    var links: [Link] = []
    var services = Services()

    mutating func setProgram(_ decision: HostDecision?, for approval: ShellProviderApproval) {
        let key = approval.key
        guard case let .saved(principal) = key.subject, principal.role == .component else { return }
        let index = removeProgram(key)
        guard let decision else { return }
        programs.insert(Program(
            name: principal.name, source: principal.source, command: key.command,
            sha256: approval.sha256, denied: decision == .denied, version: key.version, payload: key.payload
        ), at: index ?? programs.endIndex)
    }

    @discardableResult
    mutating func removeProgram(_ key: ShellProviderApproval.Key) -> Int? {
        let index = programs.firstIndex { $0.key == key }
        programs.removeAll { $0.key == key }
        return index
    }

    var effectiveLinks: [(index: Int, link: Link)] {
        var rows: [(index: Int, link: Link)] = []
        var positions: [ShellWidgetPrincipal: Int] = [:]
        for (index, link) in links.enumerated() {
            guard let position = positions[link.principal] else {
                positions[link.principal] = rows.count
                rows.append((index, link))
                continue
            }
            if rows[position].link.allowed, !link.allowed { rows[position] = (index, link) }
        }
        return rows
    }

    mutating func setLink(_ decision: HostDecision?, for principal: ShellWidgetPrincipal) {
        let index = links.firstIndex { $0.principal == principal }
        links.removeAll { $0.principal == principal }
        guard let decision else { return }
        let link = Link(
            role: principal.role, name: principal.name, source: principal.source, allowed: decision == .allowed
        )
        links.insert(link, at: index ?? links.endIndex)
    }

    mutating func setNetwork(
        _ decision: HostDecision?,
        hosts: some Sequence<String>,
        for principal: ShellWidgetPrincipal
    ) {
        let hosts = Set(hosts.map(ShellHTTPPolicy.canonicalHost))
        let index = widgets.firstIndex { $0.principal == principal }
        let existing = widgets.filter { $0.principal == principal }
        widgets.removeAll { $0.principal == principal }
        var entry = Widget(role: principal.role, name: principal.name, source: principal.source)
        entry.allowed = Self.hosts(existing.flatMap(\.allowed), replacing: hosts, with: decision == .allowed)
        entry.denied = Self.hosts(existing.flatMap(\.denied), replacing: hosts, with: decision == .denied)
        guard !entry.allowed.isEmpty || !entry.denied.isEmpty else { return }
        widgets.insert(entry, at: index ?? widgets.endIndex)
    }

    private static func hosts(_ hosts: [String], replacing changed: Set<String>, with included: Bool) -> [String] {
        Set(hosts.map(ShellHTTPPolicy.canonicalHost)).subtracting(changed).union(included ? changed : []).sorted()
    }
}

extension ShellPermissionDecisions {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        widgets = try container.decodeIfPresent([Widget].self, forKey: .widgets) ?? []
        programs = try container.decodeIfPresent([Program].self, forKey: .programs) ?? []
        links = try container.decodeIfPresent([Link].self, forKey: .links) ?? []
        services = try container.decodeIfPresent(Services.self, forKey: .services) ?? Services()
    }
}

extension ShellPermissionDecisions.Widget {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        role = try container.decode(ShellWidgetPrincipal.Role.self, forKey: .role)
        name = try container.decode(String.self, forKey: .name)
        source = try container.decode(String.self, forKey: .source)
        allowed = try container.decodeIfPresent([String].self, forKey: .allowed) ?? []
        denied = try container.decodeIfPresent([String].self, forKey: .denied) ?? []
    }
}

extension ShellPermissionDecisions.Program {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        source = try container.decode(String.self, forKey: .source)
        command = try container.decode([String].self, forKey: .command)
        sha256 = try container.decodeIfPresent(String.self, forKey: .sha256)
        denied = try container.decodeIfPresent(Bool.self, forKey: .denied) ?? false
        version = try container.decodeIfPresent(String.self, forKey: .version)
        payload = try container.decodeIfPresent(String.self, forKey: .payload)
    }
}

extension ShellPermissionDecisions.Services {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        weather = try container.decodeIfPresent(Bool.self, forKey: .weather) ?? true
        lyrics = try container.decodeIfPresent(Bool.self, forKey: .lyrics) ?? true
    }
}
