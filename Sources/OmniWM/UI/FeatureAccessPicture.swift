// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct FeatureAccessPicture: View {
    let feature: FeatureAccess
    let isOn: Bool

    var body: some View {
        ZStack {
            Canvas { context, size in
                var backdrop = context
                backdrop.drawBackdrop(.dusk, in: CGRect(origin: .zero, size: size), radius: 0)
            }
            if feature == .previews {
                HStack(spacing: 8) {
                    window("The last ferry", artwork: .reader, icon: "book.fill", tint: .orange)
                    window("Crossings", artwork: .landscape, icon: "photo.fill", tint: .blue)
                }
                .padding(12)
            } else {
                panel.padding(12)
            }
        }
        .clipShape(.rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.15)) }
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }

    private func window(
        _ title: String, artwork: SettingsDisplayPicture.Artwork, icon: String, tint: SettingsTint
    ) -> some View {
        VStack(spacing: 0) {
            ZStack {
                Color(white: 0.2)
                if isOn {
                    Canvas { context, size in
                        context.drawWindow(CGRect(origin: .zero, size: size), radius: 0, artwork: artwork, ready: true)
                    }
                } else {
                    Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(tint.badge, in: .rect(cornerRadius: 8))
                }
            }
            Text(title).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 18)
                .background(Color(white: 0.12))
        }
        .clipShape(.rect(cornerRadius: 7))
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: feature.symbol).font(.system(size: 11, weight: .semibold))
                Text(heading).font(.system(size: 11, weight: .bold))
                Spacer(minLength: 0)
                Text(trailing).foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                HStack(spacing: 6) {
                    Text(row.title).lineLimit(1)
                    Spacer(minLength: 4)
                    if let level = row.level {
                        Capsule().fill(.white.opacity(0.2)).frame(width: 62, height: 4)
                            .overlay(alignment: .leading) {
                                Capsule().fill(SettingsTint.blue.color).frame(width: 62 * level, height: 4)
                            }
                    } else {
                        Text(row.detail).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(.white)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.11, green: 0.12, blue: 0.16).opacity(0.94), in: .rect(cornerRadius: 10))
    }

    private struct Row: Identifiable {
        let title: String
        var detail = ""
        var level: Double?

        var id: String {
            title
        }
    }

    private var heading: String {
        switch feature {
        case .previews: ""
        case .appVolume: "Sound"
        case .wifiName: "Wi-Fi"
        case .events: "Today"
        case .bluetooth: "Bluetooth"
        case .notifications: "Notifications"
        }
    }

    private var trailing: String {
        switch feature {
        case .wifiName: "On"
        case .notifications: isOn ? "2" : ""
        default: ""
        }
    }

    private var rows: [Row] {
        switch (feature, isOn) {
        case (.previews, _): []
        case (.appVolume, false): [Row(title: "Mac", level: 0.7)]
        case (.appVolume, true):
            [Row(title: "Mac", level: 0.7), Row(title: "Music", level: 0.3), Row(title: "Podcasts", level: 0.9)]
        case (.wifiName, false): [Row(title: "Network name hidden", detail: "")]
        case (.wifiName, true): [Row(title: "Lakeside", detail: "Connected")]
        case (.events, false): [Row(title: "No events shown")]
        case (.events, true): [
                Row(title: "Coffee with Sam", detail: "11:00"),
                Row(title: "Train home", detail: "17:40")
            ]
        case (.bluetooth, false): [Row(title: "Devices hidden")]
        case (.bluetooth, true): [Row(title: "Headphones", detail: "78 %"), Row(title: "Keyboard", detail: "92 %")]
        case (.notifications, false): [Row(title: "Opens macOS’s list")]
        case (.notifications, true):
            [Row(title: "Your parcel is here", detail: "Now"), Row(title: "Mia: See you at 5?", detail: "9:12")]
        }
    }
}
