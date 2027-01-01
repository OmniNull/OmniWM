// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreBluetooth
import CoreGraphics
import CoreLocation
import EventKit
import OmniWMIPC

enum ShellSettingsPreviewSamples {
    private struct Window {
        let token: WindowToken
        let bundle: String
        let name: String
        let title: String

        var id: String {
            IPCWindowOpaqueID.encode(pid: token.pid, windowId: token.windowId, sessionToken: "")
        }
    }

    private static let seconds = 1_791_924_120.0
    private static let focused = Window(
        token: .init(pid: 0, windowId: 1), bundle: "com.apple.Safari", name: "Safari", title: "A quiet afternoon"
    )
    private static let windows = [
        focused,
        Window(
            token: .init(pid: 0, windowId: 2), bundle: "com.apple.Notes", name: "Notes", title: "Ideas for the weekend"
        ),
        Window(token: .init(pid: 0, windowId: 3), bundle: "com.apple.Terminal", name: "Terminal", title: "Projects")
    ]

    static func bundle(ofWindow id: String) -> String? {
        windows.first { $0.id == id }?.bundle
    }

    static func values(
        style: ShellBarStyle,
        islandSize: CGSize?,
        dark: Bool,
        scale: CGFloat,
        surface: ShellIslandData? = nil
    ) -> [String: [UInt8]] {
        var samples: [ShellDataKey: (inout ShellValueWriter) -> Void] = [
            .clock: { $0.string("16:42") }, .date: { $0.string("Tue, Oct 13") }, .seconds: { $0.number(seconds) },
            .cpu: { $0.number(18) }, .memory: { $0.number(42) }, .gpu: { $0.number(12) }, .disk: { $0.number(34) },
            .battery: { $0.number(76) }, .charging: { $0.bool(false) },
            .volume: { $0.number(45) }, .muted: { $0.bool(false) },
            .network: ShellNetworkRate(down: 1_200_000, up: 240_000).write,
            .workspace: { $0.string("1") }, .app: { $0.string(focused.name) }, .bundle: { $0.string(focused.bundle) },
            .title: { $0.string(focused.title) }, .vars: { $0.map(0) },
            .menuApp: ShellMenuApp(pid: focused.token.pid, name: focused.name, bundle: focused.bundle).write,
            .appearance: ShellAppearance(dark: dark).write,
            .media: media.write,
            .weather: weather.write,
            .calendar: calendar.write,
            .wifi: wifi.write,
            .connection: ShellConnection(kind: ShellConnection.InterfaceType.wifi.kind, interface: "en0").write,
            .privacy: ShellPrivacy().write,
            .bluetooth: ShellBluetooth(power: true, access: ShellBluetooth.access(.allowedAlways)).write,
            .user: ShellUser(name: "Alex", account: "alex").write,
            .hiddenBar: ShellHiddenBarData().write,
            .statusItems: statusItems.write,
            .workspaces: { writer in
                writer.array(workspaces.count)
                for workspace in workspaces { workspace.write(into: &writer) }
            },
            .bar: bar(style: style, scale: surface?.scale ?? scale).write
        ]
        if let island = surface ?? islandSize.map({ island(size: $0, scale: scale) }) {
            samples[.island] = island.write
        }
        return samples.reduce(into: [:]) { values, sample in
            var writer = ShellValueWriter()
            sample.value(&writer)
            values[sample.key.rawValue] = writer.bytes
        }
    }

    static func monitor(holding size: CGSize = .zero, scale: CGFloat = 1, isMain: Bool? = nil) -> Monitor {
        let frame = CGRect(x: 0, y: 0, width: max(size.width, 1440), height: max(size.height, 900))
        return Monitor(
            id: .init(displayId: 0), displayId: 0, frame: frame,
            visibleFrame: CGRect(x: 0, y: 0, width: frame.width, height: frame.height - 24),
            hasNotch: false, backingScale: scale, name: "Sample display", isMain: isMain
        )
    }

    private static let workspaces = [
        ShellWorkspace(id: "1", name: "1", focused: true, visible: true, windows: 2),
        ShellWorkspace(id: "2", name: "2", focused: false, visible: false, windows: 1),
        ShellWorkspace(id: "3", name: "3", focused: false, visible: false, windows: 0)
    ]

    private static let statusItems = ShellStatusItemsData(items: [
        ShellStatusItemSnapshot(
            id: "\(focused.bundle)#0", bundleID: focused.bundle, ordinal: 0, appName: "App", identifier: "",
            title: "Ready", detail: "", mirrorImage: nil, mirrorWidth: 18, mirrorHeight: 18, running: true
        )
    ])

    private static let media = ShellMedia(
        title: "Golden Hour", artist: "Sample artist", album: "Afternoon", app: "Music", bundle: "com.apple.Music",
        playing: true, duration: 240, elapsed: 78, rate: 1, sampledAt: seconds, shuffle: false, repeatMode: .off
    )

    private static let weather = ShellWeather(
        temp: 19, feels: 18, high: 21, low: 12, rain: 10, wind: 9, humidity: 48, code: 1, day: true, unit: "°C",
        place: "Sample city"
    )

    private static let wifi = ShellWiFi(
        power: true, connected: true, ssid: "Home", rssi: -48, location: ShellWiFi.location(.authorizedAlways)
    )

    private static let calendar = ShellCalendar(
        access: CalendarReader.name(of: .fullAccess),
        month: ShellCalendarMonth(
            title: "October 2026", year: 2026, month: 10, days: 31, offset: 3, today: 13,
            weekdays: ["M", "T", "W", "T", "F", "S", "S"], marked: [13]
        )
    )

    private static func island(size: CGSize, scale: CGFloat) -> ShellIslandData {
        let monitor = monitor(holding: size, scale: scale, isMain: true)
        return ShellIslandData(
            monitor: monitor, geometry: ShellIslandGeometry(monitor: monitor, size: size), visible: true,
            fullscreen: false,
            navigation: IslandNavigationSnapshot(
                workspace: "1", name: "1", layout: ActiveLayoutKind.niri.rawValue, focused: focused.token,
                windows: windows.enumerated().map { index, window in
                    .init(
                        token: window.token, bundle: window.bundle, name: window.name, title: window.title,
                        column: index + 1
                    )
                },
                dwindleSplit: nil, dwindlePreselect: nil
            )
        )
    }

    private static func bar(style: ShellBarStyle, scale: CGFloat) -> ShellBarData {
        let monitor = monitor()
        let items = windows.map { window in
            let isFocused = window.token == focused.token
            return ShellBarItem(
                id: window.id, bundle: window.bundle, name: window.name, focused: isFocused, count: 1, hidden: 0,
                windows: [.init(id: window.id, title: window.title, focused: isFocused, hidden: false)]
            )
        }
        return ShellBarData(
            monitor: monitor.name, monitorId: monitor.id.displayIdentifier, scale: scale, style: style, workspaces: [
                .init(id: "1", name: "1", focused: true, windows: Array(items.prefix(2))),
                .init(id: "2", name: "2", focused: false, windows: Array(items.suffix(1))),
                .init(id: "3", name: "3", focused: false, windows: [])
            ]
        )
    }
}
