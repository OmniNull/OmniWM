// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct RuleApplicationSection: View {
    @Binding var draft: AppRuleDraft
    let row: String?
    let controller: WMController

    @Environment(SettingsApps.self) private var apps: SettingsApps?
    @State private var runningApps: [RunningAppInfo] = []
    @State private var isPickerPresented = false
    @State private var selectedApp: RunningAppInfo?
    @State private var search = ""

    var body: some View {
        let app = apps?.apps[draft.bundleId]
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                AppRuleIcon(app: app, size: 46)
                VStack(alignment: .leading, spacing: 5) {
                    Text(app?.name ?? displayName).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    RuleTextField(prompt: "Bundle ID", value: $draft.bundleId) {
                        var proposed = draft
                        proposed.bundleId = $0
                        return proposed.bundleIdError
                    }
                    .help("Use the app’s runtime bundle ID, or leave it blank to match by app name or title.")
                    .settingsField(.appRules, row: row, leaf: "bundleId")
                }
                Button("Choose App…") {
                    search = ""
                    runningApps = controller.runningAppsForRulePicker()
                    isPickerPresented = true
                }
                .popover(isPresented: $isPickerPresented) { picker }
                .settingsField(.appRules, row: row, leaf: "bundleId", "appNameSubstring")
            }
            if let selectedApp,
               selectedApp.bundleId == draft.bundleId || selectedApp.appName == draft.appNameSubstring,
               let size = selectedApp.trackedWindowSize
            {
                Button {
                    var next = draft
                    next.minWidth = size.width
                    next.minHeight = size.height
                    next.minWidthEnabled = true
                    next.minHeightEnabled = true
                    draft = next
                } label: {
                    Label(
                        "Use current size as minimum · \(Int(size.width)) × \(Int(size.height)) px",
                        systemImage: "arrow.down.document"
                    )
                }
                .settingsField(.appRules, row: row, leaf: "minWidth", "minHeight")
            }
            Divider()
            AppRuleMatcherEditor(draft: $draft, row: row)
        }
    }

    private var displayName: String {
        if draft.appNameMatcherEnabled, !draft.appNameSubstring.isEmpty { return draft.appNameSubstring }
        if !draft.bundleId.isEmpty { return "Application" }
        return "Any app"
    }

    private var picker: some View {
        let matches = search.isEmpty ? runningApps : runningApps.filter {
            $0.appName.localizedCaseInsensitiveContains(search) || $0.bundleId?
                .localizedCaseInsensitiveContains(search) == true
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Running Apps").font(.headline)
            TextField("Find a running app", text: $search)
            if matches.isEmpty {
                SettingsCaption("No matching apps")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matches) { app in
                            Button {
                                selectedApp = app
                                draft.selectApplication(bundleId: app.bundleId, appName: app.appName)
                                isPickerPresented = false
                            } label: { RunningAppRow(app: app).contentShape(.rect) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 280)
                .scrollIndicators(.visible)
            }
        }
        .padding(14)
        .frame(width: 390)
        .onExitCommand { isPickerPresented = false }
    }
}

private struct RunningAppRow: View {
    let app: RunningAppInfo

    var body: some View {
        HStack(spacing: 8) {
            if let icon = app.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "app")
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(app.appName)
                    .font(.body)
                    .foregroundStyle(.primary)
                Text(app.bundleId ?? "No bundle ID")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let windowSize = app.trackedWindowSize {
                Text("\(Int(windowSize.width))×\(Int(windowSize.height))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(app.appName), \(app.bundleId ?? "no bundle ID")")
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        guard let windowSize = app.trackedWindowSize else {
            return "Running application"
        }
        return "\(Int(windowSize.width)) by \(Int(windowSize.height)) pixels"
    }
}
