// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct NetworkPermissionsPage: Equatable {
    static let widgetsAnchor = "Widgets"
    static let programsAnchor = "Programs"
    static let servicesAnchor = "Built-in Services"

    enum HostState: Equatable {
        case notAsked
        case allowed
        case denied
        case allowedByOrganization
        case blockedByOrganization
    }

    enum ProgramState: Equatable {
        case notAsked
        case needsApproval(ShellProviderApproval)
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
            case .allowed: .allowed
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

        var id: String {
            ([anchor, key.principal.source] + key.command).joined(separator: "\n")
        }
    }

    let widgets: [Widget]
    let programs: [Program]

    static func anchor(_ role: ShellWidgetPrincipal.Role, _ name: String) -> String {
        "\(role.rawValue):\(name)"
    }

    init(
        declarations: [ShellNetworkDeclaration],
        catalog: ShellConfigurationCatalog?,
        apps: [ShellComponentDescriptor],
        permissions: ShellNetworkPermissions.Snapshot,
        pending: [ShellPermissionPrompts.Request]
    ) {
        let descriptors = (catalog?.entries.compactMap(\.descriptor) ?? []) + apps
        var widgets = declarations.map { declaration in
            Widget(
                principal: declaration.principal, title: declaration.title, purpose: declaration.purpose,
                hosts: Self.hosts(
                    declared: Array(declaration.declaredHosts), extended: Array(declaration.overrideHosts),
                    for: declaration.principal, permissions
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
                hosts: Self.hosts(declared: declared, extended: [], for: principal, permissions)
            ))
        }
        Self.addUndeclared(permissions, to: &widgets)
        self.widgets = widgets.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
        let widgetAnchors = Set(self.widgets.map(\.anchor))
        var listedPrograms: Set<ShellProviderApproval.Key> = []
        programs = descriptors.compactMap { descriptor in
            guard descriptor.capabilities.provider, let command = descriptor.providerCommand else { return nil }
            let key = ShellProviderApproval.Key(principal: descriptor.principal, command: command)
            guard listedPrograms.insert(key).inserted else { return nil }
            let anchor = Self.anchor(.component, descriptor.widget)
            return Program(
                anchor: widgetAnchors.contains(anchor) ? "program." + anchor : anchor, key: key,
                title: descriptor.title,
                state: Self.state(of: key, permissions, pending: pending)
            )
        }
    }

    private static func addUndeclared(_ permissions: ShellNetworkPermissions.Snapshot, to widgets: inout [Widget]) {
        var rows: [ShellWidgetPrincipal: Int] = [:]
        for (index, widget) in widgets.enumerated() {
            rows[widget.principal] = index
        }
        for (principal, saved) in permissions.widgets {
            let listed = rows[principal].map { Set(widgets[$0].hosts.map(\.name)) } ?? []
            let undeclared = saved.allowed.union(saved.denied).subtracting(listed).sorted().map { host in
                Host(
                    name: host, declaredByShellConfig: false,
                    state: saved.denied.contains(host) ? .denied : .allowed, declared: false
                )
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
        _ permissions: ShellNetworkPermissions.Snapshot
    ) -> [Host] {
        let declared = Set(declared.map(ShellHTTPPolicy.canonicalHost))
        return declared.union(extended.map(ShellHTTPPolicy.canonicalHost)).sorted().map { host in
            let state: HostState = switch permissions.decide(host, for: principal) {
            case .blocked: .blockedByOrganization
            case .denied: .denied
            case .notApproved: .notAsked
            case .allowed: permissions.widgets[principal]?.allowed.contains(host) == true
                ? .allowed : .allowedByOrganization
            }
            return Host(name: host, declaredByShellConfig: !declared.contains(host), state: state)
        }
    }

    private static func state(
        of key: ShellProviderApproval.Key,
        _ permissions: ShellNetworkPermissions.Snapshot,
        pending: [ShellPermissionPrompts.Request]
    ) -> ProgramState {
        guard permissions.managed.providersAllowed else { return .blockedByOrganization }
        for case let .program(approval) in pending where approval.key == key {
            return .needsApproval(approval)
        }
        guard let stored = permissions.programs[key] else { return .notAsked }
        if stored.denied { return .denied }
        guard let digest = stored.sha256 else { return .notAsked }
        return .allowed(ShellProviderApproval(principal: key.principal, command: key.command, sha256: digest))
    }
}
