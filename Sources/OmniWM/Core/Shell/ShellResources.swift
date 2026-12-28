// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMShellCore

@MainActor
final class ShellResources {
    let palette = ShellPalette()
    let darkPalette = ShellPalette(appearance: ShellPalette.darkAppearance)
    let transparentBarPalette = ShellPalette(forTransparentBar: true)
    private(set) var barPalette: ShellPalette?
    let shaders = ShellShaderLibrary()
    let images = ShellImageLibrary()
    let motion: MotionPolicy
    let appVolumes: AppVolumeMixer?
    let media: MediaController?
    let calendar: CalendarController?
    let devices: ShellDevices
    let stats: ShellStatsReaders
    let notifications: ShellNotificationsController
    var resourceImages: ShellResourceImages?
    let keepAwake: @MainActor (ShellAwakeCommand) -> Void
    private let iconOverride: @MainActor (String) -> NSImage?
    private let windowIcon: @MainActor (String) -> NSImage?
    private let processIcon: @MainActor (pid_t) -> NSImage?
    private var icons: [String: NSImage?] = [:]
    private var bitmaps: [String: CGImage] = [:]
    private(set) var iconRevision = ShellInvocation.next()

    func refreshPalettes(theme: ShellTheme, barText: SettingsColor? = nil) {
        iconRevision = ShellInvocation.next()
        let appearance = NSApplication.shared.effectiveAppearance
        palette.refresh(theme: theme, appearance: appearance)
        var barTheme = theme
        barTheme.set(.foreground, to: barText)
        darkPalette.refresh(theme: barTheme, appearance: ShellPalette.darkAppearance)
        transparentBarPalette.refresh(theme: barTheme, appearance: appearance)
        if barText == nil {
            barPalette = nil
        } else if let barPalette {
            barPalette.refresh(theme: barTheme, appearance: appearance)
        } else {
            barPalette = ShellPalette(theme: barTheme, appearance: appearance)
        }
    }

    init(
        motion: MotionPolicy,
        appVolumes: AppVolumeMixer? = nil,
        media: MediaController? = nil,
        calendar: CalendarController? = nil,
        notifications: ShellNotificationsController? = nil,
        devices: ShellDevices = ShellDevices(),
        stats: ShellStatsReaders = ShellStatsReaders(),
        windowIcon: @escaping @MainActor (String) -> NSImage? = { _ in nil },
        processIcon: @escaping @MainActor (pid_t) -> NSImage? = { NSRunningApplication(processIdentifier: $0)?.icon },
        iconOverride: @escaping @MainActor (String) -> NSImage? = { _ in nil },
        keepAwake: @escaping @MainActor (ShellAwakeCommand) -> Void = { SleepPreventionManager.shared.perform($0) }
    ) {
        self.motion = motion
        self.appVolumes = appVolumes
        self.media = media
        self.calendar = calendar
        self.notifications = notifications ?? ShellNotificationsController()
        self.devices = devices
        self.stats = stats
        self.windowIcon = windowIcon
        self.processIcon = processIcon
        self.iconOverride = iconOverride
        self.keepAwake = keepAwake
    }

    func setBitmap(_ image: CGImage?, for id: String) {
        bitmaps[id] = image
    }

    func bitmap(_ id: String) -> CGImage? {
        bitmaps[id] ?? media?.bitmap(id) ?? devices.user.bitmap(id)
    }

    func icon(_ source: IconSource, _ reference: String) -> NSImage? {
        switch source {
        case .bundle: icon(for: reference)
        case .window: windowIcon(reference)
        case .pid: pid_t(reference).flatMap(processIcon)
        }
    }

    func icon(for bundleId: String) -> NSImage? {
        if let override = iconOverride(bundleId) {
            return override
        }
        if let cached = icons[bundleId] {
            return cached
        }
        let icon = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first?.icon
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        icons[bundleId] = .some(icon)
        return icon
    }
}

extension ShellResources {
    func perform(_ action: consuming ShellAction, mouseClick: Bool = false) {
        switch action {
        case let .volume(command): ShellAudio.perform(command, appVolumes: appVolumes)
        case let .microphone(command): ShellAudio.perform(command)
        case let .brightness(command): devices.brightness.perform(command)
        case let .nightShift(command): devices.nightShift.perform(command)
        case let .awake(command): keepAwake(command)
        case let .media(command): media?.perform(command)
        case let .calendar(command): calendar?.perform(command)
        case let .reminders(command): calendar?.perform(command)
        case let .notifications(command): _ = performNotificationCommand(command)
        case let .inputSource(command): devices.inputSource.perform(command)
        case let .wifi(command): devices.perform(command)
        case let .bluetooth(command): devices.bluetooth.perform(command, mouseClick: mouseClick)
        case let .session(command): ShellSession.perform(command)
        case let .appearance(command):
            if !command.perform(), let url = ShellSettingsPane.appearance.url {
                NSWorkspace.shared.open(url)
            }
        case let .settings(pane):
            if let url = pane.url {
                NSWorkspace.shared.open(url)
            }
        case .wm,
             .toggle,
             .trigger: break
        }
    }

    func performNotificationCommand(_ command: ShellNotificationsCommand) -> Bool {
        switch command {
        case .refresh:
            notifications.refresh()
            return true
        case let .open(bundle):
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return false }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return true
        default:
            return notifications.perform(command)
        }
    }
}
