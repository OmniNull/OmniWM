// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension ShellWidgetHost {
    private static let titleDemand = ShellDataKey.title.bit | ShellDataKey.bar.bit
    private static let barWindowLayoutDemand = ShellDataKey.barWindowLayout.bit
    private static let visibleContainersDemand = ShellDataKey.visibleContainers.bit
    private static let barDerivedDemand = barWindowLayoutDemand | visibleContainersDemand
    private static let statusItemsDemand = ShellDataKey.statusItems.bit

    func publishDemand() {
        var demand: UInt64 = 0
        var readers: [(deps: UInt64, interval: Double?)] = []
        readers.reserveCapacity(widgets.count)
        for state in widgets.values {
            let deps = self.demand(of: state)
            demand |= deps
            readers.append((deps, interval(of: state)))
        }
        feed?.setDemand(demand & ~Self.barDerivedDemand, cadence: ShellDataFeed.Cadence.of(readers))
        publishHostDemands(demand)
    }

    func publishHostDemands(_ demand: UInt64) {
        publishTitleDemand(demand & Self.titleDemand != 0)
        publishBarWindowLayoutDemand(demand & Self.barWindowLayoutDemand != 0)
        publishVisibleContainersDemand(demand & Self.visibleContainersDemand != 0)
        publishStatusItemsDemand(demand)
    }

    func interval(of state: WidgetState) -> Double? {
        config.widgetIntervals[state.name] ?? state.declaration.interval
    }

    func demand(of state: WidgetState) -> UInt64 {
        var deps: UInt64 = state.package == nil ? 0 : state.backgroundDemand
        var active = false
        for (key, instance) in state.instances
            where key.placement != .island || islandData[key]?.surface?.visible == true
        {
            active = true
            deps |= instance.deps | instance.popoutDeps
        }
        return active && state.package != nil && state.failures > 0 ? deps | state.failedDeps : deps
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

    func setBar(on monitor: Monitor.ID, hidden: Bool) {
        guard hiddenBars.contains(monitor) != hidden else { return }
        if hidden { hiddenBars.insert(monitor) } else { hiddenBars.remove(monitor) }
        publishStatusItemsDemand(dataDemand)
    }

    func publishStatusItemsDemand(_ demand: UInt64) {
        let reads = demand & Self.statusItemsDemand != 0 && !isPaused
        guard reads || !shownStatusItems.isEmpty else { return }
        var count = 0
        var changed = false
        if reads {
            for state in widgets.values where showsStatusItems(state) {
                count += 1
                changed = changed || !shownStatusItems.contains(state.name)
            }
        }
        guard changed || count != shownStatusItems.count else { return }
        var shown: Set<String> = []
        if reads {
            for state in widgets.values where showsStatusItems(state) {
                shown.insert(state.name)
            }
        }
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
