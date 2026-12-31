// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

enum DiagnosticsIssueSeverity: Equatable {
    case warning
    case critical
}

enum DockEdge: String, Equatable {
    case left
    case right
    case bottom

    var displayName: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        case .bottom: "Bottom"
        }
    }

    var localizedName: String {
        switch self {
        case .left:
            "left"
        case .right:
            "right"
        case .bottom:
            "bottom"
        }
    }
}

struct DiagnosticsIssue: Identifiable, Equatable {
    enum Kind: Equatable {
        case accessibilityNotGranted
        case inputTapUnavailable(InputTapFailure)
        case hotkeyRegistration(command: String, reason: HotkeyRegistrationFailureReason)
        case hotkeyCoFireAdvisory(actionID: String, command: String, chord: String, advisory: String)
        case hotkeySidedHyper(actionID: String, command: String, chord: String, side: String)
        case fixedDock(monitorName: String, edge: DockEdge, inset: CGFloat, displayId: CGDirectDisplayID)
        case horizontalDisplayArrangement(
            firstName: String,
            secondName: String,
            firstDisplayId: CGDirectDisplayID,
            secondDisplayId: CGDirectDisplayID
        )
        case settingsPersistenceBlocked(reason: String)
        case settingsInvalidRejected(reason: String)
        case settingsTOMLImportFailed(reason: String)
        case tomlImported(TOMLImportNotice)
        case configScriptFailed(message: String)
        case configScriptShortcutConflict(message: String)
        case flexRecipesAwaitingReview(count: Int)
        case flexRecipeRegistryFailed(message: String)
    }

    let kind: Kind
    let configFileURL: URL?

    init(kind: Kind, configFileURL: URL? = nil) {
        self.kind = kind
        self.configFileURL = configFileURL
    }

    var isScriptConfigIssue: Bool {
        switch kind {
        case .configScriptFailed,
             .configScriptShortcutConflict: true
        default: false
        }
    }

    var opensConfigFileDirectly: Bool {
        switch kind {
        case .configScriptFailed,
             .configScriptShortcutConflict,
             .settingsTOMLImportFailed,
             .tomlImported: true
        default: false
        }
    }

    var id: String {
        switch kind {
        case .accessibilityNotGranted: "accessibility"
        case .inputTapUnavailable: "input-tap"
        case let .hotkeyRegistration(command, _): "hotkey:\(command)"
        case let .hotkeyCoFireAdvisory(actionID, _, _, _): "hotkey-advisory:\(actionID)"
        case let .hotkeySidedHyper(actionID, _, _, _): "hotkey-sided-hyper:\(actionID)"
        case let .fixedDock(_, edge, _, displayId): "fixedDock:\(displayId):\(edge.rawValue)"
        case let .horizontalDisplayArrangement(_, _, first, second): "displayArrangement:\(first):\(second)"
        case .settingsPersistenceBlocked: "settings-persistence-blocked"
        case .settingsInvalidRejected: "settings-invalid-rejected"
        case .settingsTOMLImportFailed: "settings-toml-import-failed"
        case .tomlImported: "toml-imported"
        case .configScriptFailed: "config-script-failed"
        case .configScriptShortcutConflict: "config-script-shortcut-conflict"
        case .flexRecipesAwaitingReview: "flex-recipes-awaiting-review"
        case .flexRecipeRegistryFailed: "flex-recipe-registry-failed"
        }
    }

    var severity: DiagnosticsIssueSeverity {
        switch kind {
        case .accessibilityNotGranted,
             .settingsPersistenceBlocked,
             .settingsTOMLImportFailed:
            .critical
        case .inputTapUnavailable,
             .hotkeyRegistration,
             .hotkeyCoFireAdvisory,
             .hotkeySidedHyper,
             .fixedDock,
             .horizontalDisplayArrangement,
             .settingsInvalidRejected,
             .tomlImported,
             .configScriptFailed,
             .configScriptShortcutConflict,
             .flexRecipesAwaitingReview,
             .flexRecipeRegistryFailed:
            .warning
        }
    }

