// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices

extension StatusItemBridgeController {
    func discoverRunningItems() async -> [DiscoveredStatusItem] {
        let wasRunning = itemService.isRunning
        if !wasRunning { itemService.start() }
        defer { if !wasRunning, !isNeeded { itemService.stop() } }

        let ownBundle = Bundle.main.bundleIdentifier ?? "com.barut.OmniWM"
        let hostedPIDs = Self.menuBarAgentHostedPIDs()
        let eligibleApps = NSWorkspace.shared.runningApplications.filter { app in
            guard let bundle = app.bundleIdentifier, bundle != ownBundle else { return false }
            if let hostedPIDs {
                return hostedPIDs.contains(app.processIdentifier)
            }
            return app.activationPolicy != .prohibited
        }
        let candidates = eligibleApps.compactMap { app -> MenuBarAppCandidate? in
            guard let bundle = app.bundleIdentifier else { return nil }
            return MenuBarAppCandidate(bundleID: bundle, pid: app.processIdentifier)
        }
        let bundles = Set(candidates.map(\.bundleID))
        guard !bundles.isEmpty else { return [] }
        let resolution = await itemService.resolveItems(
            candidates: candidates,
            bundleIDs: bundles,
            allowEmptyBundleIDs: bundles
        )
        var discovered: [DiscoveredStatusItem] = []
        for bundleID in resolution.itemsByBundleID.keys.sorted() {
            let canonical = Self.canonicalItems(from: resolution.itemsByBundleID[bundleID] ?? [])
            guard !canonical.isEmpty else { continue }
            let appName = Self.appName(for: bundleID)
            for entry in canonical {
                let logicalKey = MenuBarItemKey(bundleID: bundleID, ordinal: entry.logicalOrdinal)
                discovered.append(DiscoveredStatusItem(
                    key: logicalKey,
                    appName: appName,
                    identifier: entry.raw.semanticIdentity?.identifier ?? "",
                    title: entry.raw.semanticIdentity?.title ?? "",
                    detail: entry.raw.semanticIdentity?.accessibilityDescription
                        ?? entry.raw.semanticIdentity?.help ?? ""
                ))
            }
        }
        return discovered.sorted {
            ($0.appName.lowercased(), $0.key.ordinal) < ($1.appName.lowercased(), $1.key.ordinal)
        }
    }

    nonisolated static func menuBarAgentHostedPIDs() -> Set<pid_t>? {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent")
            .first?.processIdentifier
        else { return nil }
        let root = AXUIElementCreateApplication(agent)
        AXUIElementSetMessagingTimeout(root, 0.25)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement]
        else { return nil }
        var pids: Set<pid_t> = []
        for window in windows {
            AXUIElementSetMessagingTimeout(window, 0.15)
            var groupsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXChildrenAttribute as CFString, &groupsRef) == .success,
                  let groups = groupsRef as? [AXUIElement]
            else { continue }
            for group in groups {
                AXUIElementSetMessagingTimeout(group, 0.15)
                var itemsRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(group, kAXChildrenAttribute as CFString, &itemsRef) == .success,
                      let items = itemsRef as? [AXUIElement]
                else { continue }
                for item in items {
                    var owner: pid_t = 0
                    if AXUIElementGetPid(item, &owner) == .success, owner != agent {
                        pids.insert(owner)
                    }
                }
            }
        }
        return pids.isEmpty ? nil : pids
    }

    nonisolated static func waitForExtrasMenuBar(pid: pid_t, timeout: Duration = .milliseconds(600)) async {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &value) == .success { return }
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    nonisolated static func displayBand(of rect: CGRect) -> Int {
        Int((rect.minY / 64.0).rounded())
    }

    nonisolated static func canonicalItems(
        from items: [ResolvedMenuBarItem],
        preferredBandY: CGFloat? = nil
    ) -> [CanonicalItem] {
        let nonEmpty = items.filter { !$0.bounds.isEmpty }
        guard !nonEmpty.isEmpty else { return [] }
        let byBand = Dictionary(grouping: nonEmpty) { displayBand(of: $0.bounds) }
            .mapValues { $0.sorted { $0.bounds.minX < $1.bounds.minX } }
        let preferredBand = preferredBandY.map { Int(($0 / 64.0).rounded()) }
        guard let primaryBand = byBand.max(by: { lhs, rhs in
            if lhs.value.count != rhs.value.count { return lhs.value.count < rhs.value.count }
            if let preferredBand {
                let lhsPref = lhs.key == preferredBand ? 1 : 0
                let rhsPref = rhs.key == preferredBand ? 1 : 0
                if lhsPref != rhsPref { return lhsPref < rhsPref }
            }
            return lhs.key > rhs.key
        })?.key, let canonical = byBand[primaryBand] else { return [] }

        let preferredItems = preferredBand.flatMap { byBand[$0] }
        return canonical.enumerated().map { logicalIndex, item in
            if let preferredItems, preferredItems.count == canonical.count {
                return CanonicalItem(logicalOrdinal: logicalIndex, raw: preferredItems[logicalIndex])
            }
            return CanonicalItem(logicalOrdinal: logicalIndex, raw: item)
        }
    }

    nonisolated static func parseTarget(_ raw: String) -> TargetLookup? {
        if let key = MenuBarItemKey(shellID: raw) {
            return TargetLookup(bundleID: key.bundleID, ordinal: key.ordinal, identifier: nil)
        }
        if let tilde = raw.firstIndex(of: "~") {
            let bundle = String(raw[..<tilde])
            let ident = String(raw[raw.index(after: tilde)...])
            guard !bundle.isEmpty else { return nil }
            return TargetLookup(bundleID: bundle, ordinal: 0, identifier: ident.isEmpty ? nil : ident)
        }
        return raw.isEmpty ? nil : TargetLookup(bundleID: raw, ordinal: 0, identifier: nil)
    }

    nonisolated static func selectCanonicalItem(
        in items: [CanonicalItem],
        ordinal: Int,
        identifier: String?
    ) -> CanonicalItem? {
        if let identifier, !identifier.isEmpty,
           let matched = items.first(where: { $0.raw.semanticIdentity?.identifier == identifier })
        {
            return matched
        }
        return items.first { $0.logicalOrdinal == ordinal } ?? items.first
    }

    nonisolated static func selectItem(
        in items: [ResolvedMenuBarItem],
        ordinal: Int,
        identifier: String?
    ) -> ResolvedMenuBarItem? {
        selectCanonicalItem(in: canonicalItems(from: items), ordinal: ordinal, identifier: identifier)?.raw
    }

    static func appName(for bundleID: String) -> String {
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }),
           let name = running.localizedName, !name.isEmpty
        {
            return name
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let bundle = Bundle(url: url)
            if let display = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !display.isEmpty {
                return display
            }
            if let name = bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String, !name.isEmpty {
                return name
            }
            return url.deletingPathExtension().lastPathComponent
        }
        return bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }
}
