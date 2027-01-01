// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

enum PrivacyPage: String, CaseIterable, Sendable {
    case windowControl = "Accessibility"
    case inputMonitoring = "ListenEvent"
    case screenRecording = "ScreenCapture"
    case fullDiskAccess = "AllFiles"
    case systemAudio = "AudioCapture"
    case location = "LocationServices"
    case calendars = "Calendars"
    case reminders = "Reminders"
    case bluetooth = "Bluetooth"

    enum Words: String {
        case recentlyRequested = "ACCESSIBILITY_ADD_MENU_RECENTLY_REQUESTED"
        case overrideProtections = "ACCESSIBILITY_ADD_BYPASS"
        case chooseApps = "ACCESSIBILITY_ADD_CHOOSE_APPS"
        case allowOverride = "ACCESSIBILITY_BYPASS_ALLOW"
        case entireMac = "ACCESSIBILITY_DESTINATIONS_GLOBAL_SWITCH"
        case bypassProtections = "FDA_ASK_BYPASS"
        case turnOnFullDiskAccess = "FDA_REVIEW_ALLOW"
        case confirm = "BYPASS_APPROVAL_OK"
    }

    private static let names = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.name()) })

    private static let settings = Bundle(
        path: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex"
    )

    static let overview = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!

    var url: URL {
        URL(string: "\(Self.overview.absoluteString)?Privacy_\(rawValue)")!
    }

    var name: String {
        Self.names[self] ?? englishName
    }

    var englishName: String {
        switch self {
        case .windowControl:
            if #available(macOS 27.3, *) { "System & App Protection Override" }
            else { "Device Control and Data Access" }
        case .inputMonitoring: "Input Monitoring"
        case .screenRecording: "Screen & System Audio Recording"
        case .fullDiskAccess: "Full Disk Access"
        case .systemAudio: "System Audio Recording Only"
        case .location: "Location Services"
        case .calendars: "Calendars"
        case .reminders: "Reminders"
        case .bluetooth: "Bluetooth"
        }
    }

    private var key: String {
        switch self {
        case .windowControl: "ACCESSIBILITY"
        case .inputMonitoring: "LISTEN_EVENT"
        case .screenRecording: "SCREEN_CAPTURE_HEADER"
        case .fullDiskAccess: "ALL_FILES"
        case .systemAudio: "AUDIO_CAPTURE_HEADER"
        case .location: "LOCATION_SERVICES"
        case .calendars: "CALENDARS"
        case .reminders: "REMINDERS"
        case .bluetooth: "BLUETOOTH"
        }
    }

    func name(languages: [String] = SystemActionName.systemLanguages) -> String {
        Self.text(key, languages: languages) ?? englishName
    }

    static func text(_ words: Words, languages: [String] = SystemActionName.systemLanguages) -> String? {
        text(words.rawValue, languages: languages)
    }

    @MainActor
    func open() {
        NSWorkspace.shared.open(url)
    }

    private static func text(_ key: String, languages: [String]) -> String? {
        let text = settings?.localizedString(
            forKey: key, value: nil, table: nil, localizations: languages.map { Locale.Language(identifier: $0) }
        )
        return text == key ? nil : text
    }
}
