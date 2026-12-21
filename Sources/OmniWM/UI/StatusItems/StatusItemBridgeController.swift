// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

struct StatusItemPublication {
    let items: [ShellStatusItemSnapshot]
    let bitmaps: [String: CGImage]
}

@MainActor
final class StatusItemBridgeController {
    struct Targets: Equatable {
        var bundles: Set<String> = []
        var mirrors: Set<StatusItemTarget> = []
        var readouts = false

        mutating func merge(_ other: Targets) {
            bundles.formUnion(other.bundles)
            mirrors.formUnion(other.mirrors)
            readouts = readouts || other.readouts
        }
    }

    struct Sources {
        var running: @MainActor (Set<String>) -> [String: [pid_t]] = StatusItemBridgeController.runningTargets
        var observeRunning: @MainActor (@escaping @MainActor @Sendable () -> Void)
            -> (@MainActor () -> Void) = { changed in
                let observation = NSWorkspace.shared.observe(\.runningApplications) { _, _ in
                    Task { @MainActor in changed() }
                }
                return { observation.invalidate() }
            }

        var resolve: (@MainActor ([MenuBarAppCandidate]) async -> [String: [ResolvedMenuBarItem]]?)?
        var capture: @MainActor ([ResolvedMenuBarItem], [MenuBarItemKey: CapturedIcon]) async
            -> [MenuBarItemKey: CapturedIcon] = StatusItemBridgeController.changedIcons
        var notifications = NSWorkspace.shared.notificationCenter
        var agent: @MainActor () -> pid_t? = {
            NSRunningApplication.runningApplications(withBundleIdentifier: StatusItemBridgeController.agentBundleID)
                .first?.processIdentifier
        }
    }

    private struct Mirror {
        let icon: CapturedIcon
        let generation: Int
        let owner: pid_t
        let ordinal: Int

        func isCapture(of resolved: ResolvedMenuBarItem) -> Bool {
            owner == resolved.pid && ordinal == resolved.key.ordinal
        }
    }

    nonisolated static let agentBundleID = NativeMenuBarOverflowWatcher.agentBundleID

    let session: StatusItemSession
    var onPublish: (@MainActor (StatusItemPublication) -> Void)?
    var onCursorWarp: ((CGPoint) -> Void)? {
        get { forwarder.onCursorWarp }
        set { forwarder.onCursorWarp = newValue }
    }

    private let itemService = MenuBarItemService()
    private let forwarder: HiddenBarClickForwarder
    private let sources: Sources
    private var agentWatch: StatusItemAgentWatch?
    private var slots: [String: Targets] = [:]
    private var shown: Set<String> = []
    private var configured = Targets()
    private var live = Targets()
    private var running: [String: [pid_t]] = [:]
    private var names: [String: String] = [:]
    private var items: [String: [ResolvedMenuBarItem]] = [:]
    private var mirrors: [StatusItemTarget: Mirror] = [:]
    private var mirrorGeneration = 0
    private var appObservers: [NSObjectProtocol] = []
    private var stopObservingRunning: (@MainActor () -> Void)?
    private var pending: Set<String> = []
    private var refreshing: Set<String> = []
    private var capturing: Set<StatusItemTarget> = []
    private var refresh: Task<Void, Never>?

    init(
        access: StatusItemSession.MenuAccess,
        reveal: @escaping @MainActor (String, pid_t) -> Bool = { _, _ in false },
        conceal: @escaping @MainActor (String) -> Void = { _ in },
        windows: (@MainActor (MenuBarItemService) -> StatusItemWindows)? = nil,
        backend: StatusItemBackend? = nil,
        sources: Sources = Sources()
    ) {
        forwarder = HiddenBarClickForwarder(itemService: itemService, recordsMissingMenus: false)
        self.sources = sources
        var live = StatusItemBackend.live(service: itemService, forwarder: forwarder, reader: StatusItemMenuReader())
        live.reveal = reveal
        live.conceal = conceal
        live.windows = windows?(itemService)
        session = StatusItemSession(
            backend: backend ?? live,
            access: access,
            notifications: sources.notifications
        )
    }

    var isNeeded: Bool {
        !live.bundles.isEmpty
    }

    var isRefreshing: Bool {
        refresh != nil
    }

    func setShown(_ next: Set<String>) {
        guard next != shown else { return }
        shown = next
        retarget()
    }

