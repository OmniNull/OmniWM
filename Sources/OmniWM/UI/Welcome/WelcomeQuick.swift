// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct WelcomeQuick: View {
    @State var preset: WelcomePreset
    var problem: String?
    let use: (WelcomePreset) -> Void
    let back: () -> Void

    static let size = NSSize(width: 760, height: 580)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("What do you know already?").font(.system(size: 26, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text("Pick a starting point. OmniWM sets the layout and keys, and skips the practice.")
                .font(.system(size: 14))
                .foregroundStyle(.secondary).padding(.top, 4)
            VStack(spacing: 10) {
                ForEach(WelcomeProfile.allCases) { profile in choice(profile) }
            }
            .padding(.top, 20)
            VStack(spacing: 0) {
                row("Show OmniWM’s bar instead of the menu bar", \.showBar)
                Divider().padding(.leading, 14)
                row("Move windows smoothly", \.animations)
                Divider().padding(.leading, 14)
                row("Use OmniWM’s shortcuts, also in place of ones you changed", \.replaceShortcuts)
            }
            .settingsPanel(cornerRadius: 16)
            .padding(.top, 16)
            Spacer(minLength: 14)
            HStack {
                Button("Back", action: back).buttonStyle(.link)
                Spacer(minLength: 20)
                if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(.orange).lineLimit(2) }
                Button("Use This Setup") { use(preset) }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(EdgeInsets(top: 44, leading: 34, bottom: 24, trailing: 34))
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func row(_ title: String, _ value: WritableKeyPath<WelcomePreset, Bool?>) -> some View {
        Toggle(isOn: Binding(get: { preset[keyPath: value] == true }, set: { preset[keyPath: value] = $0 })) {
            Text(title).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(.horizontal, 14)
        .frame(height: 36)
    }

    private func choice(_ profile: WelcomeProfile) -> some View {
        let isChosen = preset.profile == profile
        return Button { preset.select(profile) } label: {
            HStack(spacing: 14) {
                Image(systemName: profile.icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(profile.tint.badge, in: .rect(cornerRadius: 11))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.title).font(.system(size: 14, weight: .semibold))
                    Text(profile.detail).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.system(size: 18))
                    .foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            .padding(13)
            .contentShape(.rect)
            .settingsPanel(cornerRadius: 16, isHovered: isChosen)
            .overlay {
                if isChosen { RoundedRectangle(cornerRadius: 16).strokeBorder(.tint, lineWidth: 2) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
