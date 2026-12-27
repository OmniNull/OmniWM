// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension ShellWidgetHost {
    private static let titleDemand = ShellDataKey.title.bit | ShellDataKey.bar.bit
    private static let barWindowLayoutDemand = ShellDataKey.barWindowLayout.bit
    private static let visibleContainersDemand = ShellDataKey.visibleContainers.bit
    private static let barDerivedDemand = barWindowLayoutDemand | visibleContainersDemand
    private static let statusItemsDemand = ShellDataKey.statusItems.bit

    @discardableResult
    func publishDemand() -> Bool {
        var demand: UInt64 = 0
        var shown: UInt64 = 0
        var readers: [(deps: UInt64, interval: Double?)] = []
        readers.reserveCapacity(widgets.count)
        let hiding = !hiddenBars.isEmpty
        let paused = isPaused
        var shownItemCount = 0
        var moved = false
        for state in widgets.values {
            let deps = demands(of: state, hiding: hiding)
            demand |= deps.all
            shown |= deps.shown
            readers.append((deps.shown, interval(of: state)))
            if !paused, deps.all & Self.statusItemsDemand != 0, showsStatusItems(state) {
                shownItemCount += 1
                moved = moved || !shownStatusItems.contains(state.name)
            }
        }
        feed?.setDemand(
            shown & ~Self.barDerivedDemand,
            held: demand & ~shown,
            cadence: ShellDataFeed.Cadence.of(readers)
        )
        publishHostDemands(demand)
        guard moved || shownItemCount != shownStatusItems.count else { return false }
        publishStatusItemsDemand()
        return true
    }

    func setBar(on monitor: Monitor.ID, hidden: Bool) {
        let changed = hidden ? hiddenBars.insert(monitor).inserted : hiddenBars.remove(monitor) != nil
        if changed {
            publishDemand()
        }
    }

    func publishHostDemands(_ demand: UInt64) {
        publishTitleDemand(demand & Self.titleDemand != 0)
        publishBarWindowLayoutDemand(demand & Self.barWindowLayoutDemand != 0)
        publishVisibleContainersDemand(demand & Self.visibleContainersDemand != 0)
    }

    func interval(of state: WidgetState) -> Double? {
        config.widgetIntervals[state.name] ?? state.declaration.interval
    }

    func demand(of state: WidgetState) -> UInt64 {
        demands(of: state, hiding: false).all
    }

    private func demands(of state: WidgetState, hiding: Bool) -> (all: UInt64, shown: UInt64) {
        var shown: UInt64 = state.package == nil ? 0 : state.backgroundDemand
        var hidden: UInt64 = 0
        var active = false
        for (key, instance) in state.instances {
            guard key.placement != .island || islandData[key]?.surface?.visible == true else {
                hidden |= instance.deps & ShellDataKey.privacy.bit
                continue
            }
            active = true
            shown |= instance.popoutDeps
            if hiding, key.placement == .bar, hiddenBars.contains(key.monitor) {
                hidden |= instance.deps
            } else {
                shown |= instance.deps
            }
        }
        if active, state.package != nil {
            shown |= state.failedDeps
        }
        return (shown | hidden, shown | hidden & ~ShellDataFeed.statsDetailDemand)
    }

    func publishTitleDemand(_ demands: Bool) {
        guard demands != demandsWindowTitles else { return }
        demandsWindowTitles = demands
        onTitleDemandChange(demands)
    }

    func publishBarWindowLayoutDemand(_ demands: Bool) {
        guard demands != demandsBarWindowLayout else { return }
        demandsBarWindowLayout = demands
        onBarWindowLayoutDemandChange?(demands)
    }

    func publishVisibleContainersDemand(_ demands: Bool) {
        guard demands != demandsVisibleContainers else { return }
        demandsVisibleContainers = demands
        onVisibleContainersDemandChange?(demands)
    }

    func publishStatusItemsDemand() {
        var shown: Set<String> = []
        if !isPaused {
            for state in widgets.values where showsStatusItems(state) {
                shown.insert(state.name)
            }
        }
        guard shown != shownStatusItems else { return }
        shownStatusItems = shown
        onStatusItemsDemandChange?(shown)
    }

    private func showsStatusItems(_ state: WidgetState) -> Bool {
        guard state.package != nil else { return false }
        for (key, instance) in state.instances
            where (instance.deps | instance.popoutDeps) & Self.statusItemsDemand != 0
        {
            switch key.placement {
            case .island:
                if islandData[key]?.surface?.visible == true { return true }
            case .bar:
                if !hiddenBars.contains(key.monitor) || presents(state.name, at: key) { return true }
            }
        }
        return false
    }

    private func presents(_ widget: String, at key: ShellBarKey) -> Bool {
        if let popout, popout.widget == widget, popout.key == key { return true }
        return drawer?.sections.contains { $0.widget == widget && $0.key == key } == true
    }

    var dataDemand: UInt64 {
        widgets.values.reduce(0) { $0 | demand(of: $1) }
    }
}