    func updateTargets(from config: ShellConfig) {
        slots = Self.slots(in: config)
        retarget()
    }

    func setTargets(_ next: Targets, live nextLive: Targets) {
        guard next != configured || nextLive != live else { return }
        let previous = (configured: configured, live: live)
        configured = next
        live = nextLive
        mirrors = mirrors.filter { next.mirrors.contains($0.key) }
        items = items.filter { next.bundles.contains($0.key) }
        if !refreshing.isSubset(of: nextLive.bundles) || !capturing.isSubset(of: nextLive.mirrors) { yieldRefresh() }
        pending.formIntersection(nextLive.bundles)
        reconcileRuntime(after: previous)
    }

    func open(
        _ request: StatusItemSession.Request,
        menu: StatusItemSession.Menu?,
        report: @escaping @MainActor (String) -> Void
    ) {
        itemService.start()
        yieldRefresh()
        let bundleID = request.target.bundleID
        let task = session.open(request, menu: menu, report: report)
        Task { [weak self] in
            await task.value
            self?.setNeedsRefresh([bundleID])
        }
    }

    func stop() {
        slots = [:]
        shown = []
        configured = Targets()
        live = Targets()
        mirrors = [:]
        items = [:]
        session.cancel()
        stopRuntime()
        itemService.stop()
    }

    private func reconcileRuntime(after previous: (configured: Targets, live: Targets)) {
        guard isNeeded else {
            stopRuntime()
            if configured.bundles.isEmpty { onPublish?(StatusItemPublication(items: [], bitmaps: [:])) }
            return
        }
        let starting = previous.live.bundles.isEmpty
        itemService.start()
        installAppObserversIfNeeded()
        var refresh = Self.revealed(live, after: previous.live)
        if starting || previous.configured.bundles != configured.bundles {
            refresh.formUnion(updateRunning())
        }
        if starting || previous.live.readouts != live.readouts {
            armAgentWatch()
        } else {
            agentWatch?.watch(owners: liveOwners)
        }
        if starting || previous.configured != configured { publish() }
        setNeedsRefresh(refresh)
    }

    private func updateRunning() -> Set<String> {
        let current = sources.running(configured.bundles)
        let changed = configured.bundles.filter { Set(current[$0] ?? []) != Set(running[$0] ?? []) }
        running = current
        let live = Set(running.values.joined())
        items = items.mapValues { $0.filter { live.contains($0.pid) } }
        return changed
    }

    private func yieldRefresh() {
        guard let refresh else { return }
        refresh.cancel()
        self.refresh = nil
        pending.formUnion(refreshing)
        refreshing = []
        capturing = []
    }

    private func stopRuntime() {
        refresh?.cancel()
        refresh = nil
        pending = []
        refreshing = []
        capturing = []
        stopObservingRunning?()
        stopObservingRunning = nil
        appObservers.forEach(sources.notifications.removeObserver)
        appObservers = []
        if let agentWatch {
            self.agentWatch = nil
            itemService.post { agentWatch.end() }
        }
        running = [:]
    }

