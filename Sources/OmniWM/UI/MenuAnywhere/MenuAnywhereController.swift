// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@preconcurrency import AppKit
@preconcurrency import ApplicationServices

enum MenuSubmenuLoadResult {
    case loaded([NSMenuItem])
    case unavailable
}

@MainActor
final class MenuAnywhereController: NSObject, NSMenuDelegate {
    typealias Selection = (path: [String], identifier: NSUserInterfaceItemIdentifier?)
    typealias SubmenuLoader = @MainActor (AXUIElement, AnyObject?, Selector?, Bool) -> MenuSubmenuLoadResult
    typealias MenuLoader = @MainActor (pid_t, MenuContent, AnyObject?, Selector?) -> MenuSubmenuLoadResult
    typealias MenuPresenter = @MainActor (NSMenu, CGPoint) -> Void
    typealias NativeSubmenuOpener = @MainActor (NSRunningApplication, AXUIElement) -> Task<Void, Never>?

    static let shared = MenuAnywhereController(extractor: MenuExtractor())

    private let menuLoader: MenuLoader
    private let submenuLoader: SubmenuLoader
    private let menuPresenter: MenuPresenter
    private let makeMenu: @MainActor () -> NSMenu
    private let usesNativeSubmenus: @MainActor (NSRunningApplication) -> Bool
    private let openNativeSubmenu: NativeSubmenuOpener
    private let navigationTap: MenuAnywhereNavigationTap
    private var currentSource: (NSRunningApplication, MenuContent)?
    private var activeMenu: NSMenu?
    private var selectedNativeSubmenu: AXUIElement?
    private var nativeSubmenuTask: Task<Void, Never>?
    var onMenuTrackingChanged: ((Bool) -> Void)?
    var navigationChords: @MainActor () -> (next: [KeyBinding], previous: [KeyBinding]) = { ([], []) }

    private static let kAXPressAction = "AXPress" as CFString
    private static let appActivationDelay: TimeInterval = 0.1

    convenience init(extractor: MenuExtractor) {
        self.init(
            menuLoader: Self.makeMenuLoader(using: extractor),
            submenuLoader: { root, target, action, isAppleMenu in
                do {
                    let items = try extractor.buildSubmenu(
                        from: root,
                        target: target,
                        action: action,
                        isAppleMenu: isAppleMenu
                    )
                    return .loaded(items)
                } catch {
                    return .unavailable
                }
            }
        )
    }

    convenience init(submenuLoader: @escaping SubmenuLoader) {
        self.init(menuLoader: Self.makeMenuLoader(using: MenuExtractor()), submenuLoader: submenuLoader)
    }

    init(
        menuLoader: @escaping MenuLoader,
        menuPresenter: @escaping MenuPresenter = { menu, location in
            menu.popUp(positioning: nil, at: location, in: nil)
        },
        makeMenu: @escaping @MainActor () -> NSMenu = { NSMenu() },
        usesNativeSubmenus: @escaping @MainActor (NSRunningApplication) -> Bool = MenuAnywhereController
            .bundlesJetBrainsScreenMenu,
        openNativeSubmenu: @escaping NativeSubmenuOpener = MenuAnywhereController.scheduleNativeSubmenu,
        navigationTap: MenuAnywhereNavigationTap = MenuAnywhereNavigationTap(),
        submenuLoader: @escaping SubmenuLoader
    ) {
        self.menuLoader = menuLoader
        self.menuPresenter = menuPresenter
        self.makeMenu = makeMenu
        self.usesNativeSubmenus = usesNativeSubmenus
        self.openNativeSubmenu = openNativeSubmenu
        self.navigationTap = navigationTap
        self.submenuLoader = submenuLoader
        super.init()
    }

    private static func bundlesJetBrainsScreenMenu(_ app: NSRunningApplication) -> Bool {
        guard app.bundleIdentifier?.hasPrefix("com.jetbrains.") == true, let bundle = app.bundleURL else {
            return false
        }
        return FileManager.default.fileExists(
            atPath: bundle.appendingPathComponent("Contents/bin/libmacscreenmenu64.dylib").path
        )
    }

    private static func makeMenuLoader(using extractor: MenuExtractor) -> MenuLoader {
        { pid, content, target, action in
            guard let menuBar = extractor.getMenuBar(for: pid) else { return .unavailable }
            do {
                return .loaded(
                    try extractor.buildMenu(from: menuBar, content: content, target: target, action: action)
                )
            } catch {
                return .unavailable
            }
        }
    }