    var title: String {
        switch kind {
        case .accessibilityNotGranted: "Accessibility access required"
        case .inputTapUnavailable: "Some input features are unavailable"
        case let .hotkeyRegistration(command, _): "Hotkey unavailable: \(command)"
        case let .hotkeyCoFireAdvisory(_, command, _, _): "Hotkey may conflict: \(command)"
        case let .hotkeySidedHyper(_, command, _, _): "Hyper shortcut may not fire: \(command)"
        case let .fixedDock(monitorName, _, _, _): "Fixed Dock detected on \(monitorName)"
        case .horizontalDisplayArrangement: "Unsupported vertical display overlap detected"
        case .settingsPersistenceBlocked: "Settings writes blocked"
        case .settingsInvalidRejected: "Invalid settings left untouched"
        case .settingsTOMLImportFailed: "settings.toml couldn't be converted"
        case let .tomlImported(notice):
            notice.shellFailed ? "shell.toml couldn't be converted" : "TOML settings converted to Luau"
        case .configScriptFailed: "init.luau error"
        case .configScriptShortcutConflict: "Shortcuts overridden by init.luau"
        case .flexRecipesAwaitingReview: "OmniFlex recipes waiting for review"
        case .flexRecipeRegistryFailed: "flex/recipes.json can't be read"
        }
    }

    var message: String {
        switch kind {
        case .accessibilityNotGranted:
            "OmniWM needs Accessibility access to observe and manage windows."
        case let .inputTapUnavailable(failure):
            "\(failure.message) \(failure.details) \(failure.remediation)"
        case let .hotkeyRegistration(_, reason):
            switch reason {
            case .duplicateBinding: "Two OmniWM commands are bound to this shortcut."
            case .systemReserved: "macOS or another app already uses this shortcut."
            case .eventTapUnavailable: "OmniWM could not capture input for this shortcut."
            }
        case let .hotkeyCoFireAdvisory(_, _, _, advisory):
            advisory
        case let .hotkeySidedHyper(_, command, chord, side):
            "\(command) is restricted to \(side)-side modifiers (\(chord)). The Hyper key sends generic modifiers, "
                + "not specific left/right keys, so this shortcut won't trigger from Hyper "
                + "(only from physically holding all four \(side) modifier keys at once)."
        case let .fixedDock(_, edge, inset, _):
            "The Dock appears to reserve \(Int(inset.rounded())) px on the \(edge.displayName.lowercased()) edge. "
                + "Parked windows can be clamped to the Dock boundary and leave a visible strip."
        case let .horizontalDisplayArrangement(firstName, secondName, _, _):
            "\(firstName) and \(secondName) overlap vertically in the display arrangement. "
                + "Horizontally parked windows can bleed onto the neighboring display."
        case let .settingsPersistenceBlocked(reason):
            "OmniWM left \(configPath) untouched and blocked configuration writes: \(reason)"
        case let .settingsInvalidRejected(reason):
            "OmniWM could not decode \(configPath) and left the file untouched: \(reason) The active settings were not changed."
        case let .settingsTOMLImportFailed(reason):
            "OmniWM couldn't convert \(configPath) to settings.luau: \(reason) It is using default settings and saves no changes until the conversion succeeds."
        case let .tomlImported(notice):
            notice.message
        case let .configScriptFailed(message),
             let .configScriptShortcutConflict(message):
            message
        case let .flexRecipesAwaitingReview(count):
            count == 1
                ? "1 OmniFlex recipe in your config is on but hasn't been reviewed on this Mac, so it isn't running."
                : "\(count) OmniFlex recipes in your config are on but haven't been reviewed on this Mac, so they aren't running."
        case let .flexRecipeRegistryFailed(message):
            "\(message) The recipes that were running keep running."
        }
    }

    var remediation: String {
        switch kind {
        case .accessibilityNotGranted:
            "Open System Settings → Privacy & Security → Accessibility and let OmniWM control all apps. Newer versions of macOS 27 call that page System & App Protection Override."
        case let .inputTapUnavailable(failure):
            failure.remediation
        case let .hotkeyRegistration(_, reason):
            switch reason {
            case .duplicateBinding: "Give one of the commands another shortcut in Settings › Shortcuts."
            case .systemReserved: "Choose a free shortcut for this command in Settings › Shortcuts."
            case .eventTapUnavailable: "Try input capture again in Settings › Troubleshooting."
            }
        case .hotkeyCoFireAdvisory:
            "Choose another shortcut in Settings › Shortcuts, or clear the one macOS uses in System Settings → Keyboard."
        case .hotkeySidedHyper:
            "In Settings › Shortcuts, set this shortcut's modifier side to “Either”, or re-record it without a side restriction. "
                + "A single Hyper key emits generic modifier flags, so a left- or right-restricted binding cannot match it."
        case .fixedDock:
            "Enable Dock auto-hide in System Settings → Desktop & Dock, or move the Dock off the parking edge."
        case .horizontalDisplayArrangement:
            "Arrange displays vertically or diagonally in System Settings → Displays so frames do not overlap."
        case .settingsPersistenceBlocked:
            "Resolve the reported file problem at \(configPath), then reload or restart OmniWM."
        case .settingsInvalidRejected:
            "Correct the reported value in \(configPath) and save the file to apply your settings."
        case let .tomlImported(notice) where !notice.shellFailed:
            "Check the converted files. The TOML files stay where they were."
        case .settingsTOMLImportFailed,
             .tomlImported:
            "Fix \(configPath), or remove it to start from defaults, then relaunch OmniWM."
        case .configScriptFailed:
            "Fix the reported problem and save the file."
        case .configScriptShortcutConflict:
            "To restore a Settings shortcut, remove the overlapping binding from init.luau."
        case .flexRecipesAwaitingReview:
            "Open Community from the status menu, select each recipe and choose Review…."
        case .flexRecipeRegistryFailed:
            "Fix flex/recipes.json in your config folder. The change applies when you save it."
        }
    }