    private func installAppObserversIfNeeded() {
        guard appObservers.isEmpty else { return }
        stopObservingRunning = sources.observeRunning { [weak self] in
            guard let self, isNeeded else { return }
            let changed = updateRunning()
            guard !changed.isEmpty else { return }
            agentWatch?.watch(owners: liveOwners)
            publish()
            setNeedsRefresh(changed)
        }
        let center = sources.notifications
        let names = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification]
        appObservers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let bundle = app.bundleIdentifier
                else { return }
                let launched = notification.name == NSWorkspace.didLaunchApplicationNotification
                let pid = app.processIdentifier
                let name = app.localizedName
                MainActor.assumeIsolated {
                    self?.applicationChanged(bundle, pid: pid, name: name, launched: launched)
                }
            }
        }
    }

    func applicationChanged(_ bundle: String, pid: pid_t, name: String?, launched: Bool) {
        if bundle == Self.agentBundleID {
            if launched { armAgentWatch() }
            return
        }
        guard configured.bundles.contains(bundle) else { return }
        if launched {
            if let name, !name.isEmpty { names[bundle] = name }
            if running[bundle]?.contains(pid) == true {
                if items[bundle]?.contains(where: { $0.pid == pid }) != true { setNeedsRefresh([bundle]) }
                return
            }
            running[bundle, default: []].append(pid)
        } else {
            guard running[bundle]?.contains(pid) == true else { return }
            running[bundle]?.removeAll { $0 == pid }
            items[bundle]?.removeAll { $0.pid == pid }
            if running[bundle]?.isEmpty == true {
                running[bundle] = nil
                items[bundle] = nil
            }
        }
        agentWatch?.watch(owners: liveOwners)
        publish()
        if launched { setNeedsRefresh([bundle]) }
    }

    private func armAgentWatch() {
        guard let agent = sources.agent() else { return }
        let watch = agentWatch ?? StatusItemAgentWatch { [weak self] in
            Task { @MainActor [weak self] in self?.agentChanged() }
        }
        agentWatch = watch
        watch.watch(owners: liveOwners)
        let readouts = live.readouts
        itemService.post { _ = watch.arm(agent: agent, readouts: readouts) }
    }

    private func agentChanged() {
        if let changes = agentWatch?.takeChanges() { handle(changes) }
    }

    func handle(_ changes: StatusItemAgentWatch.Changes) {
        guard isNeeded else { return }
        if changes.layout { return setNeedsRefresh(live.bundles) }
        setNeedsRefresh(Set(running.compactMap { bundle, pids in
            pids.contains(where: changes.owners.contains) ? bundle : nil
        }))
    }

    private func setNeedsRefresh(_ bundles: Set<String>) {
        guard isNeeded else { return }
        pending.formUnion(bundles.filter { live.bundles.contains($0) && running[$0] != nil })
        guard refresh == nil, !pending.isEmpty, !session.isActive else { return }
        refresh = Task { [weak self] in await self?.drainRefreshes() }
    }

    private func drainRefreshes() async {
        while isNeeded, !pending.isEmpty, !session.isActive, !Task.isCancelled {
            let bundles = pending
            pending = []
            refreshing = bundles
            let candidates = bundles.flatMap { bundle in
                (running[bundle] ?? []).map { MenuBarAppCandidate(bundleID: bundle, pid: $0) }
            }
            let resolved = await resolve(candidates)
            guard isNeeded, !Task.isCancelled, let resolved else { break }
            for bundle in bundles {
                guard let pids = running[bundle] else { continue }
                items[bundle] = (resolved[bundle] ?? []).filter { pids.contains($0.pid) }
            }
            await captureMirrors(in: bundles)
            guard isNeeded, !Task.isCancelled else { break }
            publish()
        }
        guard !Task.isCancelled else { return }
        refresh = nil
        refreshing = []
    }

    private func resolve(_ candidates: [MenuBarAppCandidate]) async -> [String: [ResolvedMenuBarItem]]? {
        if let resolve = sources.resolve { return await resolve(candidates) }
        return await itemService.perform { job in
            try MenuBarItemLocator.currentItems(candidates: candidates, job: job)
        }
    }
}

