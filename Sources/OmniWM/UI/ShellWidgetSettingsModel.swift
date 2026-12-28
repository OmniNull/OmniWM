// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ShellWorldClockEntry: Codable, Equatable, Identifiable {
    var id: UUID = .init()
    var label: String
    var zone: String

    enum CodingKeys: String, CodingKey {
        case label, zone
    }
}

enum ShellWidgetSettingsModel {
    static func fields(widget: String, config: ShellConfig) -> [String: ShellServiceValue] {
        guard let bytes = config.widgetSettings[widget] else { return [:] }
        return (try? ShellServiceValue.decode(bytes).fields) ?? [:]
    }

    static func values(widget: String, config: ShellConfig) -> [String: ShellComponentValue] {
        fields(widget: widget, config: config).compactMapValues { value in
            if case let .object(fields) = value, fields.isEmpty { return .strings([]) }
            return value.componentValue
        }
    }

    static func clocks(config: ShellConfig) -> [ShellWorldClockEntry] {
        let entries = fields(widget: "world-clock", config: config)["zones"]?.values ?? []
        let clocks = entries.compactMap { value -> ShellWorldClockEntry? in
            guard let fields = value.fields, let label = fields["label"]?.string,
                  let zone = fields["zone"]?.string else { return nil }
            return ShellWorldClockEntry(label: label, zone: zone)
        }
        return clocks.isEmpty ? [
            ShellWorldClockEntry(label: "London", zone: "Europe/London"),
            ShellWorldClockEntry(label: "Tokyo", zone: "Asia/Tokyo")
        ] : clocks
    }

    static func validClocks(_ clocks: [ShellWorldClockEntry]) -> Bool {
        !clocks.isEmpty && clocks.count <= 64 && clocks.allSatisfy {
            !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && $0.label.count <= 128 && TimeZone(identifier: $0.zone) != nil
        }
    }

    static func title(_ value: String, for option: String? = nil) -> String {
        if option == "clickMode", let mode = StatusItemClickMode(rawValue: value) {
            return mode == .menu ? "OmniWM" : "Native"
        }
        return titles[value] ?? ShellBarLayout.widgetTitle(value)
    }

    private static let titles: [String: String] = [
        "icon_and_text": "Icon and Title",
        "icon_only": "Icon Only",
        "text_only": "Title Only",
        "themed": "Themed Icon and Readout",
        "mirror": "Live Menu-Bar Capture",
        "native": "App Popover / Click",
        "meters": "Meters",
        "gauge": "Gauges",
        "graph": "Graphs",
        "beside": "Beside Icon",
        "inside": "Inside Icon",
        "off": "Off",
        "none": "Off",
        "auto": "Automatic",
        "main": "Main",
        "side": "Side",
        "expanded": "Expanded Only",
        "toggle": "Toggle Expansion",
        "expand": "Expand",
        "collapse": "Collapse",
        "settings": "Settings",
        "next": "Next Widget",
        "previous": "Previous Widget",
        "pills": "Pills",
        "underline": "Underline",
        "dots": "Dots",
        "numbers": "Numbers",
        "minimal": "Minimal",
        "solid": "Solid",
        "translucent": "Translucent",
        "up": "Up",
        "down": "Down",
        "left": "Left",
        "right": "Right",
        "both": "Both",
        "pointer": "Pointer",
        "scroll": "Scroll",
        "overview": "Overview",
        "audio": "Audio",
        "media": "Media",
        "calendar": "Calendar",
        "weather": "Weather",
        "system": "System",
        "commands": "Commands",
        "windows": "Windows",
        "menu": "Menu",
        "clipboard": "Clipboard",
        "applications": "Applications",
        "files": "Files",
        "loaded": "Loaded",
        "loading": "Loading",
        "failed": "Failed",
        "fallback": "Using built-in fallback"
    ]

    static func description(_ widget: String) -> String {
        switch ShellSlotID.base(widget) {
        case "workspaces": "Workspaces, app icons, and window navigation."
        case "active-window": "The focused app and window title."
        case "clock": "Local time and an optional date."
        case "world-clock": "Time in the places you choose."
        case "stats",
             "system-stats": "CPU, memory, and system activity."
        case "volume": "Volume, audio devices, and per-app levels."
        case "weather": "Current weather and the forecast for your location."
        case "media": "Now Playing and playback controls."
        case "calendar": "Upcoming events and your calendar."
        case "privacy": "Camera, microphone, recording, and location in use."
        case "control-center": "Audio, media, calendar, weather, and system controls."
        case "battery",
             "battery-details": "Battery charge and power information."
        case "launcher": "Open the command palette."
        case "apple-menu": "Native Apple menu commands and privacy indicators."
        case "app-menu": "Menus for the focused app."
        case "scratchpads": "Your scratchpad windows."
        case "wifi-networks": "Wi-Fi status and nearby networks you can join."
        case "status-item": "Pin any macOS menu-bar app icon or live readout to the bar."
        case "hidden-bar",
             "hidden-bar-menu": "Show the menu-bar items you have hidden."
        default: "A widget from the selected style or your shell folder."
        }
    }

    static func region(id: String, values: [String: ShellComponentValue]) -> String {
        guard case let .strings(regions)? = values["regions"] else { return "auto" }
        let prefix = id + ":"
        return regions.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) } ?? "auto"
    }

    static func regions(
        id: String, placement: String, components: [ShellComponentInstance], values: [String: ShellComponentValue]
    ) -> ShellComponentValue {
        .strings(components.compactMap { component in
            let region = component.id == id ? placement : region(id: component.id, values: values)
            return region == "auto" ? nil : component.id + ":" + region
        })
    }

    static func rgba(_ value: String) -> SIMD4<Double>? {
        guard value.hasPrefix("#"), value.count == 7 || value.count == 9,
              let integer = UInt64(value.dropFirst(), radix: 16) else { return nil }
        let bits = value.count == 7 ? integer << 8 | 255 : integer
        return SIMD4(
            Double((bits >> 24) & 255) / 255,
            Double((bits >> 16) & 255) / 255,
            Double((bits >> 8) & 255) / 255,
            Double(bits & 255) / 255
        )
    }
}
