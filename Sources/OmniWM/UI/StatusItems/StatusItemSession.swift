// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Synchronization

enum StatusItemClickMode: String, Sendable {
    case auto
    case native
    case menu
}

final class StatusItemMenuReader: Sendable {
    typealias Opened = (result: HiddenBarMenuSession.OpenResult, page: HiddenBarMenuPage?)
    typealias Selected = (result: HiddenBarMenuSession.SelectionResult, page: HiddenBarMenuPage?)

    private let menu = Mutex<HiddenBarMenuReader?>(nil)

    func open(_ target: ResolvedMenuBarItem, among items: [ResolvedMenuBarItem]) -> Opened {
        menu.withLock { menu in
            var reader = HiddenBarMenuReader()
            let result = (try? reader.open(target: target, cachedItems: items)) ?? .unavailable
            menu = result == .menu ? reader : nil
            return (result, reader.page)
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
    var resolve: @MainActor ([MenuBarAppCandidate]) async -> [ResolvedMenuBarItem]?
    var press: @MainActor (ResolvedMenuBarItem, CGMouseButton) async -> Bool
    var watch: @MainActor (pid_t, MenuBarMenuWatch) async -> Bool
    var bound: @MainActor (MenuBarMenuWatch) -> Void
    var end: @MainActor (MenuBarMenuWatch) -> Void
    var openMenu: @MainActor (ResolvedMenuBarItem, [ResolvedMenuBarItem]) async -> StatusItemMenuReader.Opened
    var selectMenu: @MainActor (String) async -> StatusItemMenuReader.Selected
    var closeMenu: @MainActor () -> Void

    static func live(
        service: MenuBarItemService,
        forwarder: HiddenBarClickForwarder,
        reader: StatusItemMenuReader
    ) -> StatusItemBackend {
        StatusItemBackend(
            resolve: { candidates in
                guard let bundleID = candidates.first?.bundleID else { return nil }
                service.start()
                return await service.resolveItems(
                    candidates: candidates, bundleIDs: [bundleID], allowEmptyBundleIDs: []
                ).itemsByBundleID[bundleID]
            },
            press: { await forwarder.forward(to: $0, button: $1) },
            watch: { await service.watchMenus(of: $0, watch: $1) },
            bound: { service.bound($0) },
            end: { service.end($0) },
            openMenu: { target, items in
                await service.perform { _ in reader.open(target, among: items) } ?? (.unavailable, nil)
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
        let display: CGRect
        let button: CGMouseButton
        let mode: StatusItemClickMode
        let placement: StatusItemPopoverAnchor.Placement?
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

    private enum MenuOutcome {
        case shown
        case press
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
    private let setMenuAccess: (Bool) -> Bool
    private let menuBarHidden: () -> Bool
    private let covers: (CGPoint) -> Bool
    private let displays: () -> [CGRect]
    private let notifications: NotificationCenter
    private var task: Task<Void, Never>?
    private var generation = 0
    private var holdsMenuAccess = false
    private var watch: MenuBarMenuWatch?
    private var termination: NSObjectProtocol?
    private var menu: Menu?
    private var menuClosed: AsyncStream<Void>.Continuation?
    private var selection: Task<Void, Never>?

    init(
        backend: StatusItemBackend,
        setMenuAccess: @escaping (Bool) -> Bool,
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
        let hidden = menuBarHidden()
        if hidden, request.button == .right, !takeMenuAccess() { return report("menu_bar_unavailable") }
        let target: ResolvedMenuBarItem
        let items: [ResolvedMenuBarItem]
        switch await locate(request, hidden: hidden, generation: generation) {
        case let .found(found, all): (target, items) = (found, all)
        case let .failed(reason): return report(reason)
        case .cancelled: return
        }
        if request.button == .left, request.mode != .native, let menu {
            switch await showMenu(target, among: items, request: request, menu: menu, generation: generation) {
            case .shown,
                 .cancelled: return
            case let .failed(reason): return report(reason)
            case .press: break
            }
        }
        var pressed = await press(target, request: request, generation: generation)
        if case .refused = pressed, hidden, !holdsMenuAccess {
            guard takeMenuAccess() else { return report("press_failed") }
            switch await locate(request, hidden: hidden, generation: generation) {
            case let .found(found, _): pressed = await press(found, request: request, generation: generation)
            case let .failed(reason): return report(reason)
            case .cancelled: return
            }
        }
        switch pressed {
        case .pressed: break
        case .refused: return report("press_failed")
        case let .failed(reason): return report(reason)
        case .cancelled: return
        }
        guard let watch else { return }
        backend.bound(watch)
        for await _ in watch.opened where !holdsMenuAccess {
            break
        }
    }

    private func locate(_ request: Request, hidden: Bool, generation: Int) async -> Located {
        let items = await backend.resolve(request.candidates)
        guard isCurrent(request, generation) else { return .cancelled }
        let target = items.flatMap {
            request.target.item(in: $0, on: request.display, displays: displays())
        }
        if hidden, !holdsMenuAccess,
           HiddenBarController.needsMenuAccess(for: target.map { [$0] }, clicking: target?.key, covers: covers)
        {
            guard takeMenuAccess() else { return .failed(target == nil ? "item_not_found" : "menu_bar_hidden") }
            return await locate(request, hidden: hidden, generation: generation)
        }
        guard let target, let items else { return .failed("item_not_found") }
        return .found(target, items)
    }

    private func showMenu(
        _ target: ResolvedMenuBarItem,
        among items: [ResolvedMenuBarItem],
        request: Request,
        menu: Menu,
        generation: Int
    ) async -> MenuOutcome {
        let opened = await backend.openMenu(target, items)
        guard isCurrent(request, generation) else { return .cancelled }
        guard opened.result == .menu, let page = opened.page else {
            return request.mode == .menu ? .failed(opened.result == .noMenu ? "no_menu" : "menu_unavailable") : .press
        }
        let (closed, continuation) = AsyncStream<Void>.makeStream()
        menuClosed = continuation
        guard menu.show(
            page,
            { [weak self] id in self?.select(id, generation: generation) },
            { [weak self] in self?.menuDidClose(generation: generation) }
        ) else { return .failed("menu_unavailable") }
        self.menu = menu
        for await _ in closed {}
        return .shown
    }

    private func select(_ id: String, generation: Int) {
        selection?.cancel()
        selection = Task {
            let selected = await backend.selectMenu(id)
            guard !Task.isCancelled, generation == self.generation else { return }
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

    private func press(_ target: ResolvedMenuBarItem, request: Request, generation: Int) async -> Pressed {
        if watch == nil, holdsMenuAccess || request.placement != nil {
            let watch = MenuBarMenuWatch(onWindow: StatusItemPopoverAnchor.mover(to: request.placement))
            let armed = await backend.watch(target.pid, watch)
            guard isCurrent(request, generation) else {
                backend.end(watch)
                return .cancelled
            }
            if armed {
                self.watch = watch
            } else if holdsMenuAccess {
                return .failed("menu_watch_unavailable")
            }
        }
        let pressed = await backend.press(target, request.button)
        guard isCurrent(request, generation) else { return .cancelled }
        return pressed ? .pressed : .refused
    }

    private func isCurrent(_ request: Request, _ generation: Int) -> Bool {
        !Task.isCancelled && generation == self.generation && request.isSourceCurrent()
            && displays().contains(request.display)
    }

    private func takeMenuAccess() -> Bool {
        if !holdsMenuAccess {
            holdsMenuAccess = setMenuAccess(true)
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

    private func finish() {
        task = nil
        if let termination {
            notifications.removeObserver(termination)
            self.termination = nil
        }
        if let watch {
            self.watch = nil
            backend.end(watch)
        }
        menuClosed?.finish()
        menuClosed = nil
        selection?.cancel()
        selection = nil
        if let menu {
            self.menu = nil
            menu.close()
        }
        backend.closeMenu()
        if holdsMenuAccess {
            holdsMenuAccess = false
            _ = setMenuAccess(false)
        }
    }
}
