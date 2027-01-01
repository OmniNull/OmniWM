// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct WelcomeAllow: View {
    static let size = NSSize(width: 820, height: 420)
    private static let obstacleHeight = 96.0

    let flow: WelcomeFlow
    let quit: () -> Void

    @State private var watch: PrivacyAccessWatch?
    @State private var showsShortcuts = false

    static func size(for flow: WelcomeFlow) -> NSSize {
        guard flow.step == .ready || !flow.stage.isBesideSettings else { return WelcomeSettingsHelper.size }
        let obstacles = Double(flow.obstacles.count) * obstacleHeight
        let extra = flow.step == .ready && flow.shortcuts != nil ? WelcomeShortcutsCard.height + obstacles : obstacles
        return NSSize(width: size.width, height: size.height + max(0, extra - obstacleHeight))
    }

    var body: some View {
        Group {
            if flow.step == .ready {
                KeyboardLegendsReader(content: ready)
            } else if flow.stage.isBesideSettings {
                WelcomeSettingsHelper(
                    guide: PrivacyGuide(for: flow.stage), wayOut: "Quit OmniWM", leave: quit,
                    check: flow.permissionsChanged, open: flow.openSettings, restart: flow.restart
                )
            } else {
                ask
            }
        }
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
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
        ) { _ in flow.permissionsChanged() }
    }

    private var ask: some View {
        WelcomePictured(profile: flow.layout, parts: flow.parts, current: .permission) {
            Label("Needed to start", systemImage: "lock.shield").foregroundStyle(.tint)
        } content: {
            Text("Let OmniWM arrange your windows").font(.system(size: 25, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(
                "OmniWM moves the windows of every app and listens for its shortcuts. macOS calls that “\(PrivacyPage.windowControl.name)”."
            )
            .font(.system(size: 14))
            VStack(alignment: .leading, spacing: 5) {
                Text("This is broad access").fontWeight(.semibold)
                Text(
                    "OmniWM can see what’s in other apps and act for you. A report you record about a problem can include shortcuts you pressed."
                )
                .foregroundStyle(.secondary)
            }
            .font(.system(size: 13))
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsPanel(cornerRadius: 14)
        } footer: {
            Text("If macOS asks, choose Open System Settings. OmniWM shows you what to click there.")
            Spacer(minLength: 16)
            WelcomeMainButton(title: "Continue…", action: flow.ask)
        }
    }

    private func ready(_ legends: KeyboardLegends) -> some View {
        let isClear = flow.obstacles.isEmpty
        let steering = flow.shortcuts.flatMap { $0.isOn ? $0.set.printed(on: legends) : nil }
        return WelcomePictured(
            profile: flow.layout, parts: flow.parts, current: flow.parts.last ?? .permission, steering: steering
        ) {
            Label("That’s all OmniWM needs", systemImage: "checkmark.circle.fill")
                .foregroundStyle(SettingsTint.mint.color)
        } content: {
            Text(isClear ? "OmniWM is ready" : "Almost ready").font(.system(size: 25, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(readyDetail).font(.system(size: 14))
            ForEach(flow.obstacles) { obstacle in
                WelcomeQuestion(
                    title: obstacle.title, detail: obstacle.detail, icon: obstacle.icon, tint: obstacle.tint
                ) {
                    wayOut(of: obstacle).buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                }
            }
            if let shortcuts = flow.shortcuts {
                WelcomeShortcutsCard(shortcuts: Binding(
                    get: { flow.shortcuts ?? shortcuts }, set: { flow.shortcuts = $0 }
                ), legends: legends)
            }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if flow.mustLogOutFirst, flow.start != nil {
                    Text("OmniWM goes on from here when you open it again.")
                }
                if let set = steering {
                    Button("See all shortcuts…") { showsShortcuts = true }
                        .buttonStyle(.link).foregroundStyle(.tint)
                        .popover(isPresented: $showsShortcuts) { WelcomeAllShortcuts(set: set) }
                }
            }
            Spacer(minLength: 16)
            if isClear {
                WelcomeMainButton(title: "Arrange My Windows", action: flow.arrangeWindows)
            } else if flow.mustLogOutFirst {
                Button("Quit OmniWM", action: quit).buttonBorderShape(.capsule).controlSize(.large)
            } else {
                Button("Continue Anyway", action: flow.arrangeWindows)
                    .buttonBorderShape(.capsule).controlSize(.large)
            }
        }
    }
}

extension WelcomeAllow {
    @ViewBuilder private func wayOut(of obstacle: WelcomeObstacle) -> some View {
        if case let .sameKeys(app) = obstacle {
            Button("Quit \(app)") { WelcomeObstacle.snappingApp?.terminate() }
        } else if let url = URL(string: WindowTilingSettingsProbe.desktopAndDockSettingsURLString) {
            Button("Open…") { NSWorkspace.shared.open(url) }
        }
    }

    private var readyDetail: String {
        switch flow.obstacles.count {
        case 0:
            let moves = "Your open windows move into place now. All of them stay open."
                + (flow.shortcuts == nil ? " Your shortcuts stay as they are." : "")
            return flow.parts.contains(.practice) ? moves + " Then you try a few things with them." : moves
        case 1: return "One thing still gets in OmniWM’s way."
        case 2: return "Two things still get in OmniWM’s way."
        default: return "A few things still get in OmniWM’s way."
        }
    }
}

extension LaunchPermissionsModel.Stage {
    var isBesideSettings: Bool {
        switch self {
        case .ask,
             .ready: false
        case .waiting,
             .someApps,
             .shortcutsBlocked,
             .afterRestart: true
        }
    }
}

struct WelcomeMainButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action).buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            .controlSize(.large).keyboardShortcut(.defaultAction)
    }
}

struct WelcomePictured<Eyebrow: View, Content: View, Footer: View>: View {
    let profile: WelcomeProfile?
    let parts: [WelcomePart]
    let current: WelcomePart
    var steering: HotkeySet?
    @ViewBuilder let eyebrow: Eyebrow
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                Canvas { context, size in
                    var backdrop = context
                    backdrop.drawBackdrop(.dusk, in: CGRect(origin: .zero, size: size), radius: 0)
                }
                let way: WelcomeSampleDesktop.Way = profile == .tiling ? .fit : .keep
                Group {
                    if let steering { WelcomeSteering(set: steering, way: way) }
                    else { WelcomeSampleDesktop(way: way, hasOpened: true, ready: true) }
                }
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                .padding(.horizontal, 22)
            }
            .frame(width: 300)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                WelcomeSteps(current: current, parts: parts).padding(.bottom, 10)
                eyebrow.font(.system(size: 13, weight: .semibold))
                content.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 0) { footer }
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(EdgeInsets(top: 22, leading: 34, bottom: 24, trailing: 34))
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