extension StatusItemBridgeController {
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
            if display == "mirror", let ordinal = Int(exactly: identifier == nil ? max(0, configuredOrdinal) : 0) {
                targets.mirrors.insert(StatusItemTarget(bundleID: bundle, ordinal: ordinal, identifier: identifier))
            }
            slots[slot, default: Targets()].merge(targets)
        }
        return slots
    }

    private func retarget() {
        var all = Targets()
        var shownTargets = Targets()
        for (slot, targets) in slots {
            all.merge(targets)
            if shown.contains(slot) { shownTargets.merge(targets) }
        }
        setTargets(all, live: shownTargets)
    }

    private static func revealed(_ live: Targets, after previous: Targets) -> Set<String> {
        if live.readouts, !previous.readouts { return live.bundles }
        var bundles = live.bundles.subtracting(previous.bundles)
        for mirror in live.mirrors where !previous.mirrors.contains(mirror) {
            bundles.insert(mirror.bundleID)
        }
        return bundles
    }

    private var liveOwners: Set<pid_t> {
        Set(live.bundles.flatMap { running[$0] ?? [] })
    }

    static func runningTargets(_ bundles: Set<String>) -> [String: [pid_t]] {
        var running: [String: [pid_t]] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let bundle = app.bundleIdentifier, bundles.contains(bundle), !app.isTerminated else { continue }
            running[bundle, default: []].append(app.processIdentifier)
        }
        return running
    }

    private func captureMirrors(in bundles: Set<String>) async {
        let display = CGDisplayBounds(CGMainDisplayID())
        let displays = StatusItemSession.activeDisplays()
        var captures: [StatusItemTarget: ResolvedMenuBarItem] = [:]
        for target in live.mirrors where bundles.contains(target.bundleID) {
            if let item = target.item(in: items[target.bundleID] ?? [], on: display, displays: displays) {
                captures[target] = item
            }
        }
        guard !captures.isEmpty else { return }
        let previous = captures.reduce(into: [MenuBarItemKey: CapturedIcon]()) { result, entry in
            if let mirror = mirrors[entry.key], mirror.isCapture(of: entry.value) {
                result[entry.value.key] = mirror.icon
            }
        }
        capturing = Set(captures.keys)
        let changed = await sources.capture(Array(captures.values), previous)
        guard isNeeded, !Task.isCancelled else { return }
        capturing = []
        for (target, item) in captures {
            guard let icon = changed[item.key] else { continue }
            mirrorGeneration &+= 1
            mirrors[target] = Mirror(
                icon: icon,
                generation: mirrorGeneration,
                owner: item.pid,
                ordinal: item.key.ordinal
            )
        }
    }

    nonisolated static func changedIcons(
        _ items: [ResolvedMenuBarItem],
        _ previous: [MenuBarItemKey: CapturedIcon]
    ) async -> [MenuBarItemKey: CapturedIcon] {
        changes(
            await HiddenBarIconCaptureService.captureVisible(
                items,
                timeout: HiddenBarIconCaptureService.captureDeadline
            ),
            from: previous
        )
    }

    nonisolated static func changes(
        _ captured: [MenuBarItemKey: CapturedIcon],
        from previous: [MenuBarItemKey: CapturedIcon]
    ) -> [MenuBarItemKey: CapturedIcon] {
        captured.filter { !HiddenBarIconCache.isVisuallyEqual(previous[$0.key], $0.value) }
    }

    private func publish() {
        guard isNeeded else { return }
        let display = CGDisplayBounds(CGMainDisplayID())
        let displays = StatusItemSession.activeDisplays()
        var snapshots: [ShellStatusItemSnapshot] = []
        var bitmaps: [String: CGImage] = [:]
        for bundle in configured.bundles.sorted() {
            let name = appName(for: bundle)
            let shown = StatusItemTarget.shown(items[bundle] ?? [], on: display, displays: displays)
            guard running[bundle] != nil, !shown.isEmpty else {
                snapshots.append(.placeholder(bundle: bundle, name: name, running: running[bundle] != nil))
                continue
            }
            for (ordinal, item) in shown.enumerated() {
                let identity = item.semanticIdentity
                let mirror = mirrors.first { target, mirror in
                    target.bundleID == bundle && mirror.isCapture(of: item)
                        && (target.identifier.map { $0 == identity?.identifier } ?? (target.ordinal == ordinal))
                }
                var image: String?
                if let (target, mirror) = mirror {
                    let id = "status-item/\(target.bundleID)/\(target.identifier ?? String(target.ordinal))/\(mirror.generation)"
                    bitmaps[id] = mirror.icon.image
                    image = id
                }
                let scale = max(1, mirror?.value.icon.scale ?? 1)
                snapshots.append(ShellStatusItemSnapshot(
                    id: "\(bundle)#\(ordinal)", bundleID: bundle, ordinal: ordinal, appName: name,
                    identifier: identity?.identifier ?? "", title: identity?.title ?? "",
                    detail: identity?.accessibilityDescription ?? identity?.help ?? "",
                    mirrorImage: image,
                    mirrorWidth: mirror.map { Double(CGFloat($0.value.icon.image.width) / scale) }
                        ?? Double(item.bounds.width),
                    mirrorHeight: mirror.map { Double(CGFloat($0.value.icon.image.height) / scale) }
                        ?? Double(item.bounds.height),
                    running: true
                ))
            }
        }
        onPublish?(StatusItemPublication(items: snapshots, bitmaps: bitmaps))
    }

    private func appName(for bundle: String) -> String {
        if let name = names[bundle] { return name }
        let name = Self.appName(for: bundle)
        names[bundle] = name
        return name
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
}
