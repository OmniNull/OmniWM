// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Combine

struct DesktopThemeChoice: Equatable {
    let id: String
    let title: String
    let wallpaper: URL?
    var wallpaperArtist: String?
    let swatches: [String]
    let isSelected: Bool
}

@MainActor
final class DesktopThemeCoordinator {
    struct Selection: Equatable {
        let name: String
        let theme: ShellTheme
        let wallpapers: DesktopThemeWallpapers

        init?(_ config: ShellConfig) {
            guard let name = config.desktopThemeName, name == config.themeName,
                  ShellConfig.isDesktopPalette(name) else { return nil }
            self.name = name
            theme = config.theme
            wallpapers = config.themeWallpapers
        }
    }

    private weak var controller: WMController?
    private var selection: Selection?
    private var lastDark: Bool?
    private var observations = Set<AnyCancellable>()
    private var wallpapers = DisplayWallpapers()
    private let wallpaperPlayback = DesktopWallpaperPlayback()
    private var displaysAsleep = false
    private let writes = SelectionWrites()
    private var needsIntegrationRefresh = false

    func start(controller: WMController) {
        guard self.controller == nil else { return }
        self.controller = controller
        for (center, name) in [
            (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
            (NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification),
            (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)
        ] {
            center.publisher(for: name).sink { [weak self] _ in
                Task { @MainActor in self?.reconcileDisplays() }
            }.store(in: &observations)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for (name, asleep) in [
            (NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)
        ] {
            workspace.publisher(for: name).sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.displaysAsleep = asleep
                    if asleep { self.wallpaperPlayback.stop() }
                    else { self.reconcileDisplays() }
                }
            }.store(in: &observations)
        }
        workspace.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification).sink { [weak self] _ in
            Task { @MainActor in self?.refreshWallpaperPlayback() }
        }.store(in: &observations)
        configurationChanged(controller.workspaceBarManager.commandPaletteConfig)
    }

    @discardableResult
    func apply(_ name: String, controller: WMController) -> Task<Void, Never> {
        let shell = controller.workspaceBarManager.shellConfiguration
        let request = shell.reserveThemeSelection()
        controller.appTheming.desktopApps.cancelLiveChatGPTUpdate()
        let task = writes.submit(name, save: { name in
            do {
                let changed = try await shell.selectTheme(name, desktop: true, selection: request)
                if !changed, request == shell.latestThemeSelection { try await shell.refresh() }
            } catch {
                // The write may have succeeded before a subsequent reload failed.
                try? await shell.refresh()
                throw error
            }
        }, settled: { [weak self] name, error in
            guard let self else { return }
            let previous = selection
            let config = shell.config.directories.isEmpty ? controller.workspaceBarManager.commandPaletteConfig : shell
                .config
            configurationChanged(config)
            if selection == previous {
                reconcileDisplays()
                if needsIntegrationRefresh { refreshIntegrations() }
            }
            needsIntegrationRefresh = false
            guard request == shell.latestThemeSelection else { return }
            if let error {
                NSAlert(error: error).runModal()
            } else if previous?.name == name, selection?.name == name {
                // A changed selection already scheduled its configuration save in appearanceChanged().
                controller.appTheming.desktopApps.apply(.chatGPT)
            }
        })
        start(controller: controller)
        return task
    }

    func configurationChanged(_ config: ShellConfig) {
        guard let controller, writes.isIdle else { return }
        let next = Selection(config)
        if next == nil { controller.updateDesktopThemeSystemColors(theme: nil, isDark: false) }
        guard next != selection else { return }
        selection = next
        lastDark = nil
        controller.updateDesktopThemeBorder(name: next?.name, gradient: next?.theme.borderGradient)
        if next == nil {
            wallpapers = DisplayWallpapers()
            wallpaperPlayback.stop()
            controller.updateDesktopThemeQuake(theme: nil)
            controller.clearDesktopThemeApps()
        } else {
            appearanceChanged()
        }
    }

    func appearanceChanged() {
        guard writes.isIdle, let controller, let selection else { return }
        let dark = AppThemeService.liveSystemIsDark()
        guard lastDark != dark else { return }
        lastDark = dark
        applyWallpaper(selection.wallpapers.url(isDark: dark))
        refreshWallpaperPlayback()
        controller.updateDesktopThemeQuake(theme: selection.theme)
        controller.updateDesktopThemeApps(name: selection.name, theme: selection.theme, isDark: dark)
        controller.updateDesktopThemeSystemColors(theme: selection.theme, isDark: dark)
    }

    func refreshIntegrations() {
        guard writes.isIdle else {
            needsIntegrationRefresh = true
            return
        }
        guard let controller else { return }
        guard let selection else {
            controller.updateDesktopThemeSystemColors(theme: nil, isDark: false)
            return
        }
        let dark = AppThemeService.liveSystemIsDark()
        controller.updateDesktopThemeQuake(theme: selection.theme)
        controller.updateDesktopThemeApps(name: selection.name, theme: selection.theme, isDark: dark)
        controller.updateDesktopThemeSystemColors(theme: selection.theme, isDark: dark)
    }

    private func reconcileDisplays() {
        guard writes.isIdle, let selection else { return }
        appearanceChanged()
        applyWallpaper(selection.wallpapers.url(isDark: AppThemeService.liveSystemIsDark()), checkCurrent: true)
        refreshWallpaperPlayback()
    }

    func refreshWallpaperPlayback() {
        let dark = AppThemeService.liveSystemIsDark()
        guard let controller, controller.hasStartedServices, !controller.isLockScreenActive, !displaysAsleep,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let wallpaper = selection?.wallpapers.url(isDark: dark),
              let motion = selection?.wallpapers.motion(isDark: dark)
        else {
            wallpaperPlayback.stop()
            return
        }
        wallpaperPlayback.show(wallpaper: wallpaper, motion: motion, on: NSScreen.screens)
    }

    private struct SelectionWrite {
        let id = UUID()
        let name: String
        let save: @MainActor (String) async throws -> Void
        let settled: @MainActor (String, Error?) -> Void
    }

    // An earlier shell write can finish after another theme is picked. Only the final save publishes.
    @MainActor final class SelectionWrites {
        private var latest: SelectionWrite?
        private var worker: Task<Void, Never>?
        var isIdle: Bool {
            latest == nil
        }

        @discardableResult
        func submit(
            _ name: String, save: @escaping @MainActor (String) async throws -> Void,
            settled: @escaping @MainActor (String, Error?) -> Void
        ) -> Task<Void, Never> {
            latest = SelectionWrite(name: name, save: save, settled: settled)
            if let worker { return worker }
            let task = Task { @MainActor in
                while let current = self.latest {
                    let failure: Error?
                    do {
                        try await current.save(current.name)
                        failure = nil
                    } catch { failure = error }
                    guard self.latest?.id == current.id else { continue }
                    self.latest = nil
                    self.worker = nil
                    current.settled(current.name, failure)
                    return
                }
            }
            worker = task
            return task
        }
    }

    private func applyWallpaper(_ url: URL?, checkCurrent: Bool = false) {
        let workspace = NSWorkspace.shared
        wallpapers.apply(
            url,
            to: NSScreen.screens,
            id: { $0.displayId },
            checkCurrent: checkCurrent,
            current: { workspace.desktopImageURL(for: $0) },
            write: { screen, url in
                try workspace.setDesktopImageURL(url, for: screen, options: [
                    .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                    .allowClipping: true
                ])
            }
        )
    }

    struct DisplayWallpapers {
        private var applied: [CGDirectDisplayID: URL] = [:]

        mutating func apply<Screen>(
            _ url: URL?, to screens: [Screen], id: (Screen) -> CGDirectDisplayID?, checkCurrent: Bool = false,
            current: (Screen) -> URL?, write: (Screen, URL) throws -> Void
        ) {
            guard let url else {
                applied.removeAll()
                return
            }
            let connected = Set(screens.compactMap(id))
            applied = applied.filter { connected.contains($0.key) }
            for screen in screens {
                guard let display = id(screen) else { continue }
                if applied[display] == url,
                   !checkCurrent || current(screen)?.standardizedFileURL == url.standardizedFileURL { continue }
                do {
                    try write(screen, url)
                    applied[display] = url
                } catch {
                    applied[display] = nil
                    Log.shell
                        .error(
                            "Could not apply desktop wallpaper for display \(display): \(error.localizedDescription)"
                        )
                }
            }
        }
    }
}

extension WMController {
    func desktopThemeChoices() -> [DesktopThemeChoice] {
        let config = workspaceBarManager.commandPaletteConfig
        let dark = AppThemeService.liveSystemIsDark()
        return ShellProfiles.themes(of: config).compactMap { name in
            let preview = config.previewPalette(named: name)
            guard preview.themeName == name else { return nil }
            let colors = AppThemePalette(theme: preview.theme).scheme(dark: dark)
            return DesktopThemeChoice(
                id: name, title: ShellStyleText.paletteTitle(name),
                wallpaper: preview.themeWallpapers.url(isDark: dark),
                wallpaperArtist: preview.themeWallpapers.artist(isDark: dark),
                swatches: [ShellRole.background, .accent, .secondaryAccent, .foreground]
                    .compactMap { colors.roles[$0]?.hex },
                isSelected: name == config
                    .themeName && (!ShellConfig.isDesktopPalette(name) || name == config.desktopThemeName)
            )
        }
    }

    func applyDesktopTheme(_ name: String) {
        desktopThemes.apply(name, controller: self)
    }
}
