// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct WelcomeExtras: View {
    static let size = NSSize(width: 920, height: 580)

    let model: FeatureAccessModel
    let parts: [WelcomePart]
    let next: () -> Void

    @State private var watch: PrivacyAccessWatch?
    @State private var showsLater = false

    var body: some View {
        Group {
            if let feature = model.waiting {
                WelcomeSettingsHelper(
                    guide: PrivacyGuide(
                        for: feature, answer: model.access[feature] ?? .unknown,
                        questionsBlocked: model.questionsBlocked
                    ),
                    wayOut: model.isWaitingAtTourStop ? "Skip This" : "Back to the List",
                    leave: model.leaveSettings, check: model.refresh, open: model.openSettings,
                    restart: { model.restart(for: feature) }
                )
            } else {
                list
            }
        }
        .onAppear {
            watch = PrivacyAccessWatch(model.refresh)
            model.refresh()
        }
        .onDisappear { watch = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh()
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            WelcomeSteps(current: .extras, parts: parts).frame(maxWidth: .infinity)
            Text("What would you like to add?").font(.system(size: 26, weight: .bold)).padding(.top, 18)
                .accessibilityAddTraits(.isHeader)
            Text(
                parts.contains(.practice)
                    ? "OmniWM has all it needs, so these are optional. The pictures already help in the practice that comes next."
                    : "OmniWM has all it needs, so these are optional. You find them again in Settings under Permissions."
            )
            .font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 4)
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 6) {
                    ForEach(model.features) { row($0) }
                }
                .frame(width: 380)
                WelcomeExtraDetail(model: model, feature: model.selected)
            }
            .padding(.top, 20)
            Spacer(minLength: 12)
            footer
        }
        .padding(EdgeInsets(top: 22, leading: 34, bottom: 24, trailing: 34))
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func row(_ feature: FeatureAccess) -> some View {
        let isSelected = model.selected == feature
        return Button { model.select(feature) } label: {
            HStack(spacing: 12) {
                Image(systemName: feature.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(feature.tint.badge, in: .rect(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 8) {
                        Text(feature.title).font(.system(size: 14, weight: .semibold))
                        if feature == .previews, model.access[feature] == .unknown || model.access[feature] == .denied {
                            Text("Recommended").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tint)
                                .padding(.horizontal, 7).padding(.vertical, 1)
                                .background(.tint.opacity(0.18), in: .capsule)
                        }
                    }
                    Text(feature.page.name).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                switch model.access[feature] {
                case .granted:
                    Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(SettingsTint.mint.color)
                        .font(.system(size: 12, weight: .semibold))
                case .afterRestart:
                    Text("After a restart").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                default:
                    if model.way(of: feature) == .nowhere {
                        Text("Not on this Mac").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 54)
            .contentShape(.rect)
            .settingsPanel(cornerRadius: 13, isHovered: isSelected)
            .overlay {
                if isSelected { RoundedRectangle(cornerRadius: 13).strokeBorder(.tint, lineWidth: 2) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if model.remaining == nil {
                if !model.missing.isEmpty {
                    Button("Set Up Everything…", action: model.startTour)
                        .buttonBorderShape(.capsule).controlSize(.large)
                    Text("One after the other. Skip any of them, you find them again in Settings.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Button("Back to the List", action: model.endTour).buttonBorderShape(.capsule).controlSize(.large)
            }
            Spacer(minLength: 12)
            Button("What else may macOS ask?") { showsLater = true }.buttonStyle(.link)
                .popover(isPresented: $showsLater) { later }
            if model.remaining == nil { WelcomeMainButton(title: "Next", action: next) }
        }
        .font(.system(size: 12))
    }

    private var later: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Only when you use it").fontWeight(.semibold)
            ForEach([
                ("Reminders", "when you add a widget with your tasks."),
                ("Automation", "when you run a command in your terminal, or log out from the bar."),
                ("Microphone", "when a program in OmniWM’s terminal wants to record.")
            ], id: \.0) { name, reason in
                Text("**\(name)** \(reason)")
            }
        }
        .font(.system(size: 13))
        .fixedSize(horizontal: false, vertical: true)
        .padding(18)
        .frame(width: 330, alignment: .leading)
    }
}

struct WelcomeExtraDetail: View {
    let model: FeatureAccessModel
    let feature: FeatureAccess

    private var isOn: Bool {
        model.access[feature] == .granted
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                picture(isOn ? "Without it" : "Now", isOn: false)
                picture(isOn ? "Now" : "With it", isOn: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(feature.promise).font(.system(size: 17, weight: .bold))
                Text(feature.use).font(.system(size: 13))
                Text(isOutOfReach ? FeatureAccess.outOfReach : feature.cost).font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            answer
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .settingsPanel(cornerRadius: 18)
        .frame(height: 354)
    }

    private var isOutOfReach: Bool {
        !isOn && model.way(of: feature) == .nowhere
    }

    private var button: String {
        model.access[feature] == .afterRestart ? PrivacyGuide.restartTitle : "Set Up…"
    }

    private func setUp() {
        if model.access[feature] == .afterRestart { model.restart(for: feature) } else { model.ask(feature) }
    }

    private func picture(_ title: String, isOn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            FeatureAccessPicture(feature: feature, isOn: isOn).frame(height: 116)
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var answer: some View {
        HStack(spacing: 14) {
            if model.isAtTourStop, let position = model.tourPosition {
                Text("\(position) of \(model.tour.count)").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if model.isAtTourStop { Button("Skip This", action: model.skip).buttonStyle(.link) }
            if isOn {
                Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(SettingsTint.mint.color)
                    .fontWeight(.semibold)
            } else if !isOutOfReach {
                if model.isAtTourStop {
                    WelcomeMainButton(title: button, action: setUp)
                } else {
                    Button(button, action: setUp).buttonBorderShape(.capsule).controlSize(.large)
                }
            }
            if model.remaining != nil, !model.isAtTourStop {
                WelcomeMainButton(title: "Go On", action: model.resumeTour)
            }
        }
        .font(.system(size: 13))
    }
}
