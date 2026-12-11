// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import Synchronization
import XCTest

@MainActor
final class StatusItemSessionTests: XCTestCase {
    private final class Record {
        var accesses: [Bool] = []
        var resolves = 0
        var presses: [(MenuBarItemKey, CGMouseButton)] = []
        var watches: [MenuBarMenuWatch] = []
        var watched: [pid_t] = []
        var bounded = 0
        var ended = 0
        var reports: [String] = []
        var finished = 0
        var menus: [HiddenBarMenuPage] = []
        var menuCloses = 0
        var menuPresses = 0
        var select: (@MainActor (String) -> Void)?
        var closed: (@MainActor () -> Void)?
    }

    private final class Seen {
        var opens = 0
        var ended = false
    }

    private final class Gate {
        var press: CheckedContinuation<Void, Never>?

        func open() {
            press?.resume()
            press = nil
        }
    }

    private struct Case {
        let hidden: Bool
        let covered: Bool
        let button: CGMouseButton
        let firstItems: [ResolvedMenuBarItem]
        let pressResults: [Bool]
        let accesses: [Bool]
        let resolves: Int
        let presses: Int
    }

    private static let bundle = "com.example.app"
    private static let pid: pid_t = 42
    private static let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private static let target = StatusItemTarget(bundleID: bundle, ordinal: 1, identifier: nil)
    private static let items = menuItems(pid: pid)
    private static let page = HiddenBarMenuPage(title: nil, rows: [], backID: nil)

    private static func menuItems(pid: pid_t) -> [ResolvedMenuBarItem] {
        (0 ..< 2).map { ordinal in
            ResolvedMenuBarItem(
                key: MenuBarItemKey(bundleID: bundle, ordinal: ordinal),
                pid: pid,
                bounds: CGRect(x: display.maxX - 120 + CGFloat(ordinal) * 40, y: display.minY, width: 40, height: 24)
            )
        }
    }

    private func session(
        _ record: Record,
        hidden: Bool = false,
        covered: Bool = true,
        items: @escaping (Int) -> [ResolvedMenuBarItem]? = { _ in StatusItemSessionTests.items },
        pressResults: [Bool] = [true],
        arms: Bool = true,
        onArm: @escaping (MenuBarMenuWatch) -> Void = { _ in },
        menu: StatusItemMenuReader.Opened = (.noMenu, nil),
        selections: [StatusItemMenuReader.Selected] = [],
        workspace: NotificationCenter = NotificationCenter(),
        stallingFirstPress gate: Gate? = nil,
        stallingSelection selectGate: Gate? = nil,
        pressed: AsyncStream<Void>.Continuation? = nil
    ) -> StatusItemSession {
        var selections = selections
        let backend = StatusItemBackend(
            resolve: { candidates in
                XCTAssertEqual(candidates.map(\.bundleID), [Self.bundle])
                record.resolves += 1
                return items(record.resolves)
            },
            press: { item, button in
                record.presses.append((item.key, button))
                let count = record.presses.count
                pressed?.yield()
                if count == 1, let gate { await withCheckedContinuation { gate.press = $0 } }
                return pressResults[min(count, pressResults.count) - 1]
            },
            watch: { pid, watch in
                record.watched.append(pid)
                record.watches.append(watch)
                if arms { onArm(watch) }
                return arms
            },
            bound: { _ in record.bounded += 1 },
            end: {
                record.ended += 1
                $0.end()
            },
            openMenu: { _, _ in menu },
            selectMenu: { _ in
                if let selectGate {
                    await withCheckedContinuation {
                        selectGate.press = $0
                        pressed?.yield()
                    }
                }
                guard !Task.isCancelled else { return (.ignored, nil) }
                record.menuPresses += 1
                return selections.isEmpty ? (.ignored, nil) : selections.removeFirst()
            },
            closeMenu: {}
        )
        return StatusItemSession(
            backend: backend,
            setMenuAccess: {
                record.accesses.append($0)
                return true
            },
            menuBarHidden: { hidden },
            covers: { _ in covered },
            displays: { [Self.display] },
            notifications: workspace
        )
    }

