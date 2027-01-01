// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import XCTest

@MainActor
final class ShellSurfaceDesktopTests: XCTestCase {
    private static let clipboardText = "Surface desktop fixture"
    private static let link = "https://example.test/surface"
    private static let appID = "desktop-fixture"
    private static let menuName = "hidden-bar-menu"
    private static let ready = "ready"

    @MainActor
    private final class Desktop {
        let file: URL
        var copied: [ShellClipboardContent] = []
        var opened: [URL] = []
        var pickedWindows: [NSWindow] = []
        var shareViews: [NSView] = []
        var onPick: ((ShellDesktopSource) throws -> Void)?

        init(file: URL) {
            self.file = file
        }

        var platform: ShellDesktopPlatform {
            var platform = ShellDesktopPlatform(
                pick: { [self] _, source, complete in
                    guard let window = source.window, source.isCurrent() else {
                        throw ShellResourceFailure("source_surface_unavailable")
                    }
                    try onPick?(source)
                    pickedWindows.append(window)
                    complete(.success([file]))
                    return {}
                },
                open: { [self] url, complete in
                    opened.append(url)
                    complete(nil)
                },
                reveal: { _ in false }
            )
            platform.clipboardCopy = { [self] in
                copied.append($0)
                return true
            }
            platform.share = { [self] _, _, source, anchor, complete in
                ShellDesktopPlatform.Presentation(start: {
                    guard let (view, _) = anchor.resolve(in: source) else {
                        throw ShellResourceFailure("anchor_unavailable")
                    }
                    self.shareViews.append(view)
                    complete(nil)
                }, cancel: { complete("cancelled") })
            }
            return platform
        }
    }

    @MainActor
    private final class Dialogs {
        var shown: [ShellPermissionPrompts.Request] = []
        var answer: (@MainActor (Bool) -> Void)?
    }

    @MainActor
    struct Surface {
        let view: ShellWidgetSurface
        let window: NSWindow
        let package: ShellWidgetPackage
        let observe: (@escaping () -> Void) -> () -> Void

        func status() -> String? {
            guard let handle = view.layout.handle(forKey: "status") else { return nil }
            return view.text?.string(view.layout.core.content(of: handle).text)
        }

        func assertFocusCancelsClick(_ key: String) throws {
            let forward = try XCTUnwrap(view.onFocusChange)
            var changes: [Bool] = []
            view.onFocusChange = { focused in
                changes.append(focused)
                forward(focused)
            }
            defer { view.onFocusChange = forward }
            try click(key, expectingCancellation: true)
            XCTAssertEqual(changes, [true, false])
            XCTAssertFalse(window.isKeyWindow)
            XCTAssertFalse(view.declaredFocus)
            XCTAssertEqual(view.pressed, .none)
        }

        func click(_ key: String, native: Bool = true, expectingCancellation: Bool = false) throws {
            window.contentView?.layoutSubtreeIfNeeded()
            let handle = try XCTUnwrap(view.layout.handle(forKey: key), key)
            let frame = try XCTUnwrap(view.shownFrame(of: handle), key)
            let point = CGPoint(x: frame.midX, y: frame.midY)
            let previous = view.onAction
            var received: Bool?
            view.onAction = { click in
                received = click.event.mouseClick
                previous?(click)
            }
            defer { view.onAction = previous }
            if native {
                let location = view.view.convert(point, to: nil)
                func event(_ type: NSEvent.EventType) throws -> NSEvent {
                    try XCTUnwrap(NSEvent.mouseEvent(
                        with: type, location: location, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0
                    ))
                }
                view.view.mouseDown(with: try event(.leftMouseDown))
                view.view.mouseUp(with: try event(.leftMouseUp))
            } else {
                view.press(at: point)
                view.release(at: point)
            }
            if expectingCancellation {
                XCTAssertNil(received, key)
            } else {
                XCTAssertEqual(
                    try XCTUnwrap(received, "\(key) at \(frame) in view \(view.view.bounds)"),
                    native
                )
            }
        }

        func screenMonitor() throws -> Monitor.ID {
            let screen = try XCTUnwrap(window.screen)
            return Monitor.ID(displayId: try XCTUnwrap(screen.displayId))
        }
    }

