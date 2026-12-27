// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct WelcomeFeatureRow: View {
    let feature: WelcomeFeature
    let content: WelcomeFeatureContent
    let onOpenSettings: @MainActor (SettingsSection) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: feature.systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(feature.title).font(.headline)
                    Spacer(minLength: 0)
                    switch content.shortcut {
                    case let .assigned(shortcut):
                        Text(shortcut)
                            .font(.callout)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.tertiary) }
                    case let .unassigned(label):
                        Text(label)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    case nil:
                        EmptyView()
                    }
                }
                Text(content.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if let guideURL = feature.guideURL {
                        Link("Read Guide", destination: guideURL).accessibilityLabel("Read the \(feature.title) guide")
                    }
                    Spacer()
                    if let destination = feature.destination {
                        Button(feature.actionTitle) { onOpenSettings(destination) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }
}