    private func request(
        button: CGMouseButton = .left,
        mode: StatusItemClickMode = .native,
        target: StatusItemTarget = StatusItemSessionTests.target,
        pid: pid_t = StatusItemSessionTests.pid,
        placement: StatusItemPopoverAnchor.Placement? = nil
    ) -> StatusItemSession.Request {
        StatusItemSession.Request(
            target: target, candidates: [MenuBarAppCandidate(bundleID: Self.bundle, pid: pid)],
            display: Self.display, button: button, mode: mode, placement: placement
        )
    }

    private func menu(_ record: Record, changed: AsyncStream<Void>.Continuation? = nil) -> StatusItemSession.Menu {
        StatusItemSession.Menu(
            show: { page, select, closed in
                record.menus.append(page)
                record.select = select
                record.closed = closed
                changed?.yield()
                return true
            },
            update: {
                record.menus.append($0)
                changed?.yield()
            },
            close: {
                record.menuCloses += 1
                record.closed?()
            }
        )
    }

    private func finish(
        _ click: Task<Void, Never>,
        _ record: Record,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let (changes, changed) = boundedChanges()
        let finished = record.finished + 1
        Task {
            await click.value
            record.finished += 1
            changed.yield()
        }
        await changes.wait("the click finishes", file: file, line: line) { record.finished >= finished }
    }

    private func follow(_ watch: MenuBarMenuWatch) -> (Seen, AsyncStream<Void>) {
        let seen = Seen()
        let (changes, changed) = boundedChanges()
        Task {
            for await _ in watch.opened {
                seen.opens += 1
                changed.yield()
            }
            seen.ended = true
            changed.yield()
        }
        return (seen, changes)
    }

    private static func closeMenu(_ watch: MenuBarMenuWatch) {
        watch.menuOpened()
        watch.menuClosed()
    }

    func testAVisibleMenuBarPressesTheItemWithTheClickedButtonAndWaitsForNothing() async {
        for button in [CGMouseButton.left, .right] {
            let record = Record()
            await finish(session(record).open(request(button: button), menu: nil) { record.reports.append($0) }, record)
            XCTAssertEqual(record.presses.map(\.0), [Self.items[1].key])
            XCTAssertEqual(record.presses.map(\.1), [button])
            XCTAssertEqual(record.resolves, 1)
            XCTAssertEqual(record.accesses, [])
            XCTAssertEqual(record.watched, [])
            XCTAssertEqual(record.reports, [])
        }
    }

    func testAMenuBarOurBarHidesIsShownOnlyForAPressThatNeedsIt() async {
        let cases: [String: Case] = [
            "pressed under our bar": Case(
                hidden: true, covered: true, button: .left, firstItems: Self.items, pressResults: [true],
                accesses: [], resolves: 1, presses: 1
            ),
            "press refused while hidden": Case(
                hidden: true, covered: true, button: .left, firstItems: Self.items, pressResults: [false, true],
                accesses: [true, false], resolves: 2, presses: 2
            ),
            "not under our bar": Case(
                hidden: true, covered: false, button: .left, firstItems: Self.items, pressResults: [true],
                accesses: [true, false], resolves: 2, presses: 1
            ),
            "no items while hidden": Case(
                hidden: true, covered: true, button: .left, firstItems: [], pressResults: [true],
                accesses: [true, false], resolves: 2, presses: 1
            ),
            "right click": Case(
                hidden: true, covered: true, button: .right, firstItems: Self.items, pressResults: [true],
                accesses: [true, false], resolves: 1, presses: 1
            )
        ]
        for (name, testCase) in cases {
            let record = Record()
            let session = session(
                record,
                hidden: testCase.hidden,
                covered: testCase.covered,
                items: { $0 == 1 ? testCase.firstItems : Self.items },
                pressResults: testCase.pressResults,
                onArm: Self.closeMenu
            )
            await finish(
                session.open(request(button: testCase.button), menu: nil) { record.reports.append($0) },
                record
            )
            XCTAssertEqual(record.accesses, testCase.accesses, name)
            XCTAssertEqual(record.resolves, testCase.resolves, name)
            XCTAssertEqual(record.presses.count, testCase.presses, name)
            XCTAssertEqual(record.presses.last?.1, testCase.button, name)
            XCTAssertEqual(record.watched, testCase.accesses.isEmpty ? [] : [Self.pid], name)
            XCTAssertEqual(record.bounded, testCase.accesses.isEmpty ? 0 : 1, name)
            XCTAssertEqual(record.reports, [], name)
        }
    }