    func testSurfaceCommandDiagnosticUsesThePackageMailboxUntilItCloses() async {
        let motion = MotionPolicy(animationsEnabled: false)
        let manager = WorkspaceBarManager(configDirectory: FileManager.default.temporaryDirectory, motionPolicy: motion)
        let widget = "command-log-fixture"
        let command = Commands().unknown
        let diagnostic = "Unknown omniwm.run command: \"\(command)\""
        let fallback = PrivateText.problem("Widget \(widget): \(diagnostic)")
        let (messages, mailbox) = AsyncStream.makeStream(of: ShellWidgetMessage.self)
        func send() {
            manager.deliverSurfaceCommands(
                [.init(source: nil, text: command)], widget: widget, mailbox: mailbox,
                resources: ShellResources(motion: motion), resolve: { _, _ in ShellCommandOrigin(monitor: .fallback) }
            )
        }
        send()
        mailbox.finish()
        var logs: [String] = []
        for await message in messages {
            guard case let .log(line) = message else { return XCTFail("Expected a package log message") }
            logs.append(line)
        }
        XCTAssertEqual(logs, [diagnostic])
        XCTAssertFalse(LogErrorTap.shared.dump().contains(fallback))

        send()
        XCTAssertTrue(LogErrorTap.shared.dump().contains(fallback))
    }

    func testAppDesktopActionsReachTheOwningWindowWithoutAShellHost() async throws {
        _ = NSApplication.shared
        let fixture = try HostedManagementFixture()
        defer { fixture.close() }
        let manager = configureWithoutHost(fixture.controller)
        let root = manager.shellConfiguration.shellDirectory
        let desktop = try makeDesktop(in: root)
        let dialogs = install(desktop, on: manager, settings: fixture.controller.settings)
        let folder = ShellStyleInstaller.appsDirectory(for: root).appendingPathComponent(Self.appID)
        let commands = Commands()
        try writeScript(in: folder, name: Self.appID, isApp: true, commands: commands)
        let definition = try ShellAppDefinition.load(id: Self.appID, folder: folder)
        XCTAssertTrue(fixture.manager.open(definition, in: fixture.source, newInstance: true))
        let window = try XCTUnwrap(fixture.windows.last)
        window.orderFront(nil)
        let token = WindowToken(pid: getpid(), windowId: window.windowNumber)
        let runtime = try XCTUnwrap(fixture.manager.runtime(for: token))
        verifyPickerFocus(desktop, window: window, fixture: fixture)
        let surface = Surface(
            view: runtime.surface,
            window: window,
            package: runtime.package
        ) { [weak runtime] update in
            let previous = runtime?.onRender
            runtime?.onRender = { previous?()
                update()
            }
            return { runtime?.onRender = previous }
        }
        try await exercise(surface, desktop: desktop, dialogs: dialogs)
        try await exerciseCommands(
            commands, on: surface, controller: fixture.controller,
            monitor: surface.screenMonitor(), testsKeyboard: true
        )
        try await exerciseCallbackCommand(on: surface, controller: fixture.controller)
        try await exerciseQueuedWorkspaceCommand(on: surface, fixture: fixture)
        let origin = ShellDesktopOrigin(
            widget: definition.id, generation: ShellAppRuntime.generation,
            key: ShellTreeKey(instance: .window(runtime.id), view: .window), sourceID: surface.view.sourceID
        )
        try await expectRetiredCommand(on: surface, controller: fixture.controller) {
            runtime.removeRoot(runtime.id)
        }
        try assertGone(runtime.package, origin: origin) { runtime.receive($0) }
        XCTAssertNil(manager.shellHost)
    }

    func testPaletteDesktopActionsReachThePanelWithoutAShellHost() async throws {
        let fixture = CommandPaletteFocusFixture()
        defer { fixture.cleanup() }
        let manager = configureWithoutHost(fixture.controller)
        let root = manager.shellConfiguration.shellDirectory
        let name = ShellWidgetHost.commandPaletteWidget
        let desktop = try makeDesktop(in: root)
        let dialogs = install(desktop, on: manager, settings: fixture.controller.settings)
        let commands = Commands()
        try writeScript(in: root.appendingPathComponent("widgets/\(name)"), name: name, commands: commands)
        let panel = try fixture.show()
        let presenter = try XCTUnwrap(fixture.palette.presentation.shell)
        let package = try XCTUnwrap(presenter.package)
        let surface = Surface(view: presenter.surface, window: panel, package: package) { [weak presenter] update in
            let previous = presenter?.onTree
            presenter?.onTree = { previous?()
                update()
            }
            return { presenter?.onTree = previous }
        }
        try await exercise(surface, desktop: desktop, dialogs: dialogs) {
            fixture.palette.dismiss(reason: .cancel)
            _ = try fixture.show()
            XCTAssertTrue(fixture.palette.presentation.shell === presenter)
            XCTAssertNotNil(manager.shellPermissionPrompts?.active)
        }
        try await exerciseCommands(
            commands, on: surface, controller: fixture.controller, monitor: surface.screenMonitor()
        )
        let origin = ShellDesktopOrigin(
            widget: name, generation: presenter.bitmapGeneration,
            key: ShellTreeKey(bar: presenter.key, view: .popout), sourceID: presenter.desktopSourceID
        )
        fixture.palette.dismiss(reason: .cancel)
        _ = try fixture.show()
        XCTAssertTrue(fixture.palette.presentation.shell === presenter)
        try assertGone(try XCTUnwrap(presenter.package), origin: origin) {
            presenter.receive([name: $0])
        }
        XCTAssertNil(manager.shellHost)
    }

