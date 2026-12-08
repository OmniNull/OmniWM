// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices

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

struct BridgedStatusItemGraphic {
    let snapshot: ShellStatusItemSnapshot
    let mirror: CapturedIcon?
}

@MainActor
final class StatusItemBridgeController {
    struct TargetLookup: Equatable, Sendable {
        let bundleID: String
        let ordinal: Int
        let identifier: String?
    }

    struct TargetSpec: Equatable {
        let bundleID: String
        var wantsMirror: Bool
    }

    struct CanonicalItem: Sendable {
        let logicalOrdinal: Int
        let raw: ResolvedMenuBarItem
    }

    private static let pollInterval: Duration = .seconds(2)

    let itemService = MenuBarItemService()
    let menuSession = HiddenBarMenuSession()
    var bitmaps = ShellBitmapSet()
    var menuAccessToken: UUID?
    private let forwarder: HiddenBarClickForwarder
    var onPublish: (@MainActor ([BridgedStatusItemGraphic]) -> Void)?
    var onCursorWarp: ((CGPoint) -> Void)? {
        get { forwarder.onCursorWarp }
        set { forwarder.onCursorWarp = newValue }
    }

    private var demanded = false
    private var targets: [String: TargetSpec] = [:]
    private var cachedMirrors: [MenuBarItemKey: CapturedIcon] = [:]
    private var pollTask: Task<Void, Never>?
    private var appObservers: [NSObjectProtocol] = []
    private var generation = 0

    init() {
        forwarder = HiddenBarClickForwarder(itemService: itemService)
    }

    func setDemand(_ isDemanded: Bool) {
        guard demanded != isDemanded else { return }
        demanded = isDemanded
        reconcileRuntime()
    }

    func updateTargets(from config: ShellConfig) {
        var next: [String: TargetSpec] = [:]
        let placed = Set(config.leading + config.center + config.trailing + config.drawers.flatMap(\.widgets))
        for slot in placed where ShellSlotID.base(slot) == "status-item" {
            let fields = ShellWidgetSettingsModel.fields(widget: slot, config: config)
            guard let bundle = fields["bundleID"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !bundle.isEmpty
            else { continue }
            let wantsMirror = fields["display"]?.string == "mirror"
            if var existing = next[bundle] {
                existing.wantsMirror = existing.wantsMirror || wantsMirror
                next[bundle] = existing
            } else {
                next[bundle] = TargetSpec(bundleID: bundle, wantsMirror: wantsMirror)
            }
        }
        guard next != targets else { return }
        targets = next
        reconcileRuntime()
    }

    func stop() {
        demanded = false
        targets = [:]
        cachedMirrors = [:]
        menuSession.close()
        forwarder.cancel()
        stopRuntime()
    }

    func resolvedItem(matching target: String, preferredBandY: CGFloat? = nil) async -> ResolvedMenuBarItem? {
        guard let parsed = Self.parseTarget(target) else { return nil }
        let snapshot = HiddenBarRunningAppsSnapshot.current()
        let candidates = snapshot.candidates.filter { $0.bundleID == parsed.bundleID }
        guard !candidates.isEmpty else { return nil }
        if !itemService.isRunning { itemService.start() }
        let resolution = await itemService.resolveItems(
            candidates: candidates,
            bundleIDs: [parsed.bundleID],
            allowEmptyBundleIDs: []
        )
        guard let items = resolution.itemsByBundleID[parsed.bundleID], !items.isEmpty else { return nil }
        let canonical = Self.canonicalItems(from: items, preferredBandY: preferredBandY)
        return Self.selectCanonicalItem(in: canonical, ordinal: parsed.ordinal, identifier: parsed.identifier)?.raw
    }

    func forwardClick(
        to item: ResolvedMenuBarItem,
        rightClick: Bool = false,
        reanchor: Bool,
        placement: StatusItemPopoverAnchor.Placement?
    ) async {
        let baseline = reanchor ? StatusItemPopoverAnchor.windowSnapshot(for: item.pid) : [:]
        let center = CGPoint(x: item.bounds.midX, y: item.bounds.midY)
        if rightClick, !HiddenBarClickForwarder.isCoveredByOwnWindow(center) {
            await postRightClick(at: item.bounds)
        } else {
            await forwarder.forward(to: item)
        }
        guard reanchor, let placement else { return }
        let baselineIDs = Set(baseline.keys)
        for delay in [Duration.milliseconds(50), .milliseconds(90), .milliseconds(140)] {
            try? await Task.sleep(for: delay)
            if StatusItemPopoverAnchor.reanchorNewlyOpenedPopup(
                pid: item.pid,
                baseline: baselineIDs,
                placement: placement
            ) {
                return
            }
        }
    }

    private func postRightClick(at frame: CGRect) async {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        guard let down = CGEvent(
            mouseEventSource: source, mouseType: .rightMouseDown, mouseCursorPosition: point, mouseButton: .right
        ), let up = CGEvent(
            mouseEventSource: source, mouseType: .rightMouseUp, mouseCursorPosition: point, mouseButton: .right
        ) else { return }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        let restore = CGEvent(source: nil)?.location
        CGWarpMouseCursorPosition(point)
        onCursorWarp?(ScreenCoordinateSpace.toAppKit(point: point))
        try? await Task.sleep(for: .milliseconds(10))
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(50))
        if let restore {
            CGWarpMouseCursorPosition(restore)
            onCursorWarp?(ScreenCoordinateSpace.toAppKit(point: restore))
        }
    }

