// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Synchronization

final class StatusItemMenuReader: Sendable {
    struct Opened: Sendable {
        let result: HiddenBarMenuSession.OpenResult
        let page: HiddenBarMenuPage?
        var failedReading = false
    }

    typealias Selected = (result: HiddenBarMenuSession.SelectionResult, page: HiddenBarMenuPage?)

    private let menu = Mutex<HiddenBarMenuReader?>(nil)

    func open(_ target: ResolvedMenuBarItem, among items: [ResolvedMenuBarItem]) -> Opened {
        menu.withLock { menu in
            var reader = HiddenBarMenuReader()
            do {
                let result = try reader.open(target: target, cachedItems: items)
                menu = result == .menu ? reader : nil
                return Opened(result: result, page: reader.page)
            } catch {
                menu = nil
                return Opened(result: .unavailable, page: nil, failedReading: true)
            }
        }
    }

    func select(_ id: String, while current: @Sendable () -> Bool) -> Selected {
        menu.withLock { menu in
            guard var reader = menu.take() else { return (.ignored, nil) }
            let result = reader.select(id: id, pressing: current)
            if result != .performed, result != .unavailable { menu = reader }
            return (result, reader.page)
        }
    }

    func close() {
        menu.withLock { $0 = nil }
    }
}

struct StatusItemBackend {
    var resolve: @MainActor ([MenuBarAppCandidate], _ settles: Bool) async -> [ResolvedMenuBarItem]?
    var press: @MainActor (
        ResolvedMenuBarItem,
        CGMouseButton,
        _ settles: Bool,
        _ dispatched: MenuBarItemDispatch?
    ) async -> Bool
    var watch: @MainActor (pid_t, MenuBarMenuWatch) async -> Bool
    var bound: @MainActor (MenuBarMenuWatch) -> Void
    var end: @MainActor (MenuBarMenuWatch) -> Void
    var openMenu: @MainActor (ResolvedMenuBarItem, [ResolvedMenuBarItem]) async -> StatusItemMenuReader.Opened
    var selectMenu: @MainActor (String) async -> StatusItemMenuReader.Selected
    var closeMenu: @MainActor () -> Void
    var reveal: @MainActor (String, pid_t) -> Bool = { _, _ in false }
    var conceal: @MainActor (String) -> Void = { _ in }
    var windows: StatusItemWindows?

    static func live(
        service: MenuBarItemService,
        forwarder: HiddenBarClickForwarder,
        reader: StatusItemMenuReader
    ) -> StatusItemBackend {
        StatusItemBackend(
            resolve: { candidates, settles in
                guard let bundleID = candidates.first?.bundleID else { return nil }
                service.start()
                guard settles else {
                    return await service.perform { job in
                        try MenuBarItemLocator.currentItems(candidates: candidates, job: job)[bundleID]
                    } ?? nil
                }
                return await service.resolveItems(
                    candidates: candidates, bundleIDs: [bundleID], allowEmptyBundleIDs: []
                ).itemsByBundleID[bundleID]
            },
            press: { await forwarder.forward(to: $0, button: $1, settles: $2, dispatched: $3) },
            watch: { await service.watchMenus(of: $0, watch: $1) },
            bound: { service.bound($0) },
            end: { service.end($0) },
            openMenu: { target, items in
                await service.perform { _ in reader.open(target, among: items) }
                    ?? StatusItemMenuReader.Opened(result: .unavailable, page: nil)
            },
            selectMenu: { id in
                await service.perform { job in reader.select(id) { !job.isCancelled } } ?? (.unavailable, nil)
            },
            closeMenu: { service.post { reader.close() } }
        )
    }
}

@MainActor
final class StatusItemSession {
    struct Request {
        let target: StatusItemTarget
        let candidates: [MenuBarAppCandidate]
        let displayId: CGDirectDisplayID
        let display: CGRect
        let button: CGMouseButton
        let mode: StatusItemClickMode
        let placement: StatusItemPopoverAnchor.Placement?
        var concealed = false
        var isSourceCurrent: @MainActor () -> Bool = { true }
    }

    struct Menu {
        let show: @MainActor (
            HiddenBarMenuPage,
            _ select: @escaping @MainActor (String) -> Void,
            _ closed: @escaping @MainActor () -> Void
        ) -> Bool
        let update: @MainActor (HiddenBarMenuPage) -> Void
        let close: @MainActor () -> Void
    }

    private enum Located {
        case found(ResolvedMenuBarItem, [ResolvedMenuBarItem])
        case failed(String)
        case cancelled
    }

    private enum Pressed {
        case pressed
        case refused
        case failed(String)
        case cancelled
    }