    func testHiddenMenuDesktopActionsReachItsOwnPopoutAndStore() async throws {
        let fixture = CommandPaletteFocusFixture()
        defer { fixture.cleanup() }
        let controller = fixture.controller
        let manager = configureWithoutHost(controller)
        let root = manager.shellConfiguration.shellDirectory
        let desktop = try makeDesktop(in: root)
        let dialogs = install(desktop, on: manager, settings: controller.settings)
        let name = Self.menuName
        let commands = Commands()
        try writeScript(in: root.appendingPathComponent("widgets/\(name)"), name: name, commands: commands)
        let host = makeMenuHost(
            root: root,
            resourceDirectory: fixture.root.appendingPathComponent("resources"),
            manager: manager
        )
        defer { host.closeHiddenBarMenu() }
        let screen = try XCTUnwrap(NSScreen.main)
        let page = HiddenBarMenuPage(title: nil, rows: [], backID: nil)
        let target = CGRect(origin: CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY), size: .zero)
        let anchor = ShellAnchor(frame: target, level: .statusBar)
        let monitor = Self.unusedMonitor(in: controller.workspaceManager)
        func showMenu() throws -> ShellHiddenBarMenu {
            XCTAssertTrue(host.showHiddenBarMenu(page, anchor: anchor, on: monitor, onSelect: { _ in }, onClose: {}))
            let menu = try XCTUnwrap(host.hiddenBarMenu)
            menu.commandManager = manager
            return menu
        }

        let menu = try showMenu()
        let sourcePackage = try XCTUnwrap(menu.tracePackage)
        let surface = Surface(
            view: menu.popout.surface,
            window: menu.popout.panel,
            package: sourcePackage
        ) { [weak menu] update in
            let previous = menu?.popout.surface.onMove
            menu?.popout.surface.onMove = { previous?()
                update()
            }
            return { menu?.popout.surface.onMove = previous }
        }
        try await rendered(Self.ready, on: surface) {}
        surface.view.setVisible(surface.window.isVisible)
        try await exercise(surface, desktop: desktop, dialogs: dialogs)
        let locked = try XCTUnwrap(LockScreenObserver.currentSessionScreenIsLocked())
        if locked { try surface.assertFocusCancelsClick("flex") }
        try await exerciseCommands(
            commands, on: surface, controller: controller, monitor: monitor,
            flexButton: locked ? "flex-click" : "flex"
        )
        print("Hidden menu Flex delivery, desktop locked=\(locked)")
        let resources = await sourcePackage.resourceStore
        XCTAssertTrue(resources === host.desktopServices.resources)
        let origin = ShellDesktopOrigin(
            widget: name, generation: sourcePackage.generation,
            key: ShellTreeKey(bar: menu.popout.key, view: .popout), sourceID: surface.view.sourceID
        )
        let replacement = try showMenu()
        try assertGone(try XCTUnwrap(replacement.tracePackage), origin: origin) {
            replacement.receive([name: $0])
        }
    }

    func testPaletteChildReceivesKeysAndALateEndCannotDismissTheNewSession() throws {
        let fixture = CommandPaletteFocusFixture()
        defer { fixture.cleanup() }
        let palette = fixture.palette
        let panel = try fixture.show()
        let first = child(of: panel)
        let end = try palette.beginShellDesktopFocus(panel, child: first)
        let resign = Notification(name: NSWindow.didResignKeyNotification, object: panel)
        XCTAssertTrue(fixture.registry.contains(window: first))
        palette.windowDidResignKey(resign)
        XCTAssertTrue(palette.isVisible)
        XCTAssertFalse(palette.handlesLocalKey(try key(in: first)))

        palette.dismiss(reason: .cancel)
        let nextPanel = try fixture.show()
        let next = child(of: nextPanel)
        let finish = try palette.beginShellDesktopFocus(nextPanel, child: next)
        end(true)
        XCTAssertFalse(fixture.registry.contains(window: first))
        XCTAssertTrue(fixture.registry.contains(window: next))
        XCTAssertFalse(palette.handlesLocalKey(try key(in: next)))
        palette.windowDidResignKey(resign)
        XCTAssertTrue(palette.isVisible)
        finish(false)
        XCTAssertFalse(fixture.registry.contains(window: next))
        XCTAssertTrue(palette.handlesLocalKey(try key(in: next)))
        palette.windowDidResignKey(resign)
        XCTAssertFalse(palette.isVisible)
    }
}