    func showNativeMenu() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        showNativeMenu(for: app, content: .all) { _ in NSEvent.mouseLocation }
    }

    func showNativeMenu(
        for app: NSRunningApplication,
        content: MenuContent,
        anchor: CGRect,
        edge: PopupAttachment.Edge,
        visibleFrame: CGRect
    ) {
        showNativeMenu(for: app, content: content) { menu in
            let frame = PopupAttachment(sourceFrame: anchor, edge: edge)
                .frame(size: menu.size, visibleFrame: visibleFrame)
            return CGPoint(x: frame.minX, y: frame.maxY)
        }
    }

    func cancelTracking() {
        selectedNativeSubmenu = nil
        cancelNativeSubmenu()
        navigationTap.stop()
        activeMenu?.cancelTracking()
    }

    private func showNativeMenu(
        for app: NSRunningApplication,
        content: MenuContent,
        location: (NSMenu) -> CGPoint
    ) {
        guard activeMenu == nil else { return }
        cancelNativeSubmenu()
        let result = menuLoader(
            app.processIdentifier, content, self, #selector(menuAction(_:))
        )
        if content == .all, case .unavailable = result { return }

        let menu = makeMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        populate(menu, with: result, showsStatus: content != .all)
        if content == .application, usesNativeSubmenus(app) {
            routeNativeSubmenus(in: menu)
        }
        currentSource = (app, content)
        activeMenu = menu

        onMenuTrackingChanged?(true)
        menuPresenter(menu, location(menu))
        let selection = selectedNativeSubmenu
        selectedNativeSubmenu = nil
        cleanupActiveMenu()
        if let selection { nativeSubmenuTask = openNativeSubmenu(app, selection) }
    }

    private func routeNativeSubmenus(in menu: NSMenu) {
        for item in menu.items where item.submenu != nil {
            item.submenu = nil
            if item.isEnabled {
                item.target = self
                item.action = #selector(selectNativeSubmenu(_:))
            }
        }
    }

    @objc private func selectNativeSubmenu(_ sender: NSMenuItem) {
        guard let activeMenu, sender.menu === activeMenu, sender.isEnabled else { return }
        selectedNativeSubmenu = sender.representedObject.flatMap { AXUIElement.from($0 as CFTypeRef) }
    }

    private static func scheduleNativeSubmenu(
        _ app: NSRunningApplication,
        _ element: AXUIElement
    ) -> Task<Void, Never>? {
        guard !app.isTerminated else { return nil }
        if !app.isActive { app.activate(options: []) }
        return Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.appActivationDelay))
            guard !Task.isCancelled, app.isActive, !app.isTerminated else { return }
            performAXAction(element, kAXPressAction, noteKey: "nativeSubmenuPressFailed")
        }
    }

    private func cancelNativeSubmenu() {
        nativeSubmenuTask?.cancel()
        nativeSubmenuTask = nil
    }

    private func cleanupActiveMenu() {
        guard let menu = activeMenu else { return }

        navigationTap.stop()
        cleanupMenuItems(menu.items)
        menu.removeAllItems()
        activeMenu = nil
        currentSource = nil
        onMenuTrackingChanged?(false)
    }

    private func cleanupMenuItems(_ items: [NSMenuItem]) {
        for item in items {
            if let submenu = item.submenu {
                cleanupMenuItems(submenu.items)
                submenu.removeAllItems()
            }
            item.representedObject = nil
            item.target = nil
            item.action = nil
        }
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        guard let representedObject = sender.representedObject,
              let element = AXUIElement.from(representedObject as CFTypeRef),
              let (app, content) = currentSource, !app.isTerminated
        else { return }

        let canRetry = { app.isActive && !app.isTerminated }
        if app.isActive {
            pressMenuItem(
                element, selection: Self.uniqueSelection(of: sender), pid: app.processIdentifier,
                content: content, canRetry: canRetry
            )
        } else {
            let selection = Self.uniqueSelection(of: sender, allowMissingIdentifier: true)
            app.activate(options: [])
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.appActivationDelay) {
                guard !app.isTerminated else { return }
                self.pressMenuItem(
                    element, selection: selection, pid: app.processIdentifier,
                    content: content, canRetry: canRetry
                )
            }
        }
    }

    static func uniqueSelection(of item: NSMenuItem, allowMissingIdentifier: Bool = false) -> Selection? {
        guard allowMissingIdentifier || item.identifier != nil else { return nil }
        var path: [String] = []
        for step in sequence(first: item, next: { $0.parent }) {
            let title = step.title
            guard let menu = step.menu, !title.isEmpty,
                  !menu.items.contains(where: { $0 !== step && $0.title == title })
            else { return nil }
            path.append(title)
        }
        path.reverse()
        return (path, item.identifier)
    }

    func pressMenuItem(
        _ element: AXUIElement, selection: @autoclosure () -> Selection?, pid: pid_t, content: MenuContent,
        canRetry: () -> Bool,
        press: (AXUIElement) -> AXError = { performAXAction($0, kAXPressAction, noteKey: "performPressFailed") }
    ) {
        guard press(element) == .invalidUIElement, canRetry(), let selection = selection(),
              !selection.path.isEmpty else { return }
        var level = menuLoader(pid, content, nil, nil)
        for (index, title) in selection.path.enumerated() {
            guard case let .loaded(items) = level else { return }
            var match: NSMenuItem?
            for candidate in items where candidate.title == title {
                guard match == nil else { return }
                match = candidate
            }
            guard let item = match, item.isEnabled, !item.isHidden else { return }
            if index == selection.path.count - 1 {
                guard item.submenu == nil, item.identifier == selection.identifier,
                      let value = item.representedObject,
                      let fresh = AXUIElement.from(value as CFTypeRef), !CFEqual(fresh, element), canRetry()
                else { return }
                _ = press(fresh)
                return
            }
            guard let menu = item.submenu, let root = menu.axRootElement else { return }
            level = submenuLoader(root, nil, nil, menu.identifier == NSMenu.appleSubmenuIdentifier)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === activeMenu else { return }
        let chords = navigationChords()
        navigationTap.start(next: chords.next, previous: chords.previous)
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === activeMenu else { return }
        navigationTap.stop()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === activeMenu { return }
        menu.autoenablesItems = false
        guard menu.items.isEmpty, let root = menu.axRootElement else { return }

        let isAppleMenu = menu.identifier == NSMenu.appleSubmenuIdentifier
        populate(menu, with: submenuLoader(root, self, #selector(menuAction(_:)), isAppleMenu))
    }

    private func populate(_ menu: NSMenu, with result: MenuSubmenuLoadResult, showsStatus: Bool = true) {
        switch result {
        case let .loaded(items) where !items.isEmpty:
            items.forEach(menu.addItem)
        case .loaded:
            if showsStatus { menu.addItem(statusItem(title: "(No items)")) }
        case .unavailable:
            menu.addItem(statusItem(title: "(Unavailable)"))
        }
    }

    private func statusItem(title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}