    func testTheShownMenuBarStaysUntilTheMenuItOpenedCloses() async {
        let record = Record()
        let (pressed, press) = boundedChanges()
        let task = session(record, hidden: true, pressed: press)
            .open(request(button: .right), menu: nil) { record.reports.append($0) }
        await pressed.wait("the item is pressed") { !record.presses.isEmpty }
        let watch = record.watches[0]
        watch.menuOpened()
        XCTAssertEqual(record.accesses, [true])
        watch.menuClosed()
        await finish(task, record)
        XCTAssertEqual(record.accesses, [true, false])
        XCTAssertEqual(record.ended, 1)
        XCTAssertEqual(record.reports, [])
    }

    func testAPanelKeepsTheMenuBarShownUntilItsWindowCloses() async {
        let record = Record()
        let (pressed, press) = boundedChanges()
        let task = session(record, hidden: true, pressed: press)
            .open(request(button: .right), menu: nil) { record.reports.append($0) }
        await pressed.wait("the item is pressed") { !record.presses.isEmpty }
        let watch = record.watches[0]
        watch.windowCreated(AXUIElementCreateApplication(Self.pid)) {}
        XCTAssertEqual(record.accesses, [true])
        watch.windowDestroyed()
        await finish(task, record)
        XCTAssertEqual(record.accesses, [true, false])
    }

    func testAPopupIsWatchedOnlyUntilItOpensWhenNothingIsHeld() async {
        let record = Record()
        let placement = StatusItemPopoverAnchor.Placement(
            windowServerAnchor: CGRect(x: 600, y: 4, width: 32, height: 28),
            visibleFrame: Self.display,
            edge: .below
        )
        let session = session(record, onArm: { $0.menuOpened() })
        await finish(session.open(request(placement: placement), menu: nil) { record.reports.append($0) }, record)
        XCTAssertEqual(record.watched, [Self.pid])
        XCTAssertEqual(record.accesses, [])
        XCTAssertEqual(record.ended, 1)
        XCTAssertEqual(record.reports, [])
    }

    func testAShownMenuBarIsNeverPressedWithoutAWatch() async {
        let record = Record()
        await finish(session(record, hidden: true, arms: false).open(request(button: .right), menu: nil) {
            record.reports.append($0)
        }, record)
        XCTAssertEqual(record.watched, [Self.pid])
        XCTAssertEqual(record.presses.count, 0)
        XCTAssertEqual(record.reports, ["menu_watch_unavailable"])
        XCTAssertEqual(record.accesses, [true, false])
    }

