// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension ShellWidgetHost {
    func removeSurfaces(for monitor: Monitor.ID) {
        removeBarShaders(monitor: monitor)
        if popout?.key.placement == .bar { closePopout() }
        for state in widgets.values {
            for (key, instance) in state.instances where key.monitor == monitor && key.placement == .bar {
                if let surface = instance.surface { releaseShellFocus(from: surface, restore: true) }
                instance.surface = nil
            }
        }
    }

    func removeSurfaces(for monitor: Monitor.ID, island: WorkspaceBarIslandSlice) {
        removeBarShaders(monitor: monitor, island: island)
        if popout?.opener == ShellBarKey(monitor: monitor, island: island) { closePopout() }
        for state in widgets.values {
            let instance = state.instances[ShellBarKey(monitor: monitor, island: island)]
            if let surface = instance?.surface { releaseShellFocus(from: surface, restore: true) }
            instance?.surface = nil
        }
    }
}
