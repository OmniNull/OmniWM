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
            String(localized: LocalizedStringResource(
                "diagnostics.screenEdge.left", defaultValue: "left", comment: "Physical screen edge"
            ))
        case .right:
            String(localized: LocalizedStringResource(
                "diagnostics.screenEdge.right", defaultValue: "right", comment: "Physical screen edge"
            ))
        case .bottom:
            String(localized: LocalizedStringResource(
                "diagnostics.screenEdge.bottom", defaultValue: "bottom", comment: "Physical screen edge"
            ))
        }
    }
}

struct DiagnosticsIssue: Identifiable, Equatable {
    enum Kind: Equatable {
        case accessibilityNotGranted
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
        }
    }

    var severity: DiagnosticsIssueSeverity {
        switch kind {
        case .accessibilityNotGranted,
             .settingsPersistenceBlocked,
             .settingsTOMLImportFailed:
            .critical
        case .hotkeyRegistration,
             .hotkeyCoFireAdvisory,
             .hotkeySidedHyper,
             .fixedDock,
             .horizontalDisplayArrangement,
             .settingsInvalidRejected,
             .tomlImported,
             .configScriptFailed,
             .configScriptShortcutConflict:
            .warning
        }
    }

    var title: String {
        switch kind {
        case .accessibilityNotGranted: "Accessibility access required"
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
        }
    }

    var message: String {
        switch kind {
        case .accessibilityNotGranted:
            "OmniWM needs Accessibility access to observe and manage windows."
        case let .hotkeyRegistration(_, reason):
            switch reason {
            case .duplicateBinding: "Two OmniWM commands are bound to this shortcut."
            case .systemReserved: "macOS or another app already uses this shortcut."
            case .requiresInputMonitoring: "This shortcut needs Input Monitoring permission."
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
        }
    }

    var remediation: String {
        switch kind {
        case .accessibilityNotGranted:
            "Open System Settings → Privacy & Security → Accessibility and enable OmniWM."
        case let .hotkeyRegistration(_, reason):
            switch reason {
            case .duplicateBinding: "Assign a unique chord to one of the commands in Hotkeys."
            case .systemReserved: "Reassign this command to a free chord in Hotkeys."
            case .requiresInputMonitoring: "Grant Input Monitoring in System Settings, or reassign the chord."
            }
        case .hotkeyCoFireAdvisory:
            "Reassign this command in Hotkeys, or clear the conflicting shortcut in System Settings → Keyboard."
        case .hotkeySidedHyper:
            "In Hotkeys, set this shortcut's modifier side to “Either”, or re-record it without a side restriction. "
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
        }
    }

    var systemSettingsURLString: String? {
        switch kind {
        case .accessibilityNotGranted:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .fixedDock:
            "x-apple.systempreferences:com.apple.preference.dock"
        case .horizontalDisplayArrangement:
            "x-apple.systempreferences:com.apple.preference.displays"
        case .hotkeyRegistration,
             .hotkeyCoFireAdvisory:
            "x-apple.systempreferences:com.apple.preference.keyboard"
        case .hotkeySidedHyper,
             .settingsPersistenceBlocked,
             .settingsInvalidRejected,
             .settingsTOMLImportFailed,
             .tomlImported,
             .configScriptFailed,
             .configScriptShortcutConflict:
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

    var localizedTitle: String {
        switch kind {
        case .accessibilityNotGranted: String(localized: "Accessibility access required")
        case let .hotkeyRegistration(command, _):
            String(localized: "Hotkey unavailable: \(localizedCommand(command))")
        case let .hotkeyCoFireAdvisory(actionID, command, _, _):
            String(localized: "Hotkey may conflict: \(localizedCommand(command, actionID: actionID))")
        case let .hotkeySidedHyper(actionID, command, _, _):
            String(localized: "Hyper shortcut may not fire: \(localizedCommand(command, actionID: actionID))")
        case let .fixedDock(monitorName, _, _, _):
            String(localized: "Fixed Dock detected on \(monitorName)")
        case .horizontalDisplayArrangement:
            String(localized: "Unsupported vertical display overlap detected")
        case .settingsPersistenceBlocked: String(localized: "Settings writes blocked")
        case .settingsInvalidRejected: String(localized: "Invalid settings left untouched")
        case .settingsTOMLImportFailed: String(localized: "settings.toml couldn't be converted")
        case let .tomlImported(notice):
            if notice.shellFailed {
                String(localized: "shell.toml couldn't be converted")
            } else {
                String(localized: "TOML settings converted to Luau")
            }
        case .configScriptFailed: String(localized: "init.luau error")
        case .configScriptShortcutConflict: String(localized: "Shortcuts overridden by init.luau")
        }
    }

    var localizedMessage: String {
        switch kind {
        case .accessibilityNotGranted:
            return String(localized: "OmniWM needs Accessibility access to observe and manage windows.")
        case let .hotkeyRegistration(_, reason):
            switch reason {
            case .duplicateBinding:
                return String(localized: "Two OmniWM commands are bound to this shortcut.")
            case .systemReserved:
                return String(localized: "macOS or another app already uses this shortcut.")
            case .requiresInputMonitoring:
                return String(localized: "This shortcut needs Input Monitoring permission.")
            }
        case let .hotkeyCoFireAdvisory(actionID, _, _, advisory):
            if actionID == "openCommandPalette" {
                return String(
                    localized: "The Command Palette shortcut (Control+Option+Space) matches an enabled macOS system shortcut. macOS documents this chord for “Select next source in Input menu,” so both can fire together. Reassign this hotkey or clear the matching macOS shortcut in System Settings → Keyboard → Keyboard Shortcuts → Input Sources."
                )
            } else {
                return advisory
            }
        case let .hotkeySidedHyper(actionID, command, chord, side):
            let localizedSide = side == "Left"
                ? String(localized: LocalizedStringResource(
                    "diagnostics.modifierSide.left", defaultValue: "left", comment: "Physical modifier key side"
                ))
                : String(localized: LocalizedStringResource(
                    "diagnostics.modifierSide.right", defaultValue: "right", comment: "Physical modifier key side"
                ))
            return String(
                localized: "\(localizedCommand(command, actionID: actionID)) is restricted to \(localizedSide)-side modifiers (\(chord)). The Hyper key sends generic modifiers, not specific left/right keys, so this shortcut won't trigger from Hyper (only from physically holding all four \(localizedSide) modifier keys at once)."
            )
        case let .fixedDock(_, edge, inset, _):
            return String(
                localized: "The Dock appears to reserve \(Int(inset.rounded())) px on the \(edge.localizedName) edge. Parked windows can be clamped to the Dock boundary and leave a visible strip."
            )
        case let .horizontalDisplayArrangement(firstName, secondName, _, _):
            return String(
                localized: "\(firstName) and \(secondName) overlap vertically in the display arrangement. Horizontally parked windows can bleed onto the neighboring display."
            )
        case let .settingsPersistenceBlocked(reason):
            return String(
                localized: "OmniWM left \(configPath) untouched and blocked configuration writes: \(reason)"
            )
        case let .settingsInvalidRejected(reason):
            return String(
                localized: "OmniWM could not decode \(configPath) and left the file untouched: \(reason) The active settings were not changed."
            )
        case let .settingsTOMLImportFailed(reason):
            return String(
                localized: "OmniWM couldn't convert \(configPath) to settings.luau: \(reason) It is using default settings and saves no changes until the conversion succeeds."
            )
        case let .tomlImported(notice):
            return notice.message
        case let .configScriptFailed(message),
             let .configScriptShortcutConflict(message):
            return message
        }
    }

    private func localizedCommand(_ title: String, actionID: String? = nil) -> String {
        if let actionID, let localizedTitle = ActionCatalog.spec(for: actionID)?.localizedTitle {
            return localizedTitle
        }
        return ActionCatalog.allSpecs().first { $0.title == title }?.localizedTitle ?? title
    }
}

extension DiagnosticsIssue {
    var localizedRemediation: String {
        switch kind {
        case .accessibilityNotGranted:
            String(localized: "Open System Settings → Privacy & Security → Accessibility and enable OmniWM.")
        case let .hotkeyRegistration(_, reason):
            switch reason {
            case .duplicateBinding:
                String(localized: "Assign a unique chord to one of the commands in Hotkeys.")
            case .systemReserved:
                String(localized: "Reassign this command to a free chord in Hotkeys.")
            case .requiresInputMonitoring:
                String(localized: "Grant Input Monitoring in System Settings, or reassign the chord.")
            }
        case .hotkeyCoFireAdvisory:
            String(
                localized: "Reassign this command in Hotkeys, or clear the conflicting shortcut in System Settings → Keyboard."
            )
        case .hotkeySidedHyper:
            String(
                localized: "In Hotkeys, set this shortcut's modifier side to “Either”, or re-record it without a side restriction. A single Hyper key emits generic modifier flags, so a left- or right-restricted binding cannot match it."
            )
        case .fixedDock:
            String(
                localized: "Enable Dock auto-hide in System Settings → Desktop & Dock, or move the Dock off the parking edge."
            )
        case .horizontalDisplayArrangement:
            String(
                localized: "Arrange displays vertically or diagonally in System Settings → Displays so frames do not overlap."
            )
        case .settingsPersistenceBlocked:
            String(
                localized: "Resolve the reported file problem at \(configPath), then reload or restart OmniWM."
            )
        case .settingsInvalidRejected:
            String(
                localized: "Correct the reported value in \(configPath) and save the file to apply your settings."
            )
        case let .tomlImported(notice) where !notice.shellFailed:
            String(localized: "Check the converted files. The TOML files stay where they were.")
        case .settingsTOMLImportFailed,
             .tomlImported:
            String(localized: "Fix \(configPath), or remove it to start from defaults, then relaunch OmniWM.")
        case .configScriptFailed:
            String(localized: "Fix the reported problem and save the file.")
        case .configScriptShortcutConflict:
            String(localized: "To restore a Settings shortcut, remove the overlapping binding from init.luau.")
        }
    }
}