    func testOnlyTheExactItemIsPressedAndFailuresAreReported() async {
        let duplicate = Self.items.map {
            ResolvedMenuBarItem(
                key: $0.key, pid: $0.pid, bounds: $0.bounds,
                semanticIdentity: .init(identifier: "same", title: nil, accessibilityDescription: nil, help: nil)
            )
        }
        let cases: [(String, StatusItemTarget, (Int) -> [ResolvedMenuBarItem]?, [Bool], [String], Int)] = [
            ("no items", Self.target, { _ in nil }, [true], ["item_not_found"], 0),
            ("ordinal past the items", Self.target, { _ in [Self.items[0]] }, [true], ["item_not_found"], 0),
            (
                "ambiguous identifier",
                StatusItemTarget(bundleID: Self.bundle, ordinal: 0, identifier: "same"),
                { _ in duplicate }, [true], ["item_not_found"], 0
            ),
            ("refused press", Self.target, { _ in Self.items }, [false], ["press_failed"], 1)
        ]
        for (name, target, items, pressResults, reports, presses) in cases {
            let record = Record()
            await finish(
                session(record, items: items, pressResults: pressResults)
                    .open(request(target: target), menu: nil) { record.reports.append($0) },
                record
            )
            XCTAssertEqual(record.reports, reports, name)
            XCTAssertEqual(record.presses.count, presses, name)
            XCTAssertEqual(record.accesses, [], name)
        }
    }

    func testANewClickTakesOverAndReleasesTheFirstClicksMenuBar() async {
        let record = Record()
        let (pressed, press) = boundedChanges()
        let session = session(record, hidden: true, pressed: press)
        let first = session.open(request(button: .right), menu: nil) { record.reports.append($0) }
        await pressed.wait("the first click presses") { record.presses.count == 1 }
        record.watches[0].menuOpened()
        let second = session.open(request(button: .right), menu: nil) { record.reports.append($0) }
        XCTAssertEqual(record.accesses, [true, false])
        await finish(first, record)
        await pressed.wait("the second click presses") { record.presses.count == 2 }
        XCTAssertEqual(record.accesses, [true, false, true])
        Self.closeMenu(record.watches[1])
        await finish(second, record)
        XCTAssertEqual(record.accesses, [true, false, true, false])
        XCTAssertEqual(record.reports, [])
    }

