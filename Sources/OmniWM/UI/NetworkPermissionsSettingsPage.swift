// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct NetworkPermissionsSettingsPage: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController
    @Environment(SettingsNavigationModel.self) private var navigation
    @State private var problem: String?
    @State private var loaded = false

    private enum ScrollTarget: Hashable {
        case widget(String)
        case program(ShellProviderApproval.Key)
    }

    private var configuration: ShellConfigurationCoordinator {
        controller.workspaceBarManager.shellConfiguration
    }

    var body: some View {
        let decisions = settings.shellPermissions.decisions
        let permissions = controller.workspaceBarManager.shellPermissions.snapshot
        let page = NetworkPermissionsPage(
            declarations: configuration.networkDeclarations, catalog: configuration.catalog,
            apps: controller.shellAppWindowManager.permissionDescriptors,
            permissions: permissions, pending: controller.workspaceBarManager.shellPermissionPrompts?.pending ?? [],
            saved: decisions
        )
        ScrollViewReader { proxy in
            Form {
                if let error = configuration.metadataError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let error = settings.shellPermissions.localApprovalError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !permissions.managed.invalidKeys.isEmpty {
                    policyErrorSection(permissions.managed.invalidKeys)
                }
                widgetsSection(page.widgets)
                ForEach(page.widgets) { widget in
                    NetworkPermissionsWidgetSection(widget: widget, permissions: settings.shellPermissions)
                        .id(ScrollTarget.widget(widget.id))
                }
                programsSection(page.programs, managed: permissions.managed)
                linksSection(page.links)
                servicesSection(decisions.services, permissions: permissions)
            }
            .formStyle(.grouped)
            .onChange(of: scrollTarget(in: page), initial: true) { _, target in
                guard let target else { return }
                proxy.scrollTo(target, anchor: .top)
                navigation.reflect(SettingsRoute(section: .network))
            }
        }
        .task {
            do { try await configuration.ensureLoaded() }
            catch { problem = error.localizedDescription }
            loaded = true
        }
        .shellSettingsError($problem, title: "Unable to Refresh Shell Settings")
    }

    private func scrollTarget(in page: NetworkPermissionsPage) -> ScrollTarget? {
        guard let anchor = navigation.route.anchor else { return nil }
        let live = page.widgets.first { $0.anchor == anchor && $0.hosts.contains(where: \.declared) }
        if let widget = live ?? page.widgets.first(where: { $0.anchor == anchor }) {
            return .widget(widget.id)
        }
        return page.programs.first { $0.anchor == anchor }.map { .program($0.id) }
    }

    private func policyErrorSection(_ keys: [ShellManagedPolicy.Key]) -> some View {
        let names = keys.map(\.rawValue).formatted(.list(type: .and))
        return Section {
            Label(
                "Your organization’s policy for OmniWM has invalid values for \(names). OmniWM applies the most restrictive setting until the policy is fixed.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .foregroundStyle(.red)
        }
    }

    private func widgetsSection(_ widgets: [NetworkPermissionsPage.Widget]) -> some View {
        Section {
            if widgets.isEmpty, !loaded {
                ProgressView().frame(maxWidth: .infinity)
            } else if widgets.isEmpty, configuration.metadataError == nil {
                SettingsCaption("No installed widget declares a network server.")
            } else {
                SettingsCaption(
                    "Widgets can reach only the servers they declare. OmniWM asks the first time a widget connects to a server you haven’t decided on. Changes take effect on the widget’s next request."
                )
            }
        } header: {
            Text("Widgets")
        }
        .id(NetworkPermissionsPage.widgetsAnchor)
    }

    private func programsSection(
        _ programs: [NetworkPermissionsPage.Program],
        managed: ShellManagedPolicy
    ) -> some View {
        Section("Programs") {
            ForEach(programs) { program in
                NetworkPermissionsProgramRow(
                    program: program, permissions: settings.shellPermissions,
                    runtimePermissions: controller.workspaceBarManager.shellPermissions,
                    onSessionDecisionsChange: controller.workspaceBarManager.refreshShellPermissionConsumers
                )
                .id(ScrollTarget.program(program.id))
            }
            if programs.isEmpty, loaded, configuration.metadataError == nil {
                SettingsCaption("No installed widget includes a native program.")
            }
            if !managed.providersAllowed {
                ManagedSettingLabel()
            }
            SettingsCaption(
                "A program runs as you, with full access to your files and network. OmniWM asks before it first runs and again whenever it changes."
            )
        }
        .id(NetworkPermissionsPage.programsAnchor)
    }

    private func linksSection(_ links: [NetworkPermissionsPage.Link]) -> some View {
        Section("Opening Links") {
            ForEach(links) { row in
                NetworkPermissionsLinkRow(row: row, permissions: settings.shellPermissions)
            }
            SettingsCaption(
                "Widgets and styles from Community or GitHub open web pages and app links when you click them. OmniWM asks before one opens a link any other way."
            )
        }
    }

    private func servicesSection(
        _ services: ShellPermissionDecisions.Services,
        permissions: ShellNetworkPermissions.Snapshot
    ) -> some View {
        Section("Built-in Services") {
            serviceToggle(.weather, enabled: services.weather, permissions: permissions) {
                Text("Weather")
                Text(
                    "Sends the city or coordinates you set for weather to \(ShellBuiltInService.weather.hosts.sorted().formatted(.list(type: .and)))."
                )
            }
            .settingsField(.shellPermissionsServicesWeather)
            serviceToggle(.lyrics, enabled: services.lyrics, permissions: permissions) {
                Text("Lyrics")
                Text(
                    "Sends the playing track’s title, artist, album, and length to \(ShellBuiltInService.lyrics.hosts.sorted().formatted(.list(type: .and))) to find synced lyrics."
                )
            }
            .settingsField(.shellPermissionsServicesLyrics)
            if ShellBuiltInService.allCases.contains(where: { permissions.access($0) == .blocked }) {
                ManagedSettingLabel()
            }
        }
        .id(NetworkPermissionsPage.servicesAnchor)
    }

    private func serviceToggle(
        _ service: ShellBuiltInService,
        enabled: Bool,
        permissions: ShellNetworkPermissions.Snapshot,
        @ViewBuilder label: () -> some View
    ) -> some View {
        let blocked = permissions.access(service) == .blocked
        return Toggle(isOn: Binding(
            get: { enabled && !blocked },
            set: { settings.shellPermissions.setServiceEnabled($0, service: service) }
        ), label: label)
            .disabled(blocked)
    }
}

