// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct PermissionWidget: View {
    let widget: NetworkPermissionsPage.Widget
    let permissions: ShellPermissionSettings

    var body: some View {
        let index = permissions.decisions.widgets.firstIndex { $0.principal == widget.principal }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: widget.title).fontWeight(.semibold)
                    Text(verbatim: widget.principal.source)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer()
                if widget.hosts.contains(where: { $0.decision != nil }) {
                    Button("Ask Again") {
                        permissions.setNetwork(nil, hosts: widget.hosts.map(\.name), for: widget.principal)
                    }
                    .settingsField(.shellPermissionsWidgets, index: index, leaf: "allowed", "denied")
                }
            }
            if let purpose = widget.purpose {
                Text(verbatim: "“\(purpose)”").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(widget.hosts) { host in
                SettingsFactRow(
                    title: host.name, isCode: true,
                    detail: host.declared ? host.declaredByShellConfig ? "From your shell.luau" : nil : "No longer named by it"
                ) { controls(host) }
                    .settingsField(
                        .shellPermissionsWidgets, index: index, element: host.name, leaf: "allowed", "denied"
                    )
            }
            if widget.hosts.contains(where: { $0.state == .blockedByOrganization }) { ManagedSettingLabel() }
        }
    }

    @ViewBuilder private func controls(_ host: NetworkPermissionsPage.Host) -> some View {
        if host.state == .blockedByOrganization {
            Label("Blocked", systemImage: "lock.fill").foregroundStyle(.secondary)
        } else if host.state == .awaitingLocalApproval {
            Text("Allowed in your config").foregroundStyle(.secondary)
            Button("Allow on This Mac") { decide(.allowed, for: host) }
            Button("Deny") { decide(.denied, for: host) }
        } else if !host.declared {
            Text(host.state == .denied ? "Denied" : "Allowed").foregroundStyle(.secondary)
            Button("Forget") { decide(nil, for: host) }
        } else {
            Menu {
                Button(undecided(host)) { decide(nil, for: host) }
                Button("Allowed") { decide(.allowed, for: host) }
                Button("Denied") { decide(.denied, for: host) }
            } label: {
                SettingsMenuLabel(text: host.decision.map { $0 == .allowed ? "Allowed" : "Denied" } ?? undecided(host))
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private func decide(_ access: ShellPermissionDecisions.HostDecision?, for host: NetworkPermissionsPage.Host) {
        permissions.setNetwork(access, hosts: [host.name], for: widget.principal)
    }

    private func undecided(_ host: NetworkPermissionsPage.Host) -> String {
        host.state == .allowedByOrganization ? "Allowed by your organization" : "Ask first"
    }
}

struct PermissionLinkRow: View {
    let row: NetworkPermissionsPage.Link
    let permissions: ShellPermissionSettings

    var body: some View {
        let link = row.decision
        SettingsFactRow(title: link.name, detail: link.source) {
            if row.awaitingLocalApproval {
                Text("Allowed in your config").foregroundStyle(.secondary)
                Button("Allow on This Mac") { permissions.setLink(.allowed, for: row.id) }
            } else {
                Text(link.allowed ? "Allowed" : "Denied").foregroundStyle(.secondary)
            }
            if link.allowed {
                Button("Deny") { permissions.setLink(.denied, for: row.id) }
            } else {
                Button("Allow") { permissions.setLink(.allowed, for: row.id) }
            }
            Button("Forget") { permissions.setLink(nil, for: row.id) }
        }
        .settingsField(.shellPermissionsLinks, index: row.index)
    }
}

struct PermissionProgramRow: View {
    let program: NetworkPermissionsPage.Program
    let permissions: ShellPermissionSettings
    let runtimePermissions: ShellNetworkPermissions
    let onSessionDecisionsChange: @MainActor () -> Void

    var body: some View {
        let key = program.key
        let index = permissions.decisions.programs.firstIndex { $0.key == key }
        VStack(alignment: .leading, spacing: 4) {
            SettingsFactRow(
                title: program.title,
                detail: [
                    key.version.map { "Version \($0)" }, program.declared ? nil : "No longer part of it"
                ].compactMap(\.self).joined(separator: " · ")
            ) {
                trust
                if canReset {
                    Button("Ask Again") {
                        permissions.resetProgram(
                            key, runtimePermissions: runtimePermissions,
                            onSessionDecisionsChange: onSessionDecisionsChange
                        )
                    }
                }
            }
            Text(verbatim: "\(key.command.joined(separator: " "))\n\(key.principal.source)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .settingsField(.shellPermissionsPrograms, index: index)
    }

    private var canReset: Bool {
        switch program.state {
        case .awaitingLocalApproval,
             .denied: true
        default: !program.declared
        }
    }

    @ViewBuilder private var trust: some View {
        switch program.state {
        case .notAsked:
            Text("Not asked yet").foregroundStyle(.secondary)
        case let .needsApproval(approval):
            Button("Deny") { decide(.denied, for: approval) }
            Button("Allow") { decide(.allowed, for: approval) }
        case let .awaitingLocalApproval(approval):
            Text("Allowed in your config").foregroundStyle(.secondary)
            Button("Deny") { decide(.denied, for: approval) }
            Button("Allow on This Mac") { decide(.allowed, for: approval) }
        case let .allowed(approval):
            Text("Allowed").foregroundStyle(.secondary)
            if program.declared { Button("Deny") { decide(.denied, for: approval) } }
        case .denied:
            Text("Denied").foregroundStyle(.secondary)
        case .blockedByOrganization:
            Label("Blocked", systemImage: "lock.fill").foregroundStyle(.secondary)
        }
    }

    private func decide(_ decision: ShellPermissionDecisions.HostDecision, for approval: ShellProviderApproval) {
        permissions.setProgram(
            decision, for: approval, runtimePermissions: runtimePermissions,
            onSessionDecisionsChange: onSessionDecisionsChange
        )
    }
}

struct ManagedSettingLabel: View {
    var body: some View {
        Label("Your organization decides this.", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
    }
}

struct SettingsFactRow<Trailing: View>: View {
    let title: String
    var isCode = false
    var detail: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(isCode ? .callout.monospaced() : .body)
                if let detail, !detail.isEmpty {
                    Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .frame(minHeight: 28)
    }
}