extension ShellSurfaceDesktopTests {
    private func exercise(
        _ surface: Surface, desktop: Desktop, dialogs: Dialogs, beforeAllow: () throws -> Void = {}
    ) async throws {
        try await rendered(Self.ready, on: surface) {}
        try await rendered("copied", on: surface) { try surface.click("copy") }
        XCTAssertEqual(desktop.copied, [.text(Self.clipboardText)])
        try await rendered("picked", on: surface) { try surface.click("pick") }
        XCTAssertEqual(desktop.pickedWindows, [surface.window])
        try await rendered("shared", on: surface) { try surface.click("share") }
        XCTAssertEqual(desktop.shareViews, [surface.view.view])
        try await rendered("opened", on: surface) { try surface.click("link") }
        XCTAssertEqual(desktop.opened.map(\.absoluteString), [Self.link])
        XCTAssertTrue(dialogs.shown.isEmpty)

        try await rendered("url_needs_click", on: surface) { try surface.click("link", native: false) }
        try await rendered("ready", on: surface) { try surface.click("reset") }
        try await rendered("url_needs_click", on: surface) { try surface.click("link", native: false) }
        XCTAssertEqual(dialogs.shown.count, 1)
        guard case .link = dialogs.shown.first else { return XCTFail("Expected a link permission") }
        try beforeAllow()
        try XCTUnwrap(dialogs.answer)(true)
        XCTAssertEqual(desktop.opened.map(\.absoluteString), [Self.link])
        try await rendered("opened", on: surface) { try surface.click("link", native: false) }
        XCTAssertEqual(desktop.opened.map(\.absoluteString), [Self.link, Self.link])
    }

    func rendered(_ expected: String, on surface: Surface, send: () throws -> Void) async throws {
        let completed = expectation(description: "The surface renders \(expected)")
        var seen = false
        func check() {
            if !seen, surface.status() == expected {
                seen = true
                completed.fulfill()
            }
        }
        let stop = surface.observe(check)
        defer { stop() }
        try send()
        check()
        await fulfillment(of: [completed], timeout: failureBound)
        guard seen else {
            throw ShellResourceFailure("Expected \(expected), last status was \(surface.status() ?? "missing")")
        }
        XCTAssertTrue(surface.window.isVisible)
    }

    private func assertGone(
        _ package: ShellWidgetPackage, origin: ShellDesktopOrigin, deliver: (ShellWidgetDelivery) -> Void
    ) throws {
        let ledger = package.services
        let owner = ShellServiceOwner(generation: ledger.generation, owner: 0, epoch: 0)
        let id = ShellServiceID(owner: owner, request: ShellInvocation.next())
        XCTAssertTrue(ledger.register(id, cancel: {}))
        ledger.attachWake {}
        var delivery = ShellWidgetDelivery(generation: package.generation)
        delivery.effects = .init(services: .init(desktop: [ShellDesktopSubmission(
            request: ShellDesktopRequest(id: id, action: .pick(multiple: false)),
            component: nil, origin: origin, clicked: true, consent: nil
        )]))
        deliver(delivery)
        let completion = try XCTUnwrap(ledger.takeBatch().first)
        XCTAssertEqual(completion.id, id)
        XCTAssertEqual(
            try ShellServiceValue.decode(completion.payload).fields?["error"]?.string,
            "source_surface_unavailable"
        )
        _ = ledger.finishBatch()
    }

    private func verifyPickerFocus(
        _ desktop: Desktop,
        window: HostedManagementWindow,
        fixture: HostedManagementFixture
    ) {
        desktop.onPick = { source in
            let initialFocusCalls = fixture.activationCount
            let child = self.child(of: window)
            let end = try source.beginFocus(child)
            XCTAssertEqual(fixture.activationCount, initialFocusCalls + 1)
            XCTAssertTrue(fixture.controller.ownedWindowRegistry.contains(window: child))
            XCTAssertEqual(window.operations.last, .focus)
            end(false)
            XCTAssertFalse(fixture.controller.ownedWindowRegistry.contains(window: child))
        }
    }

