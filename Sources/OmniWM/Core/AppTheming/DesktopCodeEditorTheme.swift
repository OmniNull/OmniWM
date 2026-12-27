// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum DesktopCodeEditorTheme {
    static func target(app: DesktopThemeApp, path: String, scheme: AppThemePalette.Scheme) throws -> AppThemeTarget {
        // Base16 syntax colors are adjusted for contrast against the editor background.
        let syntax: [String: String] = [
            "comments": "base03", "strings": "base0B", "keywords": "base0E",
            "numbers": "base09", "types": "base0A", "functions": "base0D", "variables": "base05"
        ]
        let semantic: [String: String] = [
            "comment": "base03", "string": "base0B", "keyword": "base0E", "number": "base09",
            "class": "base0A", "type": "base0A", "function": "base0D", "method": "base0D",
            "variable": "base05", "parameter": "base05", "property": "base08"
        ]
        let settings: [String: Any] = [
            "workbench.colorCustomizations": workbenchColors(scheme),
            "editor.tokenColorCustomizations": syntax.compactMapValues { scheme.base16[$0]?.hex },
            "editor.semanticTokenColorCustomizations": [
                "rules": semantic.compactMapValues { scheme.base16[$0]?.hex }
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys])
        return AppThemeTarget(
            id: "desktop-\(app.rawValue.lowercased())",
            name: app.name,
            outputs: [
                AppThemeOutput(
                    path: path,
                    template: .text(String(decoding: data, as: UTF8.self)),
                    jsonSettings: .jsonc
                )
            ],
            reload: nil
        )
    }

    private static func workbenchColors(_ scheme: AppThemePalette.Scheme) -> [String: String] {
        let roles: [String: ShellRole] = [
            "foreground": .foreground,
            "descriptionForeground": .secondaryForeground,
            "focusBorder": .accent,
            "editor.background": .background,
            "editor.foreground": .foreground,
            "editorCursor.foreground": .accent,
            "editorLineNumber.foreground": .mutedForeground,
            "editorLineNumber.activeForeground": .foreground,
            "editor.lineHighlightBackground": .surface,
            "editor.selectionBackground": .accentContainer,
            "editor.selectionForeground": .accentContainerForeground,
            "editorWidget.background": .elevatedSurface,
            "editorGroupHeader.tabsBackground": .surface,
            "tab.activeBackground": .background,
            "tab.activeForeground": .foreground,
            "tab.activeBorderTop": .accent,
            "tab.inactiveBackground": .surface,
            "tab.inactiveForeground": .secondaryForeground,
            "sideBar.background": .surface,
            "sideBar.foreground": .foreground,
            "activityBar.background": .surface,
            "activityBar.foreground": .foreground,
            "activityBar.inactiveForeground": .mutedForeground,
            "activityBar.activeBorder": .accent,
            "statusBar.background": .surface,
            "statusBar.foreground": .foreground,
            "titleBar.activeBackground": .surface,
            "titleBar.activeForeground": .foreground,
            "panel.background": .background,
            "panel.border": .border,
            "list.activeSelectionBackground": .accentContainer,
            "list.activeSelectionForeground": .accentContainerForeground,
            "list.hoverBackground": .elevatedSurface,
            "terminal.background": .background,
            "terminal.foreground": .foreground
        ]
        var workbench = roles.compactMapValues { scheme.roles[$0]?.hex }
        let ansiNames = ["Black", "Red", "Green", "Yellow", "Blue", "Magenta", "Cyan", "White"]
        for (index, color) in scheme.ansi.enumerated() {
            let variant = index >= ansiNames.count ? "Bright" : ""
            workbench["terminal.ansi\(variant)\(ansiNames[index % ansiNames.count])"] = color.hex
        }
        return workbench
    }
}
