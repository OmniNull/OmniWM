// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct StatusMenuHomeAction: Identifiable {
    let title: String
    let icon: String
    var badge = 0
    let run: @MainActor () -> Void

    var id: String {
        title
    }
}

extension StatusMenuModel {
    var notices: [StatusMenuNotice] {
        var notices: [StatusMenuNotice] = []
        if isSecureInputIndicated {
            notices.append(StatusMenuNotice(
                title: "Secure Input is on", icon: "lock.fill", button: "Why?", tint: .coral,
                action: showSecureInputExplanation
            ))
        }
        if let notice = keyboardModeNotice { notices.append(notice) }
        if traceCapturePhase == .recording {
            notices.append(StatusMenuNotice(
                title: traceCaptureProfile == .performance ? "Measuring performance" : "Recording a problem",
                icon: "record.circle", button: "Stop & Save", tint: .coral,
                action: { [self] in toggleTraceRecording(profile: traceCaptureProfile ?? .problem) }
            ))
        }
        let issues = diagnosticsIssues.count
        if issues > 0 {
            notices.append(StatusMenuNotice(
                title: issues == 1 ? "Something needs a look" : "\(issues) things need a look",
                icon: "exclamationmark.triangle.fill", button: "Show", tint: .orange,
                action: { [self] in openSettings(section: .diagnostics) }
            ))
        }
        if displaySpacesMode != .enabled {
            notices.append(StatusMenuNotice(
                title: displaySpacesMode == .disabled
                    ? "Turn on “Displays have separate Spaces”" : "Could not check the display Spaces setting",
                icon: "exclamationmark.triangle.fill", button: nil, tint: .orange, action: {}
            ))
        }
        return notices
    }

    var homeActions: [StatusMenuHomeAction] {
        var actions: [StatusMenuHomeAction] = []
        if isMenuItemVisible(.settings) {
            actions.append(.init(title: "Settings", icon: "gearshape", run: { [self] in openSettings() }))
        }
        if canEditBar, isMenuItemVisible(.editBar) {
            actions.append(.init(title: "Edit Bar", icon: "slider.horizontal.below.rectangle", run: editBar))
        }
        if isMenuItemVisible(.community) {
            actions.append(.init(
                title: "Community", icon: "storefront", badge: communityService.updateCount, run: openCommunity
            ))
        }
        return actions
    }

    var hasMore: Bool {
        canShowHiddenIcons && isMenuItemVisible(.hiddenIcons)
            || checkForUpdatesAction != nil && isMenuItemVisible(.checkForUpdates)
            || [.settings, .appRules, .openShellFolder, .diagnostics, .advanced, .helpLinks, .sponsors]
            .contains(where: isMenuItemVisible)
    }

    var moreSections: [[StatusMenuEntry]] {
        [
            openEntries,
            isMenuItemVisible(.diagnostics) ? problemEntries : [],
            isMenuItemVisible(.advanced) ? fileEntries : [],
            helpEntries
        ].filter { !$0.isEmpty }
    }

    private var openEntries: [StatusMenuEntry] {
        var entries: [StatusMenuEntry] = []
        if isMenuItemVisible(.settings) {
            entries.append(.init(title: "Window Sizes…", icon: "rectangle.split.3x1", kind: .action { [self] in
                openSettings(section: .layouts)
            }))
        }
        if isMenuItemVisible(.appRules) {
            entries.append(.init(title: "App Rules…", icon: "app.badge.checkmark", kind: .action(openAppRules)))
        }
        if canShowHiddenIcons, isMenuItemVisible(.hiddenIcons) {
            entries.append(.init(title: "Show Hidden Icons", icon: "eye", kind: .action(showHiddenIcons)))
        }
        if isMenuItemVisible(.openShellFolder) {
            entries.append(.init(title: "Open Shell Folder", icon: "folder", kind: .action(openShellFolder)))
        }
        if isMenuItemVisible(.checkForUpdates), checkForUpdatesAction != nil {
            entries.append(.init(
                title: "Check for Updates…",
                icon: "arrow.down.circle",
                kind: .action(checkForUpdates)
            ))
        }
        return entries
    }

