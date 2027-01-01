// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct PermissionsSettingsPage: View {
    private static let mac = SettingsGroup(
        title: "Mac permissions", icon: "lock.shield", tint: .blue, otherAnchors: [MacPermissionRows.anchor]
    )
    private static let services = SettingsGroup(
        title: "Online services", icon: "globe", tint: .mint, keys: [.weatherService, .lyricsService]
    )
    private static let links = SettingsGroup(
        title: "Opening links", icon: "link", tint: .blue, otherAnchors: ["Opening Links"]
    )
    fileprivate static let widgets = SettingsGroup(
        title: "What widgets can reach", icon: "square.grid.2x2", tint: .purple,
        otherAnchors: [NetworkPermissionsPage.widgetsAnchor], isTrailing: true
    )
    fileprivate static let programs = SettingsGroup(
        title: "Programs that come with widgets", icon: "terminal", tint: .orange,
        otherAnchors: [NetworkPermissionsPage.programsAnchor], isTrailing: true
    )

    static let groups = [mac, services, links, widgets, programs]

    let settings: SettingsStore
    let controller: WMController
    let navigation: SettingsNavigationModel
    @State private var problem: String?
    @State private var isLoaded = false

    private var configuration: ShellConfigurationCoordinator {
        controller.workspaceBarManager.shellConfiguration
    }

    var body: some View {
        let context = SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo)
        let permissions = controller.workspaceBarManager.shellPermissions.snapshot
        let page = NetworkPermissionsPage(
            declarations: configuration.networkDeclarations, catalog: configuration.catalog,
            apps: controller.shellAppWindowManager.permissionDescriptors, permissions: permissions,
            pending: controller.workspaceBarManager.shellPermissionPrompts?.pending ?? [],
            saved: settings.shellPermissions.decisions
        )
        VStack(spacing: 14) {
            ForEach(problems(permissions.managed), id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .settingsPanel(cornerRadius: 20, tint: .pink)
            }
            SettingsGroupList(
                groups: Self.groups.map { $0.adding(anchors: page.anchors(in: $0.id)) }, context: context,
                navigation: navigation,
                extra: { group in
                    switch group.id {
                    case Self.mac.id: MacPermissionRows(settings: settings, controller: controller)
                    case Self.services.id: services(permissions)
                    case Self.links.id: links(page.links)
                    case Self.widgets.id: widgets(page)
                    default: programs(page, managed: permissions.managed)
                    }
                },
                after: { _ in EmptyView() }
            )
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .task {
            do { try await configuration.ensureLoaded() }
            catch { problem = error.localizedDescription }
            isLoaded = true
        }
        .shellSettingsError($problem, title: "Unable to Refresh Shell Settings")
    }

    private func problems(_ policy: ShellManagedPolicy) -> [String] {
        let names = policy.invalidKeys.map(\.rawValue).formatted(.list(type: .and))
        let policyError = "Your organization’s policy for OmniWM has invalid values for \(names). OmniWM applies the most restrictive setting until the policy is fixed."
        return [
            configuration.metadataError, settings.shellPermissions.localApprovalError,
            policy.invalidKeys.isEmpty ? nil : policyError
        ].compactMap(\.self)
    }

    @ViewBuilder private func services(_ permissions: ShellNetworkPermissions.Snapshot) -> some View {
        if ShellBuiltInService.allCases
            .contains(where: { permissions.access($0) == .blocked }) { ManagedSettingLabel() }
    }

    @ViewBuilder private func links(_ links: [NetworkPermissionsPage.Link]) -> some View {
        SettingsCaption(
            "Widgets and styles from Community or GitHub can open a page when you click them. For anything else, OmniWM asks first."
        )
        ForEach(links) { PermissionLinkRow(row: $0, permissions: settings.shellPermissions) }
    }

    @ViewBuilder private func widgets(_ page: NetworkPermissionsPage) -> some View {
        if page.widgets.isEmpty, !isLoaded {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity)
        } else {
            SettingsCaption(
                page.widgets.isEmpty && configuration.metadataError == nil
                    ? "None of your widgets goes online by itself."
                    : "Only the servers it names, and OmniWM asks the first time. A change counts from the next request."
            )
        }
        ForEach(page.widgets) { widget in
            Divider()
            PermissionWidget(widget: widget, permissions: settings.shellPermissions)
                .settingsAnchor(page.anchor(of: widget))
        }
    }

    @ViewBuilder private func programs(_ page: NetworkPermissionsPage, managed: ShellManagedPolicy) -> some View {
        SettingsCaption(
            page.programs.isEmpty && isLoaded && configuration.metadataError == nil
                ? "None of your widgets brings one along."
                : "A program can do whatever you can on this Mac. OmniWM asks before it runs the first time and after every change."
        )
        ForEach(page.programs) { program in
            Divider()
            PermissionProgramRow(
                program: program, permissions: settings.shellPermissions,
                runtimePermissions: controller.workspaceBarManager.shellPermissions,
                onSessionDecisionsChange: controller.workspaceBarManager.refreshShellPermissionConsumers
            )
            .settingsAnchor(page.anchor(of: program))
        }
        if !managed.providersAllowed { ManagedSettingLabel() }
    }
}

extension NetworkPermissionsPage {
    fileprivate func anchors(in group: String) -> [String] {
        switch group {
        case PermissionsSettingsPage.widgets.id: widgets.compactMap(anchor(of:))
        case PermissionsSettingsPage.programs.id: programs.compactMap(anchor(of:))
        default: []
        }
    }

    fileprivate func anchor(of widget: Widget) -> String? {
        let same = widgets.filter { $0.anchor == widget.anchor }
        let shown = same.first { $0.hosts.contains(where: \.declared) } ?? same.first
        return shown?.id == widget.id ? widget.anchor : nil
    }

    fileprivate func anchor(of program: Program) -> String? {
        let isFirst = programs.first { $0.anchor == program.anchor }?.id == program.id
        return isFirst && !widgets.contains { $0.anchor == program.anchor } ? program.anchor : nil
    }
}
