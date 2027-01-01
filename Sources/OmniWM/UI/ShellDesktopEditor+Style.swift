// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension ShellDesktopEditor {
    private static let styleTarget = ShellSettingsWriteQueue.Target(profile: "", path: ["profile"])

    private func target(_ name: String) -> ShellSettingsWriteQueue.Target {
        .init(profile: selectedStyle, path: [name])
    }

    var displayChoices: [MonitorOverrideTarget] {
        MonitorOverrideTarget.choices(
            monitors: monitors,
            layers: [barOverride?.monitorOverrides ?? [], settings.workspaceBar.monitorOverrides]
        )
    }

    var styleInUse: String {
        pending(Self.styleTarget) ?? activeStyle
    }

    func use(_ style: String, step: ShellSaves.Step = .init(), restoring: Bool = false) {
        writes.submit(style, for: Self.styleTarget) { [saves] in
            try await saves.select($0, step: step, restoring: restoring)
        }
    }

    var isSwitching: Bool {
        pending(Self.styleTarget, as: String.self) != nil || selectedStyle != activeStyle
    }

    func pauseWhileSwitching(_ undo: SettingsUndo) {
        undo.isWaiting = { [weak self] in self?.isSwitching == true }
    }

    func capture<Value: Equatable>(
        _ read: @escaping () -> Value, restore: @escaping (Value) -> Void
    ) -> SettingsSnapshot {
        let style = styleInUse
        return SettingsSnapshot.capture(read, restore: restore).whenever { [self] in styleInUse == style }
    }

    func recorded(_ read: @escaping () -> some Equatable, inEveryStyle: Bool = false) -> SettingsSnapshot {
        let style = styleInUse, step = ShellSaves.Step()
        let snapshot = SettingsSnapshot.capture(read, step: step, restoring: { [self] undo in
            undo.restore({ [self] in
                _ = await writes.drain()
                writes.discard(step)
                await attempt { try await saves.takeBack(step) }
                await reload()
                if weather != nil { await loadWeather() }
            }, in: saves)
        })
        return inEveryStyle ? snapshot : snapshot.whenever { [self] in styleInUse == style }
    }

    func field<Value: Equatable>(
        isShared: Bool = false, inEveryStyle: Bool = false,
        read: @escaping () -> Value, write: @escaping (Value) -> Void
    ) -> SettingsField<Value> {
        SettingsField(
            read: read, isShared: isShared, mark: .init(), write: write,
            capture: { [self] in recorded(read, inEveryStyle: inEveryStyle) }
        )
    }

    func barFrame(on monitor: Monitor) -> CGRect? {
        let resolved = settings.workspaceBar.isolated(profileOverride: barOverride).resolved(for: monitor)
        guard settings.workspaceBar.enabled, resolved.enabled else { return nil }
        let geometry = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true)
        let edge = resolved.position.orientation.isVertical ? monitor.frame.height : monitor.frame.width
        let frame = geometry.frame(fittingLength: edge * 0.45, monitor: monitor, resolved: resolved)
        return CGRect(
            x: frame.minX - monitor.frame.minX, y: monitor.frame.maxY - frame.maxY,
            width: frame.width, height: frame.height
        )
    }

    var palette: String {
        pending(target("theme")) ?? snapshot?.config.themeName ?? ""
    }

    func setPalette(_ name: String) {
        let style = selectedStyle
        writes.submit(name, for: target("theme")) { [self] in
            _ = try await configuration.selectTheme($0, profile: style)
            await reload()
        }
    }

    var wallpaperScheme: ShellWallpaperScheme? {
        pending(target("scheme")) ?? snapshot?.config.wallpaperScheme
    }

    func setWallpaperScheme(_ scheme: ShellWallpaperScheme?) {
        guard let scheme else { return }
        let style = selectedStyle
        writes.submit(scheme, for: target("scheme")) { [self] in
            _ = try await configuration.selectScheme($0, profile: style)
            await reload()
        }
    }

    var showsStatsButton: Bool {
        if let value = pending(target("systemStatsButton"), as: Bool.self) { return value }
        guard let config = snapshot?.config else { return false }
        return (barOverride?.systemStatsButton ?? barSettings.systemStatsButton) && config.hasSystemStatsButtonPlace
    }

    func showStatsButton(_ isShown: Bool) {
        let style = selectedStyle
        writes.submit(isShown, for: target("systemStatsButton")) { [self] in
            try await configuration.setSystemStatsEnabled($0, profile: style)
            await reload()
        }
    }
}
