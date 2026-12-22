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
