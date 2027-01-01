// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct MacPermissionRows: View {
    nonisolated static let anchor = "Mac Permissions"

    let settings: SettingsStore
    @State private var needed = LaunchPermissionsModel()
    @State private var model: FeatureAccessModel
    @State private var watch: PrivacyAccessWatch?

    init(settings: SettingsStore, controller: WMController) {
        self.settings = settings
        _model = State(initialValue: FeatureAccessModel(
            features: FeatureAccess.allCases,
            environment: .live(controller)
        ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsFactRow(
                title: "Arrange windows and hear shortcuts",
                detail: "Needed. macOS calls it “\(neededPage.name)”."
            ) {
                button(for: neededAnswer, restart: needed.restart, setUp: needed.openSettings)
            }
            Divider()
            SettingsCaption("Everything else is optional.")
            ForEach(model.features) { feature in
                let isOutOfReach = model.access[feature] != .granted && model.way(of: feature) == .nowhere
                SettingsFactRow(title: feature.title, detail: isOutOfReach ? FeatureAccess.outOfReach : feature.use) {
                    if !isOutOfReach {
                        button(for: model.access[feature] ?? .unknown) { model.restart(for: feature) } setUp: {
                            model.ask(feature)
                        }
                    }
                }
                if model.waiting == feature, model.access[feature] != .afterRestart {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(
                            PrivacyGuide(for: feature, questionsBlocked: model.questionsBlocked).steps,
                            id: \.self
                        ) {
                            Text(LocalizedStringKey($0))
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary).padding(.leading, 12)
                }
            }
            if !settings.workspaceBar.enabled {
                SettingsCaption("OmniWM’s bar is off. Turn it on to see its widgets.")
            }
            Divider()
            SettingsCaption(
                "macOS may ask for Reminders, Automation or the microphone later, when you use something that needs them."
            )
            HStack {
                SettingsCaption("Take a permission back in System Settings.")
                Spacer(minLength: 12)
                Button("Open Privacy & Security…") { NSWorkspace.shared.open(PrivacyPage.overview) }
            }
        }
        .onAppear {
            watch = PrivacyAccessWatch(refresh)
            refresh()
        }
        .onDisappear { watch = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private var neededAnswer: PrivacyAnswer {
        switch needed.stage {
        case .ready: .granted
        case .afterRestart: .afterRestart
        default: .denied
        }
    }

    private var neededPage: PrivacyPage {
        needed.snapshot.isComplete ? .windowControl : needed.page
    }

    private func refresh() {
        needed.refresh()
        model.refresh()
    }

    @ViewBuilder private func button(
        for answer: PrivacyAnswer, restart: @escaping () -> Void, setUp: @escaping () -> Void
    ) -> some View {
        switch answer {
        case .granted: Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(SettingsTint.mint.color)
        case .afterRestart: Button(PrivacyGuide.restartTitle, action: restart)
        default: Button("Set Up…", action: setUp)
        }
    }
}