    private let backend: StatusItemBackend
    private let setMenuAccess: (CGDirectDisplayID?) -> Bool
    private let menuBarHidden: () -> Bool
    private let covers: (CGPoint) -> Bool
    private let displays: () -> [CGRect]
    private let notifications: NotificationCenter
    private var task: Task<Void, Never>?
    private var generation = 0
    private var holdsMenuAccess = false
    private var leased: String?
    private var watch: MenuBarMenuWatch?
    private var watchedPID: pid_t?
    private var popup: StatusItemPopupWatch?
    private var termination: NSObjectProtocol?
    private var menu: Menu?
    private var menuClosed: AsyncStream<Void>.Continuation?
    private var selection: Task<Void, Never>?

    init(
        backend: StatusItemBackend,
        setMenuAccess: @escaping (CGDirectDisplayID?) -> Bool,
        menuBarHidden: @escaping () -> Bool,
        covers: @escaping (CGPoint) -> Bool = HiddenBarClickForwarder.isCoveredByOwnWindow,
        displays: @escaping () -> [CGRect] = StatusItemSession.activeDisplays,
        notifications: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        self.backend = backend
        self.setMenuAccess = setMenuAccess
        self.menuBarHidden = menuBarHidden
        self.covers = covers
        self.displays = displays
        self.notifications = notifications
    }

    var isActive: Bool {
        task != nil
    }

    @discardableResult
    func open(
        _ request: Request,
        menu: Menu?,
        report: @escaping @MainActor (String) -> Void
    ) -> Task<Void, Never> {
        cancel()
        generation &+= 1
        let generation = generation
        observeTermination(of: Set(request.candidates.map(\.pid)))
        let task = Task { await run(request, menu: menu, generation: generation, report: report) }
        self.task = task
        return task
    }

    func cancel() {
        guard task != nil else { return }
        task?.cancel()
        generation &+= 1
        finish()
    }

    nonisolated static func activeDisplays() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }

    private func run(
        _ request: Request,
        menu: Menu?,
        generation: Int,
        report: @MainActor (String) -> Void
    ) async {
        defer { if generation == self.generation { finish() } }
        guard isCurrent(request, generation) else { return }
        if request.concealed {
            guard let pid = request.candidates.first?.pid, backend.reveal(request.target.bundleID, pid) else {
                return report("item_hidden")
            }
            leased = request.target.bundleID
        }
        let hidden = menuBarHidden()
        if hidden, request.button == .right, !takeMenuAccess(for: request) { return report("menu_bar_unavailable") }
        if request.button == .left, request.mode == .menu {
            guard let menu else { return report("menu_unavailable") }
            await project(request, menu: menu, hidden: hidden, generation: generation, report: report)
            return
        }
        switch await locate(request, pressingHiddenItem: hidden, generation: generation) {
        case let .found(target, _):
            if let reason = await pressAndWait(target, request: request, hidden: hidden, generation: generation) {
                report(reason)
            }
        case let .failed(reason): report(reason)
        case .cancelled: return
        }
    }

    private func pressAndWait(
        _ target: ResolvedMenuBarItem,
        request: Request,
        hidden: Bool,
        generation: Int
    ) async -> String? {
        var pressed = await press(target, request: request, generation: generation)
        if case .refused = pressed, hidden, !holdsMenuAccess {
            guard takeMenuAccess(for: request) else { return "press_failed" }
            switch await locate(request, pressingHiddenItem: true, generation: generation) {
            case let .found(found, _): pressed = await press(found, request: request, generation: generation)
            case let .failed(reason): return reason
            case .cancelled: return nil
            }
        }
        switch pressed {
        case .pressed: break
        case .refused: return "press_failed"
        case let .failed(reason): return reason
        case .cancelled: return nil
        }
        guard let watch else { return nil }
        backend.bound(watch)
        for await _ in watch.opened where !holdsMenuAccess {
            break
        }
        await popup?.settled()
        return nil
    }

    private func project(
        _ request: Request,
        menu: Menu,
        hidden: Bool,
        generation: Int,
        report: @MainActor (String) -> Void
    ) async {
        var recoveringMissingChildren = false
        while true {
            let failure: String
            switch await locate(request, generation: generation) {
            case .cancelled:
                return
            case let .failed(reason):
                if !recoveringMissingChildren {
                    guard hidden, !holdsMenuAccess, takeMenuAccess(for: request) else { return report(reason) }
                    continue
                }
                failure = reason
            case let .found(target, items):
                let opened = await backend.openMenu(target, items)
                guard isCurrent(request, generation) else { return }
                if opened.result == .menu, let page = opened.page {
                    if await !show(page, menu: menu, generation: generation) { report("menu_unavailable") }
                    return
                }
                if opened.failedReading, hidden, !holdsMenuAccess {
                    guard takeMenuAccess(for: request) else { return report("menu_bar_hidden") }
                    continue
                }
                if opened.result == .missingChildren, hidden, !holdsMenuAccess, takeMenuAccess(for: request) {
                    recoveringMissingChildren = true
                    continue
                }
                failure = opened.result == .noMenu || opened.result == .missingChildren ? "no_menu" : "menu_unavailable"
            }
            releaseReveal()
            report(failure)
            _ = await show(.unavailable, menu: menu, generation: generation)
            return
        }
    }

    private func show(_ page: HiddenBarMenuPage, menu: Menu, generation: Int) async -> Bool {
        let (closed, continuation) = AsyncStream<Void>.makeStream()
        menuClosed = continuation
        guard menu.show(
            page,
            { [weak self] id in self?.select(id, generation: generation) },
            { [weak self] in self?.menuDidClose(generation: generation) }
        ) else { return false }
        self.menu = menu
        for await _ in closed {}
        return true
    }

    private func locate(_ request: Request, pressingHiddenItem: Bool = false, generation: Int) async -> Located {
        let items = await backend.resolve(request.candidates, revealed)
        guard isCurrent(request, generation) else { return .cancelled }
        let target = items.flatMap { items -> ResolvedMenuBarItem? in
            guard let item = request.target.item(in: items, on: request.display, displays: displays()),
                  !pressingHiddenItem || request.display.contains(item.bounds.center)
            else { return nil }
            return item
        }
        if pressingHiddenItem, !holdsMenuAccess, needsMenuAccess(target) {
            guard takeMenuAccess(for: request) else {
                return .failed(target == nil ? "item_not_found" : "menu_bar_hidden")
            }
            return await locate(request, pressingHiddenItem: true, generation: generation)
        }
        guard let target, let items else { return .failed("item_not_found") }
        return .found(target, items)
    }

    private func press(_ target: ResolvedMenuBarItem, request: Request, generation: Int) async -> Pressed {
        if let watch, watchedPID != target.pid {
            self.watch = nil
            endWatches(watch)
        }
        if watch == nil, holdsMenuAccess || request.placement != nil {
            let watch = MenuBarMenuWatch()
            let armed = await backend.watch(target.pid, watch)
            guard isCurrent(request, generation) else {
                backend.end(watch)
                return .cancelled
            }
            if armed {
                self.watch = watch
                watchedPID = target.pid
                if let windows = backend.windows {
                    let popup = StatusItemPopupWatch(
                        pid: target.pid, placement: request.placement, menu: watch, windows: windows
                    )
                    self.popup = popup
                    await popup.arm()
                    guard isCurrent(request, generation) else { return .cancelled }
                }
            } else if holdsMenuAccess {
                return .failed("menu_watch_unavailable")
            }
        }
        let pressed = await backend.press(target, request.button, revealed, popup?.beginPress(at: target.bounds))
        guard isCurrent(request, generation) else { return .cancelled }
        if pressed { popup?.pressSucceeded() } else { popup?.pressRefused() }
        return pressed ? .pressed : .refused
    }

    private func finish() {
        task = nil
        if let termination {
            notifications.removeObserver(termination)
            self.termination = nil
        }
        if let watch {
            self.watch = nil
            endWatches(watch)
        }
        popup?.end()
        popup = nil
        menuClosed?.finish()
        menuClosed = nil
        selection?.cancel()
        selection = nil
        if let menu {
            self.menu = nil
            menu.close()
        }
        backend.closeMenu()
        releaseReveal()
    }

    private func releaseReveal() {
        if let leased {
            self.leased = nil
            backend.conceal(leased)
        }
        if holdsMenuAccess {
            holdsMenuAccess = false
            _ = setMenuAccess(nil)
        }
    }
}

