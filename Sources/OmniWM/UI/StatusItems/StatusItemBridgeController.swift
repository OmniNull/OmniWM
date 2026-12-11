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
    }

    struct Sources {
        var running: @MainActor (Set<String>) -> [String: [pid_t]] = StatusItemBridgeController.runningTargets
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
    private var demanded = false
    private var targets = Targets()
    private var running: [String: [pid_t]] = [:]
    private var names: [String: String] = [:]
    private var items: [String: [ResolvedMenuBarItem]] = [:]
    private var mirrors: [StatusItemTarget: Mirror] = [:]
    private var mirrorGeneration = 0
    private var appObservers: [NSObjectProtocol] = []
    private var pending: Set<String> = []
    private var refreshing: Set<String> = []
    private var refresh: Task<Void, Never>?

    init(
        setMenuAccess: @escaping (Bool) -> Bool,
        menuBarHidden: @escaping () -> Bool,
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
            setMenuAccess: setMenuAccess,
            menuBarHidden: menuBarHidden,
            notifications: sources.notifications
        )
    }

    var isNeeded: Bool {
        demanded && !targets.bundles.isEmpty
    }

    var isRefreshing: Bool {
        refresh != nil
    }

    func setDemand(_ isDemanded: Bool) {
        guard demanded != isDemanded else { return }
        demanded = isDemanded
        reconcileRuntime()
    }

    func updateTargets(from config: ShellConfig) {
        setTargets(Self.targets(in: config))
    }

    func setTargets(_ next: Targets) {
        guard next != targets else { return }
        targets = next
        mirrors = mirrors.filter { next.mirrors.contains($0.key) }
        items = items.filter { next.bundles.contains($0.key) }
        reconcileRuntime()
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
        demanded = false
        targets = Targets()
        mirrors = [:]
        items = [:]
        session.cancel()
        stopRuntime()
        itemService.stop()
    }

    private func reconcileRuntime() {
        guard isNeeded else {
            stopRuntime()
            if targets.bundles.isEmpty { onPublish?(StatusItemPublication(items: [], bitmaps: [:])) }
            return
        }
        itemService.start()
        installAppObserversIfNeeded()
        running = sources.running(targets.bundles)
        dropEndedProcesses()
        armAgentWatch()
        publish()
        setNeedsRefresh(targets.bundles)
    }

    private func dropEndedProcesses() {
        let live = Set(running.values.joined())
        items = items.mapValues { $0.filter { live.contains($0.pid) } }
    }

    private func yieldRefresh() {
        guard let refresh else { return }
        refresh.cancel()
        self.refresh = nil
        pending.formUnion(refreshing)
        refreshing = []
    }

    private func stopRuntime() {
        refresh?.cancel()
        refresh = nil
        pending = []
        refreshing = []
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

    private func applicationChanged(_ bundle: String, pid: pid_t, name: String?, launched: Bool) {
        if bundle == Self.agentBundleID {
            if launched { armAgentWatch() }
            return
        }
        guard targets.bundles.contains(bundle) else { return }
        if launched {
            running[bundle, default: []].append(pid)
            if let name, !name.isEmpty { names[bundle] = name }
        } else {
            running[bundle]?.removeAll { $0 == pid }
            if running[bundle]?.isEmpty == true {
                running[bundle] = nil
                items[bundle] = nil
            }
        }
        agentWatch?.watch(owners: Set(running.values.joined()))
        publish()
        if launched { setNeedsRefresh([bundle]) }
    }

    private func armAgentWatch() {
        guard let agent = sources.agent() else { return }
        let watch = agentWatch ?? StatusItemAgentWatch { [weak self] in
            Task { @MainActor [weak self] in self?.agentChanged() }
        }
        agentWatch = watch
        watch.watch(owners: Set(running.values.joined()))
        let readouts = targets.readouts
        itemService.post { _ = watch.arm(agent: agent, readouts: readouts) }
    }

    private func agentChanged() {
        if let changes = agentWatch?.takeChanges() { handle(changes) }
    }

    func handle(_ changes: StatusItemAgentWatch.Changes) {
        guard isNeeded else { return }
        if changes.layout { return setNeedsRefresh(Set(running.keys)) }
        setNeedsRefresh(Set(running.compactMap { bundle, pids in
            pids.contains(where: changes.owners.contains) ? bundle : nil
        }))
    }

    private func setNeedsRefresh(_ bundles: Set<String>) {
        guard isNeeded else { return }
        pending.formUnion(bundles.filter { running[$0] != nil })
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
            for bundle in bundles where running[bundle] != nil {
                items[bundle] = resolved[bundle] ?? []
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
    static func targets(in config: ShellConfig) -> Targets {
        var targets = Targets()
        let placed = config.leading + config.center + config.trailing + config.drawers.flatMap(\.widgets)
        for slot in placed where ShellSlotID.base(slot) == "status-item" {
            let fields = ShellWidgetSettingsModel.fields(widget: slot, config: config)
            guard let bundle = fields["bundleID"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !bundle.isEmpty
            else { continue }
            targets.bundles.insert(bundle)
            let display = fields["display"]?.string ?? "themed"
            targets.readouts = targets.readouts || display == "themed" || display == "text_only"
            guard display == "mirror" else { continue }
            let identifier = fields["identifier"]?.string.flatMap { $0.isEmpty ? nil : $0 }
            let configuredOrdinal = (fields["ordinal"]?.number ?? 0).rounded(.down)
            guard let ordinal = Int(exactly: identifier == nil ? max(0, configuredOrdinal) : 0) else { continue }
            targets.mirrors.insert(StatusItemTarget(bundleID: bundle, ordinal: ordinal, identifier: identifier))
        }
        return targets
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
        for target in targets.mirrors where bundles.contains(target.bundleID) {
            if let item = target.item(in: items[target.bundleID] ?? [], on: display, displays: displays) {
                captures[target] = item
            }
        }
        guard !captures.isEmpty else { return }
        let previous = captures.reduce(into: [MenuBarItemKey: CapturedIcon]()) { result, entry in
            if let mirror = mirrors[entry.key] { result[entry.value.key] = mirror.icon }
        }
        let changed = await sources.capture(Array(captures.values), previous)
        guard isNeeded, !Task.isCancelled else { return }
        for (target, item) in captures {
            guard let icon = changed[item.key] else { continue }
            mirrorGeneration &+= 1
            mirrors[target] = Mirror(icon: icon, generation: mirrorGeneration)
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
        for bundle in targets.bundles.sorted() {
            let name = appName(for: bundle)
            let shown = StatusItemTarget.shown(items[bundle] ?? [], on: display, displays: displays)
            guard running[bundle] != nil, !shown.isEmpty else {
                snapshots.append(.placeholder(bundle: bundle, name: name, running: running[bundle] != nil))
                continue
            }
            for (ordinal, item) in shown.enumerated() {
                let identity = item.semanticIdentity
                let mirror = mirrors.first { target, _ in
                    target.bundleID == bundle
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