    var isNeeded: Bool {
        demanded && !targets.isEmpty
    }

    private func reconcileRuntime() {
        guard isNeeded else {
            stopRuntime()
            onPublish?([])
            return
        }
        if !itemService.isRunning { itemService.start() }
        installAppObserversIfNeeded()
        scheduleRefresh()
    }

    private func stopRuntime() {
        generation += 1
        pollTask?.cancel()
        pollTask = nil
        appObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        appObservers = []
        if itemService.isRunning { itemService.stop() }
    }

    private func installAppObserversIfNeeded() {
        guard appObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        let names = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification]
        appObservers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.scheduleRefresh() }
            }
        }
    }

    private func scheduleRefresh() {
        guard isNeeded else { return }
        generation += 1
        let currentGeneration = generation
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, currentGeneration == generation, isNeeded {
                await sampleAndPublish(expectedGeneration: currentGeneration)
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
    }

    private func sampleAndPublish(expectedGeneration: Int) async {
        let specs = targets
        let requestedBundles = Set(specs.keys)
        guard !requestedBundles.isEmpty else { return }
        let snapshot = HiddenBarRunningAppsSnapshot.current()
        let runningBundles = requestedBundles.intersection(snapshot.bundleIDs)
        var canonicalByBundle: [String: [CanonicalItem]] = [:]
        if !runningBundles.isEmpty {
            let candidates = snapshot.candidates.filter { runningBundles.contains($0.bundleID) }
            let resolution = await itemService.resolveItems(
                candidates: candidates,
                bundleIDs: runningBundles,
                allowEmptyBundleIDs: runningBundles
            )
            guard !Task.isCancelled, expectedGeneration == generation else { return }
            canonicalByBundle = resolution.itemsByBundleID.mapValues { Self.canonicalItems(from: $0) }
        }
        await captureMirrors(specs: specs, canonicalByBundle: canonicalByBundle, expectedGeneration: expectedGeneration)
        guard !Task.isCancelled, expectedGeneration == generation else { return }
        onPublish?(buildGraphics(specs: specs, runningBundles: runningBundles, canonicalByBundle: canonicalByBundle))
    }

    private func captureMirrors(
        specs: [String: TargetSpec],
        canonicalByBundle: [String: [CanonicalItem]],
        expectedGeneration: Int
    ) async {
        let entries = specs.values.filter(\.wantsMirror).flatMap { spec in
            (canonicalByBundle[spec.bundleID] ?? []).map { (spec.bundleID, $0) }
        }
        guard !entries.isEmpty else { return }
        let byBand = Dictionary(grouping: entries) { Self.displayBand(of: $0.1.raw.bounds) }
        for bandEntries in byBand.values {
            let rawItems = bandEntries.map(\.1.raw)
            let captured = await HiddenBarIconCaptureService.captureVisible(
                rawItems,
                timeout: HiddenBarIconCaptureService.captureDeadline
            )
            guard !Task.isCancelled, expectedGeneration == generation else { return }
            for (bundleID, canonical) in bandEntries {
                if let icon = captured[canonical.raw.key] {
                    cachedMirrors[MenuBarItemKey(bundleID: bundleID, ordinal: canonical.logicalOrdinal)] = icon
                }
            }
        }
    }

    private func buildGraphics(
        specs: [String: TargetSpec],
        runningBundles: Set<String>,
        canonicalByBundle: [String: [CanonicalItem]]
    ) -> [BridgedStatusItemGraphic] {
        var output: [BridgedStatusItemGraphic] = []
        for bundleID in specs.keys.sorted() {
            let appName = Self.appName(for: bundleID)
            let isRunning = runningBundles.contains(bundleID)
            let items = canonicalByBundle[bundleID] ?? []
            if items.isEmpty {
                output.append(BridgedStatusItemGraphic(
                    snapshot: ShellStatusItemSnapshot(
                        id: "\(bundleID)#0", bundleID: bundleID, ordinal: 0, appName: appName,
                        identifier: "", title: "", detail: "", mirrorImage: nil,
                        mirrorWidth: 18, mirrorHeight: 18, running: isRunning
                    ),
                    mirror: nil
                ))
                continue
            }
            for entry in items {
                let logicalKey = MenuBarItemKey(bundleID: bundleID, ordinal: entry.logicalOrdinal)
                let mirror = specs[bundleID]?.wantsMirror == true ? cachedMirrors[logicalKey] : nil
                let scale = max(1, mirror?.scale ?? 2)
                let width = mirror.map { Double(CGFloat($0.image.width) / scale) }
                    ?? Double(max(18, entry.raw.bounds.width))
                let height = mirror.map { Double(CGFloat($0.image.height) / scale) }
                    ?? Double(max(18, entry.raw.bounds.height))
                let identity = entry.raw.semanticIdentity
                output.append(BridgedStatusItemGraphic(
                    snapshot: ShellStatusItemSnapshot(
                        id: logicalKey.shellID, bundleID: bundleID, ordinal: entry.logicalOrdinal, appName: appName,
                        identifier: identity?.identifier ?? "",
                        title: identity?.title ?? "",
                        detail: identity?.accessibilityDescription ?? identity?.help ?? "",
                        mirrorImage: nil, mirrorWidth: width, mirrorHeight: height, running: true
                    ),
                    mirror: mirror
                ))
            }
        }
        return output
    }
}
