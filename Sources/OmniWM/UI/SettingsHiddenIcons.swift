// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
enum HiddenBarSettingsEdits {
    static func setHidden(
        _ hidden: Bool,
        bundleID: String,
        settings: SettingsStore,
        reconcile: () -> Void
    ) {
        var bundleIDs = settings.hiddenBar.hiddenBundleIDs
        if hidden {
            if !bundleIDs.contains(bundleID) {
                bundleIDs.append(bundleID)
            }
        } else {
            bundleIDs.removeAll { $0 == bundleID }
            setNativeMenu(false, bundleID: bundleID, hiddenBar: settings.hiddenBar)
        }
        let normalized = HiddenBarSettingsPolicy.normalizedBundleIDs(bundleIDs)
        guard settings.hiddenBar.hiddenBundleIDs != normalized else { return }
        settings.hiddenBar.hiddenBundleIDs = normalized
        reconcile()
    }

    static func setNativeMenu(_ native: Bool, bundleID: String, hiddenBar: HiddenBarSettings) {
        guard hiddenBar.nativeMenuBundleIDs.contains(bundleID) != native else { return }
        if native {
            hiddenBar.nativeMenuBundleIDs.append(bundleID)
        } else {
            hiddenBar.nativeMenuBundleIDs.removeAll { $0 == bundleID }
        }
    }

    static func openFullDiskAccessSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
        ) else { return }
        NSWorkspace.shared.open(url)
    }
}

struct SettingsHiddenIcons: View {
    let settings: SettingsStore
    let controller: WMController
    @State private var rows: [HiddenBarAppRow] = []
    @State private var editError: String?

    private var hidden: HiddenBarSettings {
        settings.hiddenBar
    }

    var body: some View {
        let isAvailable = controller.isHiddenBarHidingAvailable
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Tuck them away")
                Spacer()
                Toggle("Tuck them away", isOn: Binding(
                    get: { hidden.resolvedEnabled }, set: { setProfileValue($0, key: "enabled") }
                ))
                .settingsSwitch()
                .disabled(!isAvailable)
            }
            if isAvailable {
                SettingsCaption(
                    "Right-click or Option-click the OmniWM icon to see them below your bar. A click opens their menu."
                )
            } else {
                SettingsCaption(
                    "Needs Full Disk Access. Turn on OmniWM there, then quit and open it again."
                )
                Button("Open Full Disk Access…", action: HiddenBarSettingsEdits.openFullDiskAccessSettings)
            }
            if hidden.resolvedEnabled {
                VStack(alignment: .leading, spacing: 10) {
                    if rows.isEmpty { SettingsCaption("No app has an icon in the menu bar right now.") }
                    ForEach(rows) { row($0) }
                    Divider()
                    SettingsSliderRow(
                        label: "Hide again after",
                        value: Binding(get: { hidden.resolvedRehideIntervalSeconds }, set: {
                            setProfileValue(
                                HiddenBarSettingsPolicy.validatedRehideIntervalSeconds($0), key: "rehideIntervalSeconds"
                            )
                        }),
                        range: 2 ... 30, step: 1, valueText: "\(Int(hidden.resolvedRehideIntervalSeconds)) s"
                    )
                    SettingsCaption("Once you clicked one. It waits while its menu is open.")
                }
                .disabled(!isAvailable)
            }
            if let override = hidden.profileOverride {
                let style = controller.workspaceBarManager.shellConfiguration.styleTitle(override.profile)
                HStack {
                    SettingsCaption("Set for the style “\(style)”.")
                    Spacer(minLength: 12)
                    Button("As the Style Wants", action: reset)
                }
            }
        }
        .shellSettingsError($editError)
        .task(id: hidden.resolvedEnabled) {
            let allowance = controller.hiddenBarSystemSettingsAllowance()
            rows = hidden.resolvedEnabled
                ? HiddenBarAppRow.rows(allowance: allowance, selected: hidden.hiddenBundleIDs) : []
        }
    }

    private func row(_ row: HiddenBarAppRow) -> some View {
        let isHidden = hidden.hiddenBundleIDs.contains(row.bundleID)
        let opensNative = hidden.nativeMenuBundleIDs.contains(row.bundleID)
        return HStack(spacing: 9) {
            if let icon = row.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
            else { Image(systemName: "app.dashed").frame(width: 20) }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).lineLimit(1)
                if row.isOffInSystemSettings {
                    Text("Off in System Settings").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            if isHidden {
                Menu {
                    Button("A click opens OmniWM’s menu") { setNativeMenu(false, for: row) }
                    Button("A click opens its own menu") { setNativeMenu(true, for: row) }
                } label: { SettingsMenuLabel(text: opensNative ? "Its own menu" : "OmniWM’s menu") }
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .settingsField(.hiddenBarNativeMenuBundleIDs, row: row.bundleID)
            }
            Toggle(row.name, isOn: Binding(get: { isHidden }, set: { isHidden in
                HiddenBarSettingsEdits.setHidden(isHidden, bundleID: row.bundleID, settings: settings) {
                    controller.updateHiddenBarSettings()
                }
            }))
            .settingsSwitch()
        }
        .settingsField(.hiddenBarHiddenBundleIDs, row: row.bundleID)
    }

    private func setNativeMenu(_ native: Bool, for row: HiddenBarAppRow) {
        HiddenBarSettingsEdits.setNativeMenu(native, bundleID: row.bundleID, hiddenBar: hidden)
    }

    private func reset() {
        Task {
            do { try await ShellSettingsEdits.reset(table: "hiddenBar", settings: settings, controller: controller) }
            catch { editError = error.localizedDescription }
        }
    }

    private func setProfileValue(_ value: some Encodable, key: String) {
        Task {
            do {
                try await ShellSettingsEdits.set(
                    value, key: key, table: "hiddenBar", settings: settings, controller: controller
                )
            } catch { editError = error.localizedDescription }
        }
    }
}

struct HiddenBarAppRow: Identifiable {
    let bundleID: String
    let name: String
    let icon: NSImage?
    let isOffInSystemSettings: Bool

    var id: String {
        bundleID
    }

    static func rows(
        allowance: [String: Bool],
        selected: [String],
        applicationURL: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    ) -> [HiddenBarAppRow] {
        Set(allowance.keys).union(selected).compactMap { bundleID -> HiddenBarAppRow? in
            let url = applicationURL(bundleID)
            guard url != nil || selected.contains(bundleID) else { return nil }
            return HiddenBarAppRow(
                bundleID: bundleID,
                name: url.map { FileManager.default.displayName(atPath: $0.path) } ?? bundleID,
                icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) },
                isOffInSystemSettings: allowance[bundleID] == false
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
