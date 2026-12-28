// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension ShellWidgetHost {
    func updateDisplayScales(_ monitors: [Monitor], revision: UInt64) {
        guard displayScaleRevision != revision else { return }
        displayScaleRevision = revision
        guard monitors.count != displayScales.count || monitors
            .contains(where: { displayScales[$0.id] != $0.backingScale })
        else { return }
        var scales = [Monitor.ID: CGFloat](minimumCapacity: monitors.count)
        for monitor in monitors { scales[monitor.id] = monitor.backingScale }
        let previous = displayScales
        displayScales = scales
        for monitor in monitors where previous[monitor.id] != monitor.backingScale {
            let scale = monitor.backingScale
            if hiddenBarMenu?.popout.key.monitor == monitor.id {
                hiddenBarMenu?.updateDisplayContext(scale: scale)
            }
            if popout?.key.monitor == monitor.id {
                popout?.surface.updateDisplayContext(scale: scale)
            }
            if let headless, headless.key.monitor == monitor.id, let state = widgets[headless.widget] {
                place(state)
            }
            for section in drawer?.sections ?? [] where section.key.monitor == monitor.id {
                section.surface.updateDisplayContext(scale: scale)
            }
            for (name, key) in drawerKeys where key.monitor == monitor.id {
                if let state = widgets[name] { place(state) }
            }
        }
    }

    func updateBarContent(_ next: [ShellBarKey: ShellBarData], changed: UInt64) {
        let refocused = next.contains { $0.value.focusedWorkspace != bars[$0.key]?.focusedWorkspace }
        bars = next
        if refocused { syncFollowedTargets() }
        let root = refreshIslandData() ? config.island?.root : nil
        for state in widgets.values {
            if state.name == root {
                place(state)
            } else if demand(of: state) & changed != 0 {
                state.mailbox?.yield(.dataChanged)
            }
        }
        if root != nil { publishDemand() }
    }

    func palette(for key: ShellBarKey) -> ShellPalette {
        palette(for: key, dark: darkBarKeys())
    }

    private func palette(for key: ShellBarKey, dark: Set<ShellBarKey>) -> ShellPalette {
        guard key.placement == .bar else { return resources.palette }
        if config.desktopThemeName != nil, let style = bars[key]?.style, style.transparent, !style.solidBlack {
            return resources.transparentBarPalette
        }
        if dark.contains(key) { return resources.darkPalette }
        return resources.barPalette ?? resources.palette
    }

    func darkBarKeys() -> Set<ShellBarKey> {
        var keys: Set<ShellBarKey> = []
        for (key, data) in bars where key.placement == .bar && (data.style.solidBlack || data.style.dark) {
            keys.insert(key)
        }
        return keys
    }

    func syncBarPalettes(redraws: Bool = true) {
        let dark = darkBarKeys()
        for state in widgets.values {
            for (key, instance) in state.instances {
                guard let surface = instance.surface else { continue }
                let palette = palette(for: key, dark: dark)
                guard surface.palette !== palette else { continue }
                surface.palette = palette
                if redraws { instance.redraw(text: state.text) }
            }
        }
    }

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
