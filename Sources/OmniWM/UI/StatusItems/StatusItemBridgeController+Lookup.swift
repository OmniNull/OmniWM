// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

struct DiscoveredStatusItem: Equatable, Identifiable, Sendable {
    let key: MenuBarItemKey
    let appName: String
    let identifier: String
    let title: String
    let detail: String

    var id: String {
        key.shellID
    }
}

enum StatusItemDiscovery {
    @MainActor
    static func discover(
        run: @MainActor ([MenuBarAppCandidate]) async -> [String: [ResolvedMenuBarItem]]? = currentItems
    ) async -> [DiscoveredStatusItem] {
        let own = Bundle.main.bundleIdentifier
        var names: [String: String] = [:]
        var candidates: [MenuBarAppCandidate] = []
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            guard let bundle = app.bundleIdentifier, bundle != own,
                  bundle != StatusItemBridgeController.agentBundleID
            else { continue }
            candidates.append(MenuBarAppCandidate(bundleID: bundle, pid: app.processIdentifier))
            names[bundle] = names[bundle] ?? app.localizedName ?? bundle
        }
        guard let resolved = await run(candidates) else { return [] }
        let display = CGDisplayBounds(CGMainDisplayID())
        let displays = StatusItemSession.activeDisplays()
        var discovered: [DiscoveredStatusItem] = []
        for (bundle, items) in resolved {
            let name = names[bundle] ?? bundle
            for (ordinal, item) in StatusItemTarget.shown(items, on: display, displays: displays).enumerated() {
                let identity = item.semanticIdentity
                discovered.append(DiscoveredStatusItem(
                    key: MenuBarItemKey(bundleID: bundle, ordinal: ordinal),
                    appName: name,
                    identifier: identity?.identifier ?? "",
                    title: identity?.title ?? "",
                    detail: identity?.accessibilityDescription ?? identity?.help ?? ""
                ))
            }
        }
        return discovered.sorted {
            ($0.appName.lowercased(), $0.key.bundleID, $0.key.ordinal)
                < ($1.appName.lowercased(), $1.key.bundleID, $1.key.ordinal)
        }
    }

    @MainActor
    static func currentItems(_ candidates: [MenuBarAppCandidate]) async -> [String: [ResolvedMenuBarItem]]? {
        let service = MenuBarItemService()
        service.start()
        defer { service.stop() }
        return await service.perform { job in
            let agent = MenuBarItemLocator.HostedItemIndex()
            let owners = agent.owners
            return try MenuBarItemLocator.currentItems(
                candidates: owners.isEmpty ? candidates : candidates.filter { owners.contains($0.pid) },
                agent: agent,
                job: job
            )
        }
    }

    @MainActor
    static func icons(for items: [DiscoveredStatusItem]) -> [String: NSImage] {
        var icons: [String: NSImage] = [:]
        for bundle in Set(items.map(\.key.bundleID)) {
            if let icon = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.icon {
                icons[bundle] = icon
            }
        }
        return icons
    }
}

extension StatusItemBridgeController {
    struct Targets: Equatable {
        var bundles: Set<String> = []
        var pins: Set<StatusItemTarget> = []
        var mirrors: Set<StatusItemTarget> = []
        var readouts = false

        mutating func merge(_ other: Targets) {
            bundles.formUnion(other.bundles)
            pins.formUnion(other.pins)
            mirrors.formUnion(other.mirrors)
            readouts = readouts || other.readouts
        }
    }

    static func runningTargets(_ bundles: Set<String>) -> [String: [pid_t]] {
        var running: [String: [pid_t]] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let bundle = app.bundleIdentifier, bundles.contains(bundle), !app.isTerminated else { continue }
            running[bundle, default: []].append(app.processIdentifier)
        }
        return running
    }

    static func appName(for bundleID: String) -> String {
        if let name = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName,
           !name.isEmpty
        {
            return name
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path)
        }
        return bundleID
    }

    static func slots(in config: ShellConfig) -> [String: Targets] {
        var slots: [String: Targets] = [:]
        let placed = config.leading + config.center + config.trailing + config.drawers.flatMap(\.widgets)
        for slot in placed where ShellSlotID.base(slot) == "status-item" {
            let fields = ShellWidgetSettingsModel.fields(widget: slot, config: config)
            guard let bundle = fields["bundleID"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !bundle.isEmpty
            else { continue }
            let display = fields["display"]?.string ?? "themed"
            var targets = Targets(bundles: [bundle], readouts: display == "themed" || display == "text_only")
            let identifier = fields["identifier"]?.string.flatMap { $0.isEmpty ? nil : $0 }
            let configuredOrdinal = (fields["ordinal"]?.number ?? 0).rounded(.down)
            if let ordinal = Int(exactly: identifier == nil ? max(0, configuredOrdinal) : 0) {
                let pin = StatusItemTarget(bundleID: bundle, ordinal: ordinal, identifier: identifier)
                targets.pins.insert(pin)
                if display == "mirror" { targets.mirrors.insert(pin) }
            }
            slots[slot, default: Targets()].merge(targets)
        }
        return slots
    }
}
