// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct WelcomeSystemChecks: View {
    @State private var permissions: [LaunchPermissionKind: Bool] = [:]
    @State private var spaces = DisplaySpacesMode.unavailable
    @State private var stageManager: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach([LaunchPermissionKind.accessibility, .inputMonitoring]) { kind in
                row(kind.title, detail: kind.detail, status: permissionStatus(kind), destination: kind.settingsURL)
            }
            row(
                String(localized: "Displays have separate Spaces"),
                detail: String(
                    localized: "Turn this on under Mission Control so OmniWM can manage windows. After changing it, log out of macOS and back in."
                ),
                status: spaces == .unavailable ? nil : spaces == .enabled,
                destination: desktopSettingsURL
            )
            row(
                String(localized: "Stage Manager"),
                detail: String(localized: "For tiling, turn Stage Manager off in Desktop & Dock."),
                status: stageManager,
                destination: desktopSettingsURL
            )
            Button("Check Again", action: refresh)
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private var desktopSettingsURL: URL? {
        URL(string: WindowTilingSettingsProbe.desktopAndDockSettingsURLString)
    }

    private func permissionStatus(_ kind: LaunchPermissionKind) -> String {
        guard let granted = permissions[kind] else { return String(localized: "Unknown") }
        return granted ? String(localized: "Granted") : String(localized: "Not Granted")
    }

    private func row(_ title: String, detail: String, status: Bool?, destination: URL?) -> some View {
        row(
            title,
            detail: detail,
            status: status
                .map { $0 ? String(localized: "On") : String(localized: "Off") } ?? String(localized: "Unknown"),
            destination: destination
        )
    }

    private func row(_ title: String, detail: String, status: String, destination: URL?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Text(status).font(.callout).foregroundStyle(.secondary)
                Spacer()
                if let destination {
                    Link("Open Settings", destination: destination).accessibilityLabel("Open \(title) settings")
                }
            }
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func refresh() {
        let environment = LaunchPermissionEnvironment.live
        permissions = [
            .accessibility: environment.accessibilityGranted(),
            .inputMonitoring: environment.inputMonitoringGranted()
        ]
        spaces = SkyLight.shared.displaysHaveSeparateSpaces
        let domain = "com.apple.WindowManager"
        MissionControlGestureProbe.synchronizePreferences(in: domain)
        stageManager = (MissionControlGestureProbe.readPreference("GloballyEnabled", in: domain) as? NSNumber)?
            .boolValue
    }
}
