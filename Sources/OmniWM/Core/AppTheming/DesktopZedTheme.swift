// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum DesktopZedTheme {
    private static let relativePath = ".config/zed/themes/omniwm.json"
    static let path = "~/" + relativePath
    static let lightName = "OmniWM Desktop Light"
    static let darkName = "OmniWM Desktop Dark"

    static func plan(palette: AppThemePalette, engine: AppThemeEngine) throws -> (AppThemeTarget, AppThemeEngine) {
        let output = AppThemeOutputPolicy.resolve(engine.policy.home).appendingPathComponent(relativePath)
        var scopedEngine = engine
        scopedEngine.policy = engine.policy.restricted(to: output.deletingLastPathComponent())
        let variants: [[String: Any]] = [
            ["name": lightName, "appearance": "light", "style": style(palette.light)],
            ["name": darkName, "appearance": "dark", "style": style(palette.dark)]
        ]
        let family: [String: Any] = [
            "$schema": "https://zed.dev/schema/themes/v0.2.0.json",
            "name": "OmniWM Desktop",
            "author": "OmniWM",
            "themes": variants
        ]
        let data = try JSONSerialization.data(
            withJSONObject: family, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        let text = String(decoding: data, as: UTF8.self) + "\n"
        let target = AppThemeTarget(
            id: "desktop-zed", name: "Zed", outputs: [AppThemeOutput(path: output.path, template: .text(text))],
            reload: nil
        )
        return (target, scopedEngine)
    }

    private static let roles: [String: ShellRole] = [
        "background": .background,
        "surface.background": .surface,
        "elevated_surface.background": .elevatedSurface,
        "border": .border,
        "border.variant": .border,
        "border.focused": .accent,
        "element.background": .elevatedSurface,
        "element.hover": .surface,
        "element.selected": .accentContainer,
        "ghost_element.hover": .elevatedSurface,
        "ghost_element.selected": .accentContainer,
        "text": .foreground,
        "text.muted": .secondaryForeground,
        "text.placeholder": .mutedForeground,
        "text.disabled": .mutedForeground,
        "text.accent": .accent,
        "icon": .foreground,
        "icon.muted": .secondaryForeground,
        "icon.accent": .accent,
        "editor.background": .background,
        "editor.foreground": .foreground,
        "editor.gutter.background": .background,
        "editor.line_number": .mutedForeground,
        "editor.active_line_number": .foreground,
        "editor.active_line.background": .surface,
        "editor.indent_guide": .border,
        "panel.background": .surface,
        "panel.focused_border": .accent,
        "pane.focused_border": .accent,
        "title_bar.background": .surface,
        "title_bar.inactive_background": .surface,
        "status_bar.background": .surface,
        "toolbar.background": .surface,
        "tab_bar.background": .surface,
        "tab.active_background": .background,
        "tab.inactive_background": .surface,
        "search.match_background": .accentContainer,
        "link_text.hover": .accent,
        "error": .error,
        "warning": .warning,
        "success": .success,
        "created": .green,
        "modified": .yellow,
        "deleted": .red,
        "terminal.background": .background,
        "terminal.ansi.background": .background,
        "terminal.foreground": .foreground
    ]

    private static let captures = [
        "comment": "base03", "comment.doc": "base03", "string": "base0B", "string.escape": "base0C",
        "keyword": "base0E", "preproc": "base0E", "number": "base09", "boolean": "base09",
        "constant": "base09", "type": "base0A", "constructor": "base0A", "function": "base0D",
        "variable": "base05", "variable.parameter": "base05", "property": "base08", "tag": "base08",
        "operator": "base0C", "punctuation": "base05", "diff.plus": "base0B", "diff.minus": "base08"
    ]

    private static func style(_ scheme: AppThemePalette.Scheme) -> [String: Any] {
        var style: [String: Any] = roles.compactMapValues { scheme.roles[$0]?.hex }
        let ansiNames = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white"]
        for (name, color) in zip(ansiNames + ansiNames.map { "bright_" + $0 }, scheme.ansi) {
            style["terminal.ansi.\(name)"] = color.hex
        }
        style["syntax"] = captures.compactMapValues { key in
            scheme.base16[key].map { ["color": $0.hex] }
        }
        let player: [String: ShellRole] = ["cursor": .accent, "background": .accent, "selection": .accentContainer]
        style["players"] = [player.compactMapValues { scheme.roles[$0]?.hex }]
        let accentRoles: [ShellRole] = [.accent, .secondaryAccent, .tertiaryAccent]
        style["accents"] = accentRoles.compactMap { scheme.roles[$0]?.hex }
        return style
    }
}