private struct NetworkPermissionsWidgetSection: View {
    let widget: NetworkPermissionsPage.Widget
    let permissions: ShellPermissionSettings

    var body: some View {
        let rowIndex = permissions.decisions.widgets.firstIndex { $0.principal == widget.principal }
        Section {
            Text(verbatim: widget.principal.source)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            if let purpose = widget.purpose {
                VStack(alignment: .leading, spacing: 2) {
                    Text("The widget’s own description").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: purpose)
                }
            }
            ForEach(widget.hosts) { host in
                LabeledContent {
                    hostControls(host)
                } label: {
                    Text(verbatim: host.name).font(.body.monospaced())
                    if !host.declared {
                        Text("Not currently declared")
                    } else if host.declaredByShellConfig {
                        Text("Declared by your shell.luau")
                    }
                }
                .settingsField(.shellPermissionsWidgets, index: rowIndex, element: host.name, leaf: "allowed", "denied")
            }
            if widget.hosts.contains(where: { $0.state == .blockedByOrganization }) {
                ManagedSettingLabel()
            }
            if widget.hosts.contains(where: { $0.decision != nil }) {
                Button("Reset") {
                    permissions.setNetwork(nil, hosts: widget.hosts.map(\.name), for: widget.principal)
                }
                .settingsField(.shellPermissionsWidgets, index: rowIndex, leaf: "allowed", "denied")
            }
        } header: {
            Text(verbatim: widget.title)
        }
    }

    @ViewBuilder
    private func hostControls(_ host: NetworkPermissionsPage.Host) -> some View {
        if host.state == .awaitingLocalApproval {
            VStack(alignment: .trailing, spacing: 4) {
                Text("Allowed in your config").foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("Allow on This Mac") { setAccess(.allowed, for: host) }
                    Button("Deny") { setAccess(.denied, for: host) }
                    Button("Reset") { setAccess(nil, for: host) }
                }
            }
        } else if !host.declared {
            HStack(spacing: 8) {
                if host.state == .blockedByOrganization {
                    Label("Blocked", systemImage: "lock.fill").foregroundStyle(.secondary)
                } else {
                    Text(host.state == .denied ? "Denied" : "Allowed").foregroundStyle(.secondary)
                }
                Button("Reset") { setAccess(nil, for: host) }
            }
        } else if host.state == .blockedByOrganization {
            Label("Blocked", systemImage: "lock.fill").foregroundStyle(.secondary)
        } else {
            Picker("Access", selection: Binding(
                get: { host.decision },
                set: { setAccess($0, for: host) }
            )) {
                undecided(host).tag(ShellPermissionDecisions.HostDecision?.none)
                Text("Allowed").tag(ShellPermissionDecisions.HostDecision?.some(.allowed))
                Text("Denied").tag(ShellPermissionDecisions.HostDecision?.some(.denied))
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func setAccess(_ access: ShellPermissionDecisions.HostDecision?, for host: NetworkPermissionsPage.Host) {
        permissions.setNetwork(access, hosts: [host.name], for: widget.principal)
    }

    private func undecided(_ host: NetworkPermissionsPage.Host) -> Text {
        host.state == .allowedByOrganization ? Text("Allowed by your organization") : Text("Not asked")
    }
}

private struct NetworkPermissionsLinkRow: View {
    let row: NetworkPermissionsPage.Link
    let permissions: ShellPermissionSettings

    var body: some View {
        let link = row.decision
        LabeledContent {
            HStack(spacing: 8) {
                if row.awaitingLocalApproval {
                    Text("Allowed in your config").foregroundStyle(.secondary)
                    Button("Allow on This Mac") { permissions.setLink(.allowed, for: row.id) }
                } else {
                    Text(link.allowed ? "Allowed" : "Denied").foregroundStyle(.secondary)
                }
                if link.allowed {
                    Button("Revoke") { permissions.setLink(.denied, for: row.id) }
                } else {
                    Button("Allow") { permissions.setLink(.allowed, for: row.id) }
                }
                Button("Reset") { permissions.setLink(nil, for: row.id) }
            }
        } label: {
            Text(verbatim: link.name)
            Text(verbatim: link.source).font(.caption.monospaced()).textSelection(.enabled)
        }
        .settingsField(.shellPermissionsLinks, index: row.index)
    }
}

private struct NetworkPermissionsProgramRow: View {
    let program: NetworkPermissionsPage.Program
    let permissions: ShellPermissionSettings
    let runtimePermissions: ShellNetworkPermissions
    let onSessionDecisionsChange: @MainActor () -> Void

    var body: some View {
        let key = program.key
        let rowIndex = permissions.decisions.programs.firstIndex { $0.key == key }
        LabeledContent {
            HStack(spacing: 8) {
                trustControls
                if canReset {
                    Button("Reset") {
                        permissions.resetProgram(
                            key, runtimePermissions: runtimePermissions,
                            onSessionDecisionsChange: onSessionDecisionsChange
                        )
                    }
                }
            }
        } label: {
            Text(verbatim: program.title)
            if let version = key.version { Text("Version \(version)").font(.caption) }
            if !program.declared { Text("Not currently declared").font(.caption).foregroundStyle(.secondary) }
            Text(verbatim: key.command.joined(separator: " ")).font(.caption.monospaced())
            Text(verbatim: key.principal.source).font(.caption.monospaced()).textSelection(.enabled)
        }
        .settingsField(.shellPermissionsPrograms, index: rowIndex)
    }

    private var canReset: Bool {
        switch program.state {
        case .awaitingLocalApproval,
             .denied: true
        default: !program.declared
        }
    }

    @ViewBuilder private var trustControls: some View {
        switch program.state {
        case .notAsked:
            Text("Not asked").foregroundStyle(.secondary)
        case let .needsApproval(approval):
            Text("Needs approval").foregroundStyle(.secondary)
            Button("Deny") { setTrust(.denied, for: approval) }
            Button("Allow") { setTrust(.allowed, for: approval) }
        case let .awaitingLocalApproval(approval):
            Text("Allowed in your config").foregroundStyle(.secondary)
            Button("Deny") { setTrust(.denied, for: approval) }
            Button("Allow on This Mac") { setTrust(.allowed, for: approval) }
        case let .allowed(approval):
            Text("Allowed").foregroundStyle(.secondary)
            if program.declared { Button("Revoke") { setTrust(.denied, for: approval) } }
        case .denied:
            Text("Denied").foregroundStyle(.secondary)
        case .blockedByOrganization:
            Label("Blocked", systemImage: "lock.fill").foregroundStyle(.secondary)
        }
    }

    private func setTrust(_ decision: ShellPermissionDecisions.HostDecision, for approval: ShellProviderApproval) {
        permissions.setProgram(
            decision, for: approval, runtimePermissions: runtimePermissions,
            onSessionDecisionsChange: onSessionDecisionsChange
        )
    }
}

private struct ManagedSettingLabel: View {
    var body: some View {
        Label("This setting is managed by your organization.", systemImage: "lock.fill")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