    var systemSettingsURLString: String? {
        switch kind {
        case .accessibilityNotGranted:
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        case let .inputTapUnavailable(failure):
            failure.missingPermission?.settingsURL?.absoluteString
        case .fixedDock:
            "x-apple.systempreferences:com.apple.Desktop-Settings.extension"
        case .horizontalDisplayArrangement:
            "x-apple.systempreferences:com.apple.Displays-Settings.extension"
        case .hotkeyRegistration,
             .hotkeyCoFireAdvisory:
            "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
        case .hotkeySidedHyper,
             .settingsPersistenceBlocked,
             .settingsInvalidRejected,
             .settingsTOMLImportFailed,
             .tomlImported,
             .configScriptFailed,
             .configScriptShortcutConflict,
             .flexRecipesAwaitingReview,
             .flexRecipeRegistryFailed:
            nil
        }
    }

    var revealsConfigFolder: Bool {
        switch kind {
        case .settingsPersistenceBlocked,
             .settingsInvalidRejected,
             .settingsTOMLImportFailed,
             .tomlImported,
             .configScriptFailed,
             .configScriptShortcutConflict:
            true
        default:
            false
        }
    }

    private var configPath: String {
        (configFileURL ?? SettingsFilePersistence.fileURL).path
    }
}

extension DiagnosticsIssue {
    var localizedTitle: String {
        switch kind {
        case .accessibilityNotGranted: "Accessibility access required"
        case .inputTapUnavailable: title
        case let .hotkeyRegistration(command, _):
            "Hotkey unavailable: \(localizedCommand(command))"
        case let .hotkeyCoFireAdvisory(actionID, command, _, _):
            "Hotkey may conflict: \(localizedCommand(command, actionID: actionID))"
        case let .hotkeySidedHyper(actionID, command, _, _):
            "Hyper shortcut may not fire: \(localizedCommand(command, actionID: actionID))"
        case let .fixedDock(monitorName, _, _, _):
            "Fixed Dock detected on \(monitorName)"
        case .horizontalDisplayArrangement:
            "Unsupported vertical display overlap detected"
        case .settingsPersistenceBlocked: "Settings writes blocked"
        case .settingsInvalidRejected: "Invalid settings left untouched"
        case .settingsTOMLImportFailed: "settings.toml couldn't be converted"
        case let .tomlImported(notice):
            if notice.shellFailed {
                "shell.toml couldn't be converted"
            } else {
                "TOML settings converted to Luau"
            }
        case .configScriptFailed: "init.luau error"
        case .configScriptShortcutConflict: "Shortcuts overridden by init.luau"
        case .flexRecipesAwaitingReview: "OmniFlex recipes waiting for review"
        case .flexRecipeRegistryFailed: "flex/recipes.json can't be read"
        }
    }