    private var problemEntries: [StatusMenuEntry] {
        let troubleshooting = StatusMenuEntry(title: "Troubleshooting…", icon: "stethoscope", kind: .action { [self] in
            openSettings(section: .diagnostics)
        })
        guard traceCapturePhase == .idle else {
            return [.init(
                title: recordingTitle, icon: traceCapturePhase == .recording ? "stop.circle" : "hourglass",
                isEnabled: traceCapturePhase == .recording,
                kind: .action { [self] in toggleTraceRecording(profile: traceCaptureProfile ?? .problem) }
            ), troubleshooting]
        }
        return [
            .init(title: "Record a Problem", icon: "record.circle", kind: .action { [self] in
                toggleTraceRecording(profile: .problem)
            }),
            .init(title: "Measure Performance", icon: "gauge.with.dots.needle.67percent", kind: .action { [self] in
                toggleTraceRecording(profile: .performance)
            }),
            troubleshooting
        ]
    }

    private var recordingTitle: String {
        let isPerformance = traceCaptureProfile == .performance
        return switch traceCapturePhase {
        case .idle: "Start Recording"
        case .starting: isPerformance ? "Starting performance capture…" : "Starting diagnostics…"
        case .recording: isPerformance ? "Stop & Save Performance Capture" : "Stop & Save Recording"
        case .finalizing: isPerformance ? "Finalizing performance capture…" : "Finalizing diagnostics…"
        }
    }

    private var fileEntries: [StatusMenuEntry] {
        var entries: [StatusMenuEntry] = [
            .init(title: "Reveal Settings File", icon: "doc.text.magnifyingglass", kind: .action { [self] in
                performSettingsFileAction(.reveal)
            }),
            .init(title: "Edit Settings File", icon: "pencil", kind: .action { [self] in
                performSettingsFileAction(.open)
            })
        ]
        guard ipcMenuEnabled else { return entries }
        entries.append(.init(title: "Enable IPC", icon: "point.3.connected.trianglepath.dotted", kind: .toggle(Binding(
            get: { [settings] in settings.ipcEnabled }, set: { [settings] in settings.ipcEnabled = $0 }
        ))))
        if cliManager != nil, let cliStatus { entries.append(commandLineEntry(cliStatus)) }
        return entries
    }

    private func commandLineEntry(_ status: AppCLIExposureStatus) -> StatusMenuEntry {
        switch status {
        case .appManaged: .init(title: "Remove CLI from PATH…", icon: "trash", kind: .action(removeCLI))
        case .conflict:
            .init(title: "CLI path is already occupied", icon: "exclamationmark.triangle.fill", kind: .note)
        case .homebrewManaged: .init(title: "CLI available via Homebrew", icon: "checkmark.circle.fill", kind: .note)
        case .notInstalled: .init(title: "Install CLI to PATH…", icon: "apple.terminal", kind: .action(installCLI))
        }
    }

    private var helpEntries: [StatusMenuEntry] {
        var entries: [StatusMenuEntry] = []
        if isMenuItemVisible(.helpLinks) {
            entries += [
                .init(title: "Welcome to OmniWM", icon: "hand.wave", kind: .action(openWelcome)),
                .init(title: "Explore OmniWM", icon: "lightbulb", kind: .action(explore)),
                link("GitHub", icon: "link", to: "https://github.com/OmniNull/OmniWM"),
                link("Sponsor on GitHub", icon: "heart", to: "https://github.com/sponsors/BarutSRB")
            ]
        }
        if isMenuItemVisible(.sponsors) {
            entries.append(.init(title: "Omni Sponsors", icon: "sparkles", kind: .action(openSponsors)))
        }
        return entries
    }

    private func link(_ title: String, icon: String, to address: String) -> StatusMenuEntry {
        .init(title: title, icon: icon, isExternal: true, kind: .action {
            if let url = URL(string: address) { NSWorkspace.shared.open(url) }
        })
    }
}
