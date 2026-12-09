// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct NetworkPermissionsPage: Equatable {
    static let widgetsAnchor = "Widgets"
    static let programsAnchor = "Programs"
    static let servicesAnchor = "Built-in Services"

    enum HostState: Equatable {
        case notAsked
        case awaitingLocalApproval
        case allowed
        case denied
        case allowedByOrganization
        case blockedByOrganization
    }

    enum ProgramState: Equatable {
        case notAsked
        case needsApproval(ShellProviderApproval)
        case awaitingLocalApproval(ShellProviderApproval)
        case allowed(ShellProviderApproval)
        case denied
        case blockedByOrganization
    }

    struct Host: Equatable, Identifiable {
        let name: String
        let declaredByShellConfig: Bool
        let state: HostState
        var declared = true

        var id: String {
            name
        }

        var decision: ShellPermissionDecisions.HostDecision? {
            switch state {
            case .allowed,
                 .awaitingLocalApproval: .allowed
            case .denied: .denied
            case .notAsked,
                 .allowedByOrganization,
                 .blockedByOrganization: nil
            }
        }
    }

    struct Widget: Equatable, Identifiable {
        let principal: ShellWidgetPrincipal
        let title: String
        let purpose: String?
        var hosts: [Host]

        var anchor: String {
            NetworkPermissionsPage.anchor(principal.role, principal.name)
        }

        var id: String {
            anchor + ":" + principal.source
        }
    }

    struct Program: Equatable, Identifiable {
        let anchor: String
        let key: ShellProviderApproval.Key
        let title: String
        let state: ProgramState
        var declared = true

        var id: ShellProviderApproval.Key {
            key
        }
    }

    struct Link: Equatable, Identifiable {
        let index: Int
        let decision: ShellPermissionDecisions.Link
        let awaitingLocalApproval: Bool

        var id: ShellWidgetPrincipal {
            decision.principal
        }
    }

    let widgets: [Widget]
    let programs: [Program]
    let links: [Link]

    static func anchor(_ role: ShellWidgetPrincipal.Role, _ name: String) -> String {
        "\(role.rawValue):\(name)"
    }

    init(
        declarations: [ShellNetworkDeclaration],
        catalog: ShellConfigurationCatalog?,
        apps: [ShellComponentDescriptor],
        permissions: ShellNetworkPermissions.Snapshot,
        pending: [ShellPermissionPrompts.Request],
        saved: ShellPermissionDecisions? = nil
    ) {
        let descriptors = (catalog?.entries.compactMap(\.descriptor) ?? []) + apps
        let savedHosts = saved.map(ShellNetworkPermissions.widgets) ?? permissions.widgets
        let savedPrograms = saved.map(ShellNetworkPermissions.programs) ?? permissions.programs
        var widgets = declarations.map { declaration in
            Widget(
                principal: declaration.principal, title: declaration.title, purpose: declaration.purpose,
                hosts: Self.hosts(
                    declared: Array(declaration.declaredHosts), extended: Array(declaration.overrideHosts),
                    for: declaration.principal, permissions, saved: savedHosts[declaration.principal]
                )
            )
        }
        let declaredPrincipals = Set(declarations.map(\.principal))
        for (principal, versions) in Dictionary(grouping: apps, by: { $0.effectiveNetworkSubject.principal })
            where !declaredPrincipals.contains(principal)
        {
            let declared = versions.flatMap(\.capabilities.network)
            guard !declared.isEmpty else { continue }
            widgets.append(Widget(
                principal: principal, title: versions[0].title, purpose: versions[0].capabilities.purpose,
                hosts: Self.hosts(
                    declared: declared, extended: [], for: principal, permissions, saved: savedHosts[principal]
                )
            ))
        }
        Self.addUndeclared(savedHosts, permissions: permissions, to: &widgets)
        self.widgets = widgets.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
        programs = Self.programRows(
            descriptors, widgetAnchors: Set(self.widgets.map(\.anchor)), permissions: permissions,
            saved: savedPrograms, pending: pending
        )
        links = (saved?.effectiveLinks ?? []).map { index, decision in
            Link(
                index: index, decision: decision,
                awaitingLocalApproval: decision.allowed && permissions.links[decision.principal] == nil
            )
        }
    }

    private static func programRows(
        _ descriptors: [ShellComponentDescriptor],
        widgetAnchors: Set<String>,
        permissions: ShellNetworkPermissions.Snapshot,
        saved: [ShellProviderApproval.Key: ShellNetworkPermissions.ProgramTrust],
        pending: [ShellPermissionPrompts.Request]
    ) -> [Program] {
        func rowAnchor(_ key: ShellProviderApproval.Key) -> String {
            let anchor = Self.anchor(key.principal.role, key.principal.name)
            return widgetAnchors.contains(anchor) ? "program." + anchor : anchor
        }
        var listed: Set<ShellProviderApproval.Key> = []
        let current = descriptors.compactMap { descriptor -> Program? in
            guard let key = descriptor.providerApprovalKey, listed.insert(key).inserted else { return nil }
            return Program(
                anchor: rowAnchor(key), key: key, title: descriptor.title,
                state: state(of: key, permissions, saved: saved[key], pending: pending)
            )
        }
        let retired = saved.filter { !listed.contains($0.key) }.sorted { lhs, rhs in
            let left = (lhs.key.principal.name, lhs.key.principal.source, lhs.key.version ?? "", lhs.key.payload ?? "")
            let right = (rhs.key.principal.name, rhs.key.principal.source, rhs.key.version ?? "", rhs.key.payload ?? "")
            if left != right { return left < right }
            return lhs.key.command.lexicographicallyPrecedes(rhs.key.command)
        }
        return current + retired.map { key, saved in
            Program(
                anchor: rowAnchor(key), key: key, title: key.principal.name,
                state: state(of: key, permissions, saved: saved, pending: []), declared: false
            )
        }
    }

    private static func addUndeclared(
        _ saved: [ShellWidgetPrincipal: ShellNetworkPermissions.Hosts],
        permissions: ShellNetworkPermissions.Snapshot,
        to widgets: inout [Widget]
    ) {
        var rows: [ShellWidgetPrincipal: Int] = [:]
        for (index, widget) in widgets.enumerated() {
            rows[widget.principal] = index
        }
        for (principal, saved) in saved {
            let listed = rows[principal].map { Set(widgets[$0].hosts.map(\.name)) } ?? []
            let undeclared = saved.allowed.union(saved.denied).subtracting(listed).sorted().map { host in
                let state: HostState
                if saved.denied.contains(host) {
                    state = .denied
                } else if permissions.widgets[principal]?.allowed.contains(host) == true {
                    state = .allowed
                } else {
                    state = permissions.managed.blocks(host) ? .blockedByOrganization : .awaitingLocalApproval
                }
                return Host(name: host, declaredByShellConfig: false, state: state, declared: false)
            }
            guard !undeclared.isEmpty else { continue }
            if let index = rows[principal] {
                widgets[index].hosts += undeclared
            } else {
                let title = principal.role == .component ? principal.name : ShellBarLayout.title(of: principal.name)
                widgets.append(Widget(principal: principal, title: title, purpose: nil, hosts: undeclared))
            }
        }
    }

    private static func hosts(
        declared: [String],
        extended: [String],
        for principal: ShellWidgetPrincipal,
        _ permissions: ShellNetworkPermissions.Snapshot,
        saved: ShellNetworkPermissions.Hosts?
    ) -> [Host] {
        let declared = Set(declared.map(ShellHTTPPolicy.canonicalHost))
        return declared.union(extended.map(ShellHTTPPolicy.canonicalHost)).sorted().map { host in
            let state: HostState = switch permissions.decide(host, for: principal) {
            case .blocked: .blockedByOrganization
            case .denied: .denied
            case .notApproved: saved?.allowed.contains(host) == true ? .awaitingLocalApproval : .notAsked
            case .allowed: permissions.widgets[principal]?.allowed.contains(host) == true
                ? .allowed : .allowedByOrganization
            }
            return Host(name: host, declaredByShellConfig: !declared.contains(host), state: state)
        }
    }

    private static func state(
        of key: ShellProviderApproval.Key,
        _ permissions: ShellNetworkPermissions.Snapshot,
        saved: ShellNetworkPermissions.ProgramTrust?,
        pending: [ShellPermissionPrompts.Request]
    ) -> ProgramState {
        guard permissions.managed.providersAllowed else { return .blockedByOrganization }
        let effective = permissions.program(for: key)
        if effective?.denied == true || saved?.denied == true { return .denied }
        for case let .program(approval) in pending where approval.key == key && approval.acceptsPrompt {
            if effective == nil, saved?.sha256 == approval.sha256 { return .awaitingLocalApproval(approval) }
            return .needsApproval(approval)
        }
        guard let digest = effective?.sha256 ?? saved?.sha256 else { return .notAsked }
        let approval = ShellProviderApproval(key: key, sha256: digest)
        return effective == nil ? .awaitingLocalApproval(approval) : .allowed(approval)
    }
}
