// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum ShellPackageNetworkUpdate: Sendable {
    case style(ShellStylePayload, catalog: ShellStyleInstaller.Catalog?)
    case widget(ShellStylePayload, version: String, catalog: ShellStyleInstaller.Catalog)
    case app(ShellStylePayload, version: String, catalog: ShellStyleInstaller.Catalog)

    var appID: String? {
        if case let .app(payload, _, _) = self { return payload.name }
        return nil
    }
}

struct ShellNetworkHostDelta: Sendable, Equatable {
    struct Change: Sendable, Equatable {
        let principal: ShellWidgetPrincipal
        let added: [String]
        let removed: [String]
    }

    let changes: [Change]
    let retiredSessions: Set<ShellNetworkSubject>

    init(changes: [Change], retiredSessions: Set<ShellNetworkSubject> = []) {
        self.changes = changes
        self.retiredSessions = retiredSessions
    }

    static func comparing(
        _ before: Hosts, with after: Hosts, retiredSessions: Set<ShellNetworkSubject>
    ) -> Self {
        let principals = Set(before.keys).union(after.keys).sorted(by: ordered)
        let changes = principals.compactMap { principal -> Change? in
            let old = before[principal] ?? []
            let new = after[principal] ?? []
            let added = new.subtracting(old)
            let removed = old.subtracting(new)
            guard !added.isEmpty || !removed.isEmpty else { return nil }
            return Change(principal: principal, added: added.sorted(), removed: removed.sorted())
        }
        return Self(changes: changes, retiredSessions: retiredSessions)
    }

    typealias Hosts = [ShellWidgetPrincipal: Set<String>]

    func retires(_ key: ShellNetworkApproval.Key) -> Bool {
        let principal = key.subject.principal
        for change in changes where change.principal == principal {
            if !key.hosts.isDisjoint(with: change.added) || !key.hosts.isDisjoint(with: change.removed) { return true }
        }
        return false
    }

    static func ordered(_ lhs: ShellWidgetPrincipal, _ rhs: ShellWidgetPrincipal) -> Bool {
        (lhs.role.rawValue, lhs.name, lhs.source) < (rhs.role.rawValue, rhs.name, rhs.source)
    }
}

struct ShellPreparedNetworkUpdate: Sendable {
    let delta: ShellNetworkHostDelta
    let editedLocally: Bool
    let update: ShellPackageNetworkUpdate
    let expected: ShellStyleInstaller.Receipt
    let target: URL
    let before: ShellNetworkHostDelta.Hosts
    let after: ShellNetworkHostDelta.Hosts
}

struct ShellNetworkDeclaration: Equatable, Sendable {
    let principal: ShellWidgetPrincipal
    let title: String
    let purpose: String?
    let declaredHosts: Set<String>
    let overrideHosts: Set<String>
}

extension ShellStyleInstaller {
    enum NetworkPlacementRequest: Sendable {
        case install(ShellPackageNetworkUpdate)
        case replace(ShellPackageNetworkUpdate, expected: Receipt?)
        case update(ShellPreparedNetworkUpdate, confirmedEdits: Bool)

        var package: ShellPackageNetworkUpdate {
            switch self {
            case let .install(package),
                 let .replace(package, _): package
            case let .update(prepared, _): prepared.update
            }
        }

        var replacesExisting: Bool {
            if case .install = self { return false }
            return true
        }
    }
}