    private func makeMenuHost(root: URL, resourceDirectory: URL, manager: WorkspaceBarManager) -> ShellWidgetHost {
        let host = ShellWidgetHost(
            configDirectory: root.deletingLastPathComponent(),
            resources: ShellResources(motion: MotionPolicy(animationsEnabled: false)),
            resourceStore: ShellResourceStore(directory: resourceDirectory),
            desktopPresentations: manager.shellDesktopPresentations, permissions: manager.shellPermissions,
            world: { ShellWorldData() }, vars: { [:] }, bars: { [:] },
            onLayoutChange: {}, onCommand: { _, _ in }, onMenu: { _ in },
            onPreview: { _ in }, onDrag: { _ in }, onPopoutChange: {}, onTitleDemandChange: { _ in }
        )
        host.config.directories = [root]
        host.desktopPrompts = manager.shellPermissionPrompts
        return host
    }

    private func configureWithoutHost(_ controller: WMController) -> WorkspaceBarManager {
        let manager = controller.workspaceBarManager
        let settings = controller.settings
        settings.workspaceBar.enabled = false
        settings.island.enabled = false
        manager.setup(controller: controller, settings: settings)
        manager.prepareShell(for: [], settings: settings)
        XCTAssertNil(manager.shellHost)
        return manager
    }

    private func makeDesktop(in root: URL) throws -> Desktop {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("selection.txt")
        try Self.clipboardText.write(to: file, atomically: true, encoding: .utf8)
        return Desktop(file: file)
    }

    private func install(_ desktop: Desktop, on manager: WorkspaceBarManager, settings: SettingsStore) -> Dialogs {
        manager.shellDesktopPresentations.platform = desktop.platform
        let dialogs = Dialogs()
        manager.shellPermissionPrompts = ShellPermissionPrompts(
            settings: settings.shellPermissions, runtimePermissions: manager.shellPermissions
        ) { [weak dialogs] request, answer in
            dialogs?.shown.append(request)
            dialogs?.answer = answer
            return {}
        }
        return dialogs
    }

    private func writeScript(in folder: URL, name: String, isApp: Bool = false, commands: Commands) throws {
        try writePackageMetadata(in: folder, name: name, isApp: isApp)
        let actions = """
        local status = "\(Self.ready)"
        local selected
        \(commands.functions(clipboardText: Self.clipboardText))
        local function action(key, handle)
            return ui.text { key = key, text = key, w = 160, h = 26, onClick = handle }
        end
        local function view()
            return ui.column {
                action("copy", clipboard(function(result)
                    status = if result.ok then "copied" else result.error
                end)),
                action("pick", function()
                    assert(omniwm.pick({files = true}, function(result)
                        if result.ok then selected = result.items[1] end
                        status = if result.ok then "picked" else result.error
                    end))
                end),
                action("share", function()
                    assert(omniwm.share({selected}, "share", function(result)
                        status = if result.ok then "shared" else result.error
                    end))
                end),
                action("link", function()
                    assert(omniwm.open("\(Self.link)", function(result)
                        status = if result.ok then "opened" else result.error
                    end))
                end),
                action("reset", function() status = "\(Self.ready)" end),
                \(commands.controls)
                ui.text { key = "status", text = status },
            }
        end
        """
        let entry = isApp ? "\nreturn { views = { window = view } }" : "\nfunction render() return ui.row{} end\npopout = view"
        try (actions + entry).write(to: folder.appendingPathComponent("init.luau"), atomically: true, encoding: .utf8)
    }

    private func writePackageMetadata(in folder: URL, name: String, isApp: Bool) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kind = isApp ? "app" : "widget"
        let origin = ShellStyleInstaller.Origin(repository: 1, kind: kind, path: name)
        let receipt = ShellStyleInstaller.Receipt(
            source: "catalog:fixture/\(name)", version: "1.0.0", files: [:],
            catalog: "fixture/\(name)", kind: kind, origin: origin
        )
        try JSONEncoder().encode(receipt).write(to: folder.appendingPathComponent(ShellStyleInstaller.receiptName))
        if isApp {
            try """
            return {
                title = "Desktop fixture", icon = "app", views = { "window" },
                capabilities = { files = true, clipboard = true },
                window = { width = 320, height = 300, minWidth = 200, minHeight = 200 },
            }
            """.write(to: folder.appendingPathComponent("component.manifest.luau"), atomically: true, encoding: .utf8)
        }
    }

    private func child(of panel: NSWindow) -> NSWindow {
        let child = NSPanel(contentRect: panel.frame, styleMask: [.titled], backing: .buffered, defer: false)
        child.isReleasedWhenClosed = false
        return child
    }

    private func key(in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "a",
            charactersIgnoringModifiers: "a", isARepeat: false, keyCode: UInt16(kVK_ANSI_A)
        ))
    }
}
