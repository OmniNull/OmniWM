// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct GeneralSettingsPage: View {
    private static let app = SettingsGroup(
        title: "OmniWM", icon: "power", tint: .blue, keys: [.updateChecks],
        otherAnchors: ["Startup", "Start at Login", "Open Login Items Settings...", "Check for Updates..."]
    )
    private static let file = SettingsGroup(
        title: "Settings file", icon: "doc.text", tint: .mint, otherAnchors: ["Configuration Files"], isTrailing: true
    )
    private static let widgets = SettingsGroup(
        title: "Your own widgets", icon: "folder", tint: .orange, otherAnchors: ["Shell Development"], isTrailing: true
    )
    private static let tools = SettingsGroup(
        title: "Other tools", icon: "puzzlepiece.extension", tint: .pink, keys: [.externalClaims, .automation]
    )
    private static let terminal = SettingsGroup(
        title: "In the Terminal", icon: "terminal", tint: .blue, otherAnchors: ["Command-Line Tools"], isTrailing: true
    )

    static let groups = [
        app, SettingsGroup(title: "This window", icon: "gearshape", tint: .purple, keys: [.tileSettings]), tools, file,
        widgets, terminal
    ]

    let settings: SettingsStore
    let controller: WMController
    let updateCoordinator: (any AppUpdateCoordinating)?
    let navigation: SettingsNavigationModel
    @State private var loginItems = LoginItemManager()

    private var menu: StatusMenuModel? {
        controller.statusBarController?.settingsMenuModel
    }

    var body: some View {
        SettingsGroupList(
            groups: Self.groups.filter { $0 != Self.terminal || menu?.ipcMenuEnabled == true },
            context: SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo),
            navigation: navigation,
            lead: { group in
                if group == Self.app {
                    about
                    login
                }
            },
            extra: { group in
                switch group {
                case Self.app:
                    Button("Look for Updates Now") { updateCoordinator?.checkForUpdatesManually() }
                        .disabled(updateCoordinator == nil)
                case Self.tools: if let status = controller.externalClaimsStatus { SettingsCaption(status) }
                case Self.file: SettingsFileActions(settings: settings)
                case Self.widgets:
                    SettingsWidgetSources(configuration: controller.workspaceBarManager.shellConfiguration)
                case Self.terminal: if let menu { SettingsCommandLine(menu: menu) }
                default: EmptyView()
                }
            },
            after: { _ in EmptyView() }
        )
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    private var about: some View {
        let issues = controller.diagnosticsIssues.count
        return HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
            Text("Version \(Bundle.main.appDisplayVersion ?? "")").font(.title3.bold())
            Spacer()
            Button { navigation.request(SettingsRoute(section: .diagnostics)) } label: {
                Label(
                    issues == 0 ? "All good" : issues == 1 ? "1 thing to look at" : "\(issues) things to look at",
                    systemImage: issues == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
                )
                .foregroundStyle(issues == 0 ? .green : .orange)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var login: some View {
        HStack {
            Text("Start OmniWM at login")
            Spacer()
            SettingsLoginSwitch(loginItems: loginItems)
        }
        .modifier(SettingsPinnable(block: .startAtLogin, display: nil))
        if loginItems.requiresApproval {
            SettingsCaption("macOS wants you to allow it first, under General, Login Items.")
            Button("Open Login Items…") { LoginItemManager.openLoginItemsSettings() }
        }
        if let error = loginItems.lastErrorDescription { SettingsCaption("That didn’t work: \(error)") }
    }
}