extension StatusItemSession {
    private func select(_ id: String, generation: Int) {
        guard selection == nil else { return }
        selection = Task {
            let selected = await backend.selectMenu(id)
            guard !Task.isCancelled, generation == self.generation else { return }
            selection = nil
            switch selected.result {
            case .updated:
                if let page = selected.page { menu?.update(page) }
            case .performed,
                 .unavailable:
                menu?.close()
            case .ignored:
                break
            }
        }
    }

    private func menuDidClose(generation: Int) {
        guard generation == self.generation else { return }
        menu = nil
        selection?.cancel()
        selection = nil
        menuClosed?.finish()
    }

    private var revealed: Bool {
        holdsMenuAccess || leased != nil
    }

    private func needsMenuAccess(_ target: ResolvedMenuBarItem?) -> Bool {
        HiddenBarController.needsMenuAccess(for: target.map { [$0] }, clicking: target?.key, covers: covers)
    }

    private func endWatches(_ watch: MenuBarMenuWatch) {
        watchedPID = nil
        popup?.end()
        popup = nil
        backend.end(watch)
    }

    private func isCurrent(_ request: Request, _ generation: Int) -> Bool {
        !Task.isCancelled && generation == self.generation && request.isSourceCurrent()
            && displays().contains(request.display)
    }

    private func takeMenuAccess(for request: Request) -> Bool {
        if !holdsMenuAccess {
            holdsMenuAccess = setMenuAccess(request.displayId)
        }
        return holdsMenuAccess
    }

    private func observeTermination(of pids: Set<pid_t>) {
        termination = notifications.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let pid = app?.processIdentifier, pids.contains(pid) else { return }
            MainActor.assumeIsolated { self?.cancel() }
        }
    }
}
