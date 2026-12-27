// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension ShellTheme {
    func desktopBorderGradient(_ node: SettingsLuauValue?, name: String, problems: inout [String]) -> BorderGradient {
        let context = "Theme \(name): [borderGradient]"
        var entries: [String: SettingsLuauValue] = [:]
        if case let .record(table)? = node {
            ShellConfig.unknownKeys(in: table, known: ["light", "dark"], of: context, &problems)
            entries = table
        } else if node != nil {
            ShellConfig.report("\(context) must be a table", &problems)
        }

        func stops(dark: Bool) -> (start: SettingsColor, end: SettingsColor) {
            let key = dark ? "dark" : "light"
            func color(_ entry: SettingsLuauValue) -> NSColor? {
                guard case let .string(text) = entry else { return nil }
                if let role = ShellRole(name: text) { return resolvedColor(role, dark: dark) }
                return NSColor(shellHex: text)
            }
            if let value = entries[key] {
                if case let .list(pair) = value, pair.count == 2,
                   let start = color(pair[0]), let end = color(pair[1])
                {
                    return (Self.borderStop(start, dark: dark), Self.borderStop(end, dark: dark))
                }
                ShellConfig.report(
                    "\(context) \(key) must contain two palette role names or #RRGGBB / #RRGGBBAA colors",
                    &problems
                )
            }
            return (
                Self.borderStop(resolvedColor(.accent, dark: dark), dark: dark),
                Self.borderStop(resolvedColor(.tertiaryAccent, dark: dark), dark: dark)
            )
        }

        let light = stops(dark: false)
        let dark = stops(dark: true)
        return BorderGradient(
            enabled: true, start: light.start, end: light.end, direction: BorderGradient.default.direction,
            dark: BorderGradientColors(start: dark.start, end: dark.end)
        )
    }

    private static func borderStop(_ color: NSColor, dark: Bool) -> SettingsColor {
        var resolved: CGColor?
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { resolved = color.cgColor }
        let rgba = ShellRGBA(resolved ?? color.cgColor)
        return SettingsColor(red: rgba.red, green: rgba.green, blue: rgba.blue, alpha: rgba.alpha)
    }
}