    var localizedMessage: String {
        switch kind {
        case .accessibilityNotGranted:
            return "OmniWM needs Accessibility access to observe and manage windows."
        case let .inputTapUnavailable(failure):
            return "\(failure.message) \(failure.details)"
        case let .hotkeyRegistration(_, reason):
            switch reason {
            case .duplicateBinding:
                return "Two OmniWM commands are bound to this shortcut."
            case .systemReserved:
                return "macOS or another app already uses this shortcut."
            case .eventTapUnavailable:
                return "OmniWM could not capture input for this shortcut."
            }
        case let .hotkeyCoFireAdvisory(actionID, _, _, advisory):
            if actionID == "openCommandPalette" {
                return "The Command Palette shortcut (Control+Option+Space) matches an enabled macOS system shortcut. macOS documents this chord for “Select next source in Input menu,” so both can fire together. Reassign this hotkey or clear the matching macOS shortcut in System Settings → Keyboard → Keyboard Shortcuts → Input Sources."
            } else {
                return advisory
            }
        case let .hotkeySidedHyper(actionID, command, chord, side):
            let localizedSide = side == "Left"
                ? "left"
                : "right"
            return "\(localizedCommand(command, actionID: actionID)) is restricted to \(localizedSide)-side modifiers (\(chord)). The Hyper key sends generic modifiers, not specific left/right keys, so this shortcut won't trigger from Hyper (only from physically holding all four \(localizedSide) modifier keys at once)."
        case let .fixedDock(_, edge, inset, _):
            return "The Dock appears to reserve \(Int(inset.rounded())) px on the \(edge.localizedName) edge. Parked windows can be clamped to the Dock boundary and leave a visible strip."
        case let .horizontalDisplayArrangement(firstName, secondName, _, _):
            return "\(firstName) and \(secondName) overlap vertically in the display arrangement. Horizontally parked windows can bleed onto the neighboring display."
        case let .settingsPersistenceBlocked(reason):
            return "OmniWM left \(configPath) untouched and blocked configuration writes: \(reason)"
        case let .settingsInvalidRejected(reason):
            return "OmniWM could not decode \(configPath) and left the file untouched: \(reason) The active settings were not changed."
        case let .settingsTOMLImportFailed(reason):
            return "OmniWM couldn't convert \(configPath) to settings.luau: \(reason) It is using default settings and saves no changes until the conversion succeeds."
        case let .tomlImported(notice):
            return notice.message
        case let .configScriptFailed(message),
             let .configScriptShortcutConflict(message):
            return message
        case .flexRecipesAwaitingReview,
             .flexRecipeRegistryFailed:
            return message
        }
    }

    private func localizedCommand(_ title: String, actionID: String? = nil) -> String {
        if let actionID, let specTitle = ActionCatalog.spec(for: actionID)?.title {
            return specTitle
        }
        return title
    }

    var localizedRemediation: String {
        switch kind {
        case .inputTapUnavailable: remediation
        case .accessibilityNotGranted:
            "Open System Settings → Privacy & Security → Accessibility and let OmniWM control all apps. Newer versions of macOS 27 call that page System & App Protection Override."
        case let .hotkeyRegistration(_, reason):
            switch reason {
            case .duplicateBinding:
                "Give one of the commands another shortcut in Settings › Shortcuts."
            case .systemReserved:
                "Choose a free shortcut for this command in Settings › Shortcuts."
            case .eventTapUnavailable:
                "Try input capture again in Settings › Troubleshooting."
            }
        case .hotkeyCoFireAdvisory:
            "Choose another shortcut in Settings › Shortcuts, or clear the one macOS uses in System Settings → Keyboard."
        case .hotkeySidedHyper:
            "In Settings › Shortcuts, set this shortcut's modifier side to “Either”, or re-record it without a side restriction. A single Hyper key emits generic modifier flags, so a left- or right-restricted binding cannot match it."
        case .fixedDock:
            "Enable Dock auto-hide in System Settings → Desktop & Dock, or move the Dock off the parking edge."
        case .horizontalDisplayArrangement:
            "Arrange displays vertically or diagonally in System Settings → Displays so frames do not overlap."
        case .settingsPersistenceBlocked:
            "Resolve the reported file problem at \(configPath), then reload or restart OmniWM."
        case .settingsInvalidRejected:
            "Correct the reported value in \(configPath) and save the file to apply your settings."
        case let .tomlImported(notice) where !notice.shellFailed:
            "Check the converted files. The TOML files stay where they were."
        case .settingsTOMLImportFailed,
             .tomlImported:
            "Fix \(configPath), or remove it to start from defaults, then relaunch OmniWM."
        case .configScriptFailed:
            "Fix the reported problem and save the file."
        case .configScriptShortcutConflict:
            "To restore a Settings shortcut, remove the overlapping binding from init.luau."
        case .flexRecipesAwaitingReview:
            "Open Community from the status menu, select each recipe and choose Review…."
        case .flexRecipeRegistryFailed:
            "Fix flex/recipes.json in your config folder. The change applies when you save it."
        }
    }
}
