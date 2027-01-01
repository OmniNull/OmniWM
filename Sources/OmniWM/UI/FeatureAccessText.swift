// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension FeatureAccess {
    static let outOfReach = "This Mac’s security settings (AMFI is off) keep macOS from asking you about your calendars. The clock works without them."

    var title: String {
        switch self {
        case .previews: "Pictures of your windows"
        case .appVolume: "Volume for every app"
        case .wifiName: "Wi-Fi network name"
        case .events: "Events in the clock"
        case .bluetooth: "Bluetooth devices"
        case .notifications: "Notifications in the bar"
        }
    }

    var promise: String {
        switch self {
        case .previews: "Tell windows apart at a glance"
        case .appVolume: "Turn one app down"
        case .wifiName: "See which network you’re on"
        case .events: "See what’s next today"
        case .bluetooth: "Check your headphones"
        case .notifications: "Read them without leaving your window"
        }
    }

    var use: String {
        switch self {
        case .previews: "Overview and the window switcher show real pictures instead of app icons."
        case .appVolume: "Click the speaker in OmniWM’s bar and turn a single app down. Sound visualizers use this too."
        case .wifiName: "Click the Wi-Fi sign in OmniWM’s bar to see the name of your network."
        case .events: "Click the clock in OmniWM’s bar to see today’s events from your calendars."
        case .bluetooth: "OmniWM’s Control Center shows how many devices are connected. The Bluetooth widget also shows their batteries."
        case .notifications: "Click the bell in OmniWM’s bar to read and clear them. OmniWM can also hide menu bar icons then."
        }
    }

    var cost: String {
        switch self {
        case .previews: "macOS allows this together with recording the screen and its sound, and may ask once more at the first picture. OmniWM keeps the pictures in memory and doesn’t save a video."
        case .appVolume: "macOS calls it recording, because OmniWM has to pass the sound on. It doesn’t use the microphone."
        case .wifiName: "A network’s name can reveal where you are, so macOS asks for your location."
        case .events: "When OmniWM may read your events, macOS also lets it change them. OmniWM only reads them."
        case .bluetooth: "OmniWM shows the devices you’ve paired."
        case .notifications: "Full Disk Access also opens other protected files, like your mail, to OmniWM. That’s why macOS shows its strongest warning."
        }
    }

    var symbol: String {
        switch self {
        case .previews: "photo.on.rectangle.angled"
        case .appVolume: "speaker.wave.2.fill"
        case .wifiName: "wifi"
        case .events: "calendar"
        case .bluetooth: "headphones"
        case .notifications: "bell.fill"
        }
    }

    var tint: SettingsTint {
        switch self {
        case .previews: .blue
        case .appVolume: .purple
        case .wifiName: .mint
        case .events: .coral
        case .bluetooth: .blue
        case .notifications: .pink
        }
    }
}