    func testQuittingTheAppReleasesTheShownMenuBar() async {
        let record = Record()
        let workspace = NotificationCenter()
        let app = NSRunningApplication.current
        let (pressed, press) = boundedChanges()
        let task = session(
            record,
            hidden: true,
            items: { _ in Self.menuItems(pid: app.processIdentifier) },
            workspace: workspace,
            pressed: press
        ).open(request(button: .right, pid: app.processIdentifier), menu: nil) { record.reports.append($0) }
        await pressed.wait("the item is pressed") { !record.presses.isEmpty }
        record.watches[0].menuOpened()
        workspace.post(name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        workspace.post(
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            userInfo: [NSWorkspace.applicationUserInfoKey: app]
        )
        await finish(task, record)
        XCTAssertEqual(record.accesses, [true, false])
        XCTAssertEqual(record.ended, 1)
        XCTAssertEqual(record.reports, [])
    }

    func testCancellingReleasesTheShownMenuBarAtOnce() async {
        let record = Record()
        let (pressed, press) = boundedChanges()
        let session = session(record, hidden: true, pressed: press)
        let task = session.open(request(button: .right), menu: nil) { record.reports.append($0) }
        await pressed.wait("the item is pressed") { !record.presses.isEmpty }
        record.watches[0].menuOpened()
        session.cancel()
        XCTAssertEqual(record.accesses, [true, false])
        await finish(task, record)
        XCTAssertEqual(record.reports, [])
        XCTAssertFalse(session.isActive)
    }

    func testAClickCancelledBeforeItStartsNeverShowsTheMenuBar() async {
        let record = Record()
        let session = session(record, hidden: true, onArm: Self.closeMenu)
        let task = session.open(request(button: .right), menu: nil) { record.reports.append($0) }
        session.cancel()
        await finish(task, record)
        XCTAssertEqual(record.accesses, [])
        XCTAssertEqual(record.presses.count, 0)
        XCTAssertEqual(record.reports, [])
    }

    func testACancelledPressThatReturnsLateLeavesTheNextClickAlone() async {
        let record = Record()
        let gate = Gate()
        defer { gate.open() }
        let (pressed, press) = boundedChanges()
        let session = session(
            record,
            hidden: true,
            pressResults: [false, true],
            stallingFirstPress: gate,
            pressed: press
        )
        let first = session.open(request(button: .right), menu: nil) { record.reports.append($0) }
        await pressed.wait("the first press starts") { record.presses.count == 1 }
        session.cancel()
        let second = session.open(request(button: .right), menu: nil) { record.reports.append($0) }
        await pressed.wait("the second click presses") { record.presses.count == 2 }
        let watch = record.watches[1]
        watch.menuOpened()
        gate.open()
        await finish(first, record)
        XCTAssertTrue(session.isActive)
        XCTAssertEqual(record.ended, 1)
        XCTAssertEqual(record.accesses, [true, false, true])
        watch.menuClosed()
        await finish(second, record)
        XCTAssertEqual(record.ended, 2)
        XCTAssertEqual(record.accesses, [true, false, true, false])
        XCTAssertEqual(record.reports, [])
    }

    func testAThemedMenuShowsTheItemsMenuWithoutPressingIt() async {
        let record = Record()
        let next = HiddenBarMenuPage(title: "More", rows: [], backID: "back")
        let session = session(
            record,
            menu: (.menu, Self.page),
            selections: [(.updated, next), (.performed, nil)]
        )
        let (changes, changed) = boundedChanges()
        let task = session.open(request(mode: .auto), menu: menu(record, changed: changed)) {
            record.reports.append($0)
        }
        await changes.wait("the themed menu is shown") { !record.menus.isEmpty }
        record.select?("first")
        await changes.wait("the submenu replaces the page") { record.menus.count == 2 }
        record.select?("second")
        await finish(task, record)
        XCTAssertEqual(record.menus, [Self.page, next])
        XCTAssertEqual(record.menuCloses, 1)
        XCTAssertEqual(record.presses.count, 0)
        XCTAssertEqual(record.reports, [])
    }

    func testClosingTheMenuDropsASelectionStillWaitingOnTheWorker() async {
        let record = Record()
        let gate = Gate()
        defer { gate.open() }
        let (changes, changed) = boundedChanges()
        let session = session(
            record, menu: (.menu, Self.page), selections: [(.performed, nil)], stallingSelection: gate,
            pressed: changed
        )
        let task = session.open(request(mode: .auto), menu: menu(record, changed: changed)) {
            record.reports.append($0)
        }
        await changes.wait("the themed menu is shown") { !record.menus.isEmpty }
        record.select?("first")
        await changes.wait("the selection waits on the worker") { gate.press != nil }
        record.closed?()
        gate.open()
        await finish(task, record)
        XCTAssertEqual(record.menuPresses, 0)
        XCTAssertEqual(record.presses.count, 0)
        XCTAssertEqual(record.reports, [])
    }

    func testAnItemWithoutAMenuIsPressedOnlyInAutomaticMode() async {
        for mode in [StatusItemClickMode.auto, .menu] {
            let record = Record()
            await finish(
                session(record).open(request(mode: mode), menu: menu(record)) { record.reports.append($0) },
                record
            )
            XCTAssertEqual(record.menus, [], "\(mode)")
            XCTAssertEqual(record.presses.count, mode == .auto ? 1 : 0, "\(mode)")
            XCTAssertEqual(record.reports, mode == .auto ? [] : ["no_menu"], "\(mode)")
        }
    }

    func testAClickFromASurfaceThatWentAwayPressesNothing() async {
        let record = Record()
        var request = request()
        var current = true
        request.isSourceCurrent = { current }
        let session = session(record, items: { _ in
            current = false
            return Self.items
        })
        await finish(session.open(request, menu: nil) { record.reports.append($0) }, record)
        XCTAssertEqual(record.resolves, 1)
        XCTAssertEqual(record.presses.count, 0)
        XCTAssertEqual(record.reports, [])
    }

    func testAMenuWatchFollowsTheMenuTreeItOpenedAndIgnoresLaterWindows() async {
        let watch = MenuBarMenuWatch(onWindow: { _ in XCTFail("a window opened from a menu is not the popup") })
        let (seen, changes) = follow(watch)
        watch.menuClosed()
        watch.menuOpened()
        watch.menuOpened()
        watch.windowCreated(AXUIElementCreateApplication(Self.pid)) {
            XCTFail("a window opened from a menu is not the watched popup")
        }
        watch.menuClosed()
        watch.windowDestroyed()
        await changes.wait("the menu opening is reported") { seen.opens == 1 }
        XCTAssertFalse(seen.ended)
        watch.menuClosed()
        await changes.wait("the watch ends with its menu") { seen.ended }
        XCTAssertEqual(seen.opens, 1)
    }

    func testAWindowWatchMovesAndFollowsOnlyItsFirstWindow() async {
        let moves = Mutex<[CFHashCode]>([])
        let watch = MenuBarMenuWatch(onWindow: { window in
            let hash = CFHash(window)
            moves.withLock { $0.append(hash) }
        })
        let (seen, changes) = follow(watch)
        var registrations = 0
        let windows = [AXUIElementCreateApplication(Self.pid), AXUIElementCreateApplication(Self.pid + 1)]
        for window in windows {
            watch.windowCreated(window) { registrations += 1 }
        }
        watch.menuOpened()
        watch.menuClosed()
        XCTAssertEqual(registrations, 1)
        XCTAssertEqual(moves.withLock { $0 }, [CFHash(windows[0])])
        await changes.wait("the window opening is reported") { seen.opens == 1 }
        XCTAssertFalse(seen.ended)
        watch.windowDestroyed()
        await changes.wait("the watch ends with its window") { seen.ended }
        XCTAssertEqual(seen.opens, 1)
    }

    func testStoppingTheServiceEndsAWatchItsWorkerArmed() async {
        final class Outcome {
            var watch: MenuBarMenuWatch?
            var returned: Bool?
        }
        let service = MenuBarItemService()
        let outcome = Outcome()
        let (changes, changed) = boundedChanges()
        let (armed, arming) = AsyncStream.makeStream(of: MenuBarMenuWatch.self)
        Task {
            for await watch in armed {
                outcome.watch = watch
                service.stop()
                changed.yield()
                return
            }
        }
        service.start()
        let watch = MenuBarMenuWatch()
        Task {
            outcome.returned = await service.watchMenus(of: ProcessInfo.processInfo.processIdentifier, watch: watch) {
                watch, _ in
                arming.yield(watch)
                return true
            }
            changed.yield()
        }
        await changes.wait("the watch is armed and the service stopped") { outcome.returned != nil }
        XCTAssertEqual(outcome.returned, false)
        XCTAssertTrue(outcome.watch === watch)
        let (seen, ended) = follow(watch)
        await ended.wait("the stopping worker ends the watch") { seen.ended }
        XCTAssertEqual(seen.opens, 0)
    }

    func testTheBarOpensStatusItemsOnlyForAMouseClick() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("StatusItemSessionTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
        let controller = WMController(settings: settings)
        let manager = controller.workspaceBarManager
        manager.setup(controller: controller, settings: settings)
        defer { manager.cleanup() }
        let command = "status-item activate com.omniwm.tests.\(UUID().uuidString)#0 native 1"
        let record = Record()
        var origin = ShellCommandOrigin(monitor: Monitor.ID(displayId: CGMainDisplayID()))
        origin.command = command
        origin.report = { record.reports.append($0) }
        let request = try XCTUnwrap(ShellRequest(command))
        manager.performShellRequest(request, origin: origin)
        XCTAssertEqual(record.reports, ["\"\(command)\" failed: requires_click"])
        XCTAssertNil(manager.statusItemBridge)

        origin.event.mouseClick = true
        manager.performShellRequest(request, origin: origin)
        XCTAssertEqual(record.reports.last, "\"\(command)\" failed: app_not_found")
        XCTAssertNil(manager.statusItemBridge)
    }
}
