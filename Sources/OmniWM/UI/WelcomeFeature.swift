// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct WelcomeFeatureContent: Equatable {
    enum Shortcut: Equatable {
        case assigned(String)
        case unassigned(String)
    }

    let shortcut: Shortcut?
    let detail: String
}

enum WelcomeFeature: CaseIterable, Identifiable {
    case barMenus
    case commandPalette
    case quakeTerminal
    case widgetPermissions

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .barMenus: String(localized: "Bar Menus")
        case .commandPalette: String(localized: "Command Palette")
        case .quakeTerminal: String(localized: "Quake Terminal")
        case .widgetPermissions: String(localized: "Widget Permissions")
        }
    }

    var systemImage: String {
        switch self {
        case .barMenus: "menubar.rectangle"
        case .commandPalette: "magnifyingglass"
        case .quakeTerminal: "terminal"
        case .widgetPermissions: "network.badge.shield.half.filled"
        }
    }

    var actionTitle: String {
        switch self {
        case .barMenus: String(localized: "Read Guide")
        case .commandPalette: String(localized: "Keyboard Shortcuts…")
        case .quakeTerminal: String(localized: "Quake Terminal Settings…")
        case .widgetPermissions: String(localized: "Network & Permissions…")
        }
    }

    var guideURL: URL? {
        let path = switch self {
        case .barMenus: "omnishell/guides/menus/"
        case .commandPalette: "features/command-palette/"
        case .quakeTerminal: "features/quake-terminal/"
        case .widgetPermissions: "omnishell/configuration/development/#permissions"
        }
        return URL(string: "https://omniwm.app/\(path)")
    }

    var destination: SettingsSection? {
        switch self {
        case .barMenus: nil
        case .commandPalette: .hotkeys
        case .quakeTerminal: .quakeTerminal
        case .widgetPermissions: .network
        }
    }

    private var command: HotkeyCommand? {
        switch self {
        case .barMenus: .openMenuAnywhere
        case .commandPalette: .openCommandPalette
        case .quakeTerminal: .presentation(.quakeTerminal)
        case .widgetPermissions: nil
        }
    }

    func content(bindings: [HotkeyBinding], quakeEnabled: Bool, barEnabled: Bool = true) -> WelcomeFeatureContent {
        let trigger = command.map { command in
            bindings.first { $0.command == command && !$0.binding.isUnassigned }?.binding ?? .unassigned
        }
        let shortcut = trigger.map { trigger -> WelcomeFeatureContent.Shortcut in
            let text = HotkeySettingsDisplayModel.displayString(for: trigger)
            return trigger.isUnassigned ? .unassigned(text) : .assigned(text)
        }
        let tryIt: String? = if case let .assigned(text) = shortcut {
            String(localized: "Press \(text) to try it now.")
        } else {
            nil
        }
        let detail = switch self {
        case .barMenus where !barEnabled:
            String(
                localized: "You’re using the macOS menu bar. Menu Anywhere opens the active app’s menus at the pointer."
            )
        case .barMenus where tryIt == nil:
            String(
                localized: "The Apple button on the bar opens the Apple menu, and the app name opens that app's menus. Menu Anywhere opens them at the pointer."
            )
        case .barMenus:
            String(
                localized: "The Apple button on the bar opens the Apple menu, and the app name opens that app's menus. Menu Anywhere opens them at the pointer; try it in another app."
            )
        case .commandPalette:
            sentences(
                String(localized: "Search windows, apps, files, the clipboard, app menus and OmniWM commands."),
                tryIt
            )
        case .quakeTerminal:
            sentences(
                String(
                    localized: "A terminal that drops down over any app, on any Space. Choose Ghostty, Kitty or foot."
                ),
                quakeEnabled ? tryIt : String(localized: "Turn it on in Quake Terminal Settings.")
            )
        case .widgetPermissions:
            String(
                localized: "Widgets ask the first time they contact a server, and programs ask before they run. Weather and Lyrics have their own switches."
            )
        }
        return WelcomeFeatureContent(shortcut: shortcut, detail: detail)
    }

    private func sentences(_ first: String, _ second: String?) -> String {
        second.map { "\(first) \($0)" } ?? first
    }
}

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
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.tertiary))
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
                    if let url = feature.guideURL {
                        Link("Read Guide", destination: url).accessibilityLabel("Read the \(feature.title) guide")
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
