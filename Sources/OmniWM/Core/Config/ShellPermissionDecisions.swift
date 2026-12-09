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

    private(set) var localApprovalError: String?
    @ObservationIgnored private var stateDirectory: URL?
    @ObservationIgnored private var local = ShellLocalApprovals()
    @ObservationIgnored private var localSavePending = false
    @ObservationIgnored private var portableStyleOrigins: Set<String> = []

    init(stateDirectory: URL? = nil) {
        if let stateDirectory { loadLocalApprovals(in: stateDirectory) }
    }

    func loadLocalApprovals(in directory: URL, matching loadedDecisions: ShellPermissionDecisions? = nil) {
        stateDirectory = directory
        do {
            local = try ShellLocalApprovals.read(in: directory)
            localApprovalError = nil
        } catch {
            local = ShellLocalApprovals()
            reportLocalApprovalError(error, operation: "read")
        }
        if let loadedDecisions { apply(loadedDecisions) }
    }

    func setStyleReceipts(_ receipts: [ShellStyleInstaller.Receipt]) {
        var portable: Set<String> = []
        var thirdParty: Set<String> = []
        for receipt in receipts {
            guard let origin = receipt.origin else { continue }
            let key = ShellConsentIdentity.originKey(origin)
            if ShellConsentIdentity.isThirdParty(receipt) {
                thirdParty.insert(key)
            } else {
                portable.insert(key)
            }
        }
        portable.subtract(thirdParty)
        guard portable != portableStyleOrigins else { return }
        portableStyleOrigins = portable
        onDecisionsChange?()
    }

    private func requiresLocalApproval(_ principal: ShellWidgetPrincipal) -> Bool {
        principal.source.hasPrefix("origin:") && !portableStyleOrigins.contains(principal.source)
    }

    var effectiveDecisions: ShellPermissionDecisions {
        var effective = decisions
        for index in effective.widgets.indices {
            let principal = effective.widgets[index].principal
            guard requiresLocalApproval(principal) else { continue }
            effective.widgets[index].allowed.removeAll { host in
                !local.grants.contains(.host(principal, ShellHTTPPolicy.canonicalHost(host)))
            }
        }
        if !effective.programs.isEmpty {
            let saved = ShellNetworkPermissions.programs(decisions)
            effective.programs.removeAll { program in
                let key = program.key
                guard !program.denied, requiresLocalApproval(key.principal) else { return false }
                guard let trust = saved[key], !trust.denied, let digest = trust.sha256, program.sha256 == digest
                else { return true }
                return !local.grants.contains(.init(program: key, sha256: digest))
            }
        }
        effective.links.removeAll { link in
            link.allowed && requiresLocalApproval(link.principal) && !local.grants.contains(.link(link.principal))
        }
        return effective
    }

    func setNetwork(
        _ decision: ShellPermissionDecisions.HostDecision?,
        hosts: some Sequence<String>,
        for principal: ShellWidgetPrincipal
    ) {
        let hosts = Set(hosts.map(ShellHTTPPolicy.canonicalHost))
        var next = decisions
        next.setNetwork(decision, hosts: hosts, for: principal)
        var grants = local
        for host in hosts {
            let key = ShellLocalApprovals.Grant.host(principal, host)
            if decision == .allowed, requiresLocalApproval(principal) {
                grants.grants.insert(key)
            } else {
                grants.grants.remove(key)
            }
        }
        publish(next, approvals: grants, approving: decision == .allowed)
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
            var next = decisions
            next.setProgram(decision, for: approval)
            var grants = local
            grants.removeProgram(approval.key)
            if decision == .allowed, requiresLocalApproval(approval.principal) {
                grants.grants.insert(.init(program: approval.key, sha256: approval.sha256))
            }
            publish(next, approvals: grants, approving: decision == .allowed)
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
            var next = decisions
            next.removeProgram(key)
            var grants = local
            grants.removeProgram(key)
            publish(next, approvals: grants)
        } else if runtimePermissions?.resetSessionProgram(key) == true {
            onSessionDecisionsChange()
        }
    }

    func setLink(_ decision: ShellPermissionDecisions.HostDecision?, for principal: ShellWidgetPrincipal) {
        var next = decisions
        next.setLink(decision, for: principal)
        var grants = local
        if decision == .allowed, requiresLocalApproval(principal) {
            grants.grants.insert(.link(principal))
        } else {
            grants.grants.remove(.link(principal))
        }
        publish(next, approvals: grants, approving: decision == .allowed)
    }

    func setServiceEnabled(_ enabled: Bool, service: ShellBuiltInService) {
        var next = decisions
        switch service {
        case .weather: next.services.weather = enabled
        case .lyrics: next.services.lyrics = enabled
        }
        publish(next, approvals: local)
    }

    func apply(_ values: ShellPermissionDecisions) {
        var grants = local
        grants.keepGrants(in: values)
        publish(values, approvals: grants)
    }

    private func publish(
        _ portable: ShellPermissionDecisions, approvals: ShellLocalApprovals, approving: Bool = false
    ) {
        let localChanged = local != approvals
        if localChanged || localSavePending {
            do {
                if let stateDirectory { try approvals.save(in: stateDirectory) }
                localSavePending = false
                localApprovalError = nil
            } catch {
                reportLocalApprovalError(error, operation: "save")
                if approving { return }
                localSavePending = true
            }
            local = approvals
        }
        if portable != decisions {
            decisions = portable
        } else if localChanged {
            onDecisionsChange?()
        }
    }

    private func reportLocalApprovalError(_ error: any Error, operation: String) {
        let message = "Couldn't \(operation) this Mac's shell approvals: \(error.localizedDescription)"
        localApprovalError = message
        Log.config.error("\(message)")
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
