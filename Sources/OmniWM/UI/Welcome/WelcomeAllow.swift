// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct WelcomeAllow: View {
    let flow: WelcomeFlow
    let quit: () -> Void

    @State private var asked: Set<LaunchPermissionKind> = []
    @State private var watch: PrivacyAccessWatch?

    static func size(for flow: WelcomeFlow) -> NSSize {
        NSSize(width: 760, height: flow.asksForPictures ? 280 : 400 + 78 * Double(flow.obstacles.count))
    }

    private var permissions: LaunchPermissionsModel {
        flow.permissions
    }

    private var title: String {
        if flow.asksForPictures { return "One more thing, if you like" }
        return flow.obstacles.isEmpty ? "macOS asks you two things" : "Before OmniWM starts"
    }

    private var detail: String {
        if flow.asksForPictures { return "OmniWM is ready. This is only about pictures." }
        return flow.obstacles.isEmpty ? "OmniWM goes on by itself as soon as you’ve allowed them."
            : "macOS asks you two things, and something else is still in the way."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 4)
            VStack(spacing: 10) {
                if flow.asksForPictures {
                    question(
                        .screenRecording, "May Overview show pictures of your windows?",
                        icon: "rectangle.on.rectangle", tint: .mint
                    )
                } else {
                    question(
                        .accessibility, "May OmniWM move your windows?", icon: "macwindow.on.rectangle", tint: .blue
                    )
                    question(.inputMonitoring, "May it hear your shortcuts?", icon: "keyboard", tint: .purple)
                    ForEach(flow.obstacles) { obstacle in
                        WelcomeQuestion(
                            title: obstacle.title, detail: obstacle.detail, icon: obstacle.icon, tint: obstacle.tint
                        ) {
                            if let url = URL(string: WindowTilingSettingsProbe.desktopAndDockSettingsURLString) {
                                Button("Open System Settings") { NSWorkspace.shared.open(url) }
                                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                            }
                        }
                    }
                }
            }
            .padding(.top, 22)
            if !flow.asksForPictures { notes }
            Spacer(minLength: 14)
            HStack {
                Button("Quit OmniWM", action: quit).buttonStyle(.link)
                Spacer()
                Button("Check Again", action: flow.permissionsChanged).buttonStyle(.link)
                if flow.asksForPictures || !flow.obstacles.isEmpty {
                    Button(flow.asksForPictures ? "Continue Without Pictures" : "Continue Anyway") {
                        flow.continueAfterPermissions()
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                    .disabled(!permissions.snapshot.requiredGranted)
                }
            }
        }
        .padding(EdgeInsets(top: 46, leading: 34, bottom: 24, trailing: 34))
        .frame(width: Self.size(for: flow).width, height: Self.size(for: flow).height)
        .onAppear {
            watch = PrivacyAccessWatch(flow.permissionsChanged)
            flow.permissionsChanged()
        }
        .onDisappear { watch = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            flow.permissionsChanged()
        }
        .onReceive(
            DistributedNotificationCenter.default().publisher(for: Notification.Name("com.apple.accessibility.api"))
                .receive(on: RunLoop.main)
        ) { _ in flow.permissionsChanged() }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("""
            OmniWM checks shortcuts and gestures on your Mac.
            If you record a problem, the report can include key combinations.
            """).foregroundStyle(.secondary)
            if !permissions.snapshot.screenRecordingGranted {
                HStack(spacing: 5) {
                    Text("Overview can show pictures of your windows too.").foregroundStyle(.secondary)
                    Button("Turn On Pictures…") { permissions.request(.screenRecording) }.buttonStyle(.link)
                }
            }
        }
        .font(.system(size: 12)).padding(.top, 18)
    }

    private func question(
        _ kind: LaunchPermissionKind, _ title: String, icon: String, tint: SettingsTint
    ) -> some View {
        WelcomeQuestion(title: title, detail: kind.title, icon: icon, tint: tint) {
            if permissions.snapshot.isGranted(kind) {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(SettingsTint.mint.color)
                    .fontWeight(.semibold)
            } else if asked.contains(kind), let url = kind.settingsURL {
                Button("Open System Settings") { NSWorkspace.shared.open(url) }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            } else {
                Button("Continue…") {
                    asked.insert(kind)
                    permissions.request(kind)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            }
        }
    }
}

struct WelcomeQuestion<Answer: View>: View {
    let title: String
    let detail: String
    let icon: String
    let tint: SettingsTint
    @ViewBuilder let answer: Answer

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(tint.badge, in: .rect(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            answer
        }
        .padding(13)
        .settingsPanel(cornerRadius: 16)
    }
}
