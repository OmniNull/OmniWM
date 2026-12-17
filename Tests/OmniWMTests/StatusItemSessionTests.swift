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
        var accessDisplays: [CGDirectDisplayID] = []
        var preferenceReads = 0
        var resolves = 0
        var settledResolves: [Bool] = []
        var presses: [(MenuBarItemKey, CGMouseButton)] = []
        var pressedFrames: [CGRect] = []
        var settledPresses: [Bool] = []
        var watches: [MenuBarMenuWatch] = []
        var watched: [pid_t] = []
        var bounded = 0
        var ended = 0
        var reports: [String] = []
        var finished = 0
        var menus: [HiddenBarMenuPage] = []
        var menuCloses = 0
        var menuPresses = 0
        var chosen: [String] = []
        var reveals: [pid_t] = []
        var conceals: [String] = []
        var moves: [UInt32] = []
        var subscribed: [[UInt32]] = []
        var unsubscribed: [[UInt32]] = []
        var observer: (@MainActor (CGSWindowEvent, UInt64) -> Void)?
        let clock = IntakeClock()
        var select: (@MainActor (String) -> Void)?
        var closed: (@MainActor () -> Void)?

        @MainActor
        func deliver(_ event: CGSWindowEvent) {
            observer?(event, clock.stamp())
        }
    }

    private final class IntakeClock: Sendable {
        private let stamped = Atomic<UInt64>(0)

        var now: UInt64 {
            stamped.load(ordering: .acquiring)
        }

        func stamp() -> UInt64 {
            stamped.add(1, ordering: .acquiringAndReleasing).newValue
        }
    }

    private final class PopupOpen: Sendable {
        private let open = Atomic(true)

        var isOpen: Bool {
            open.load(ordering: .acquiring)
        }

        func close() {
            open.store(false, ordering: .releasing)
        }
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
    private static let screenID = CGDirectDisplayID(1)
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
        autoHides: Bool = false,
        displays: [CGRect] = [StatusItemSessionTests.display],
        covered: Bool = true,
        allowsAccess: Bool = true,
        items: @escaping (Int) -> [ResolvedMenuBarItem]? = { _ in StatusItemSessionTests.items },
        pressResults: [Bool] = [true],
        arms: Bool = true,
        onArm: @escaping (MenuBarMenuWatch) -> Void = { _ in },
        menu: @escaping (Int) -> StatusItemMenuReader.Opened = { _ in .init(result: .noMenu, page: nil) },
        selections: [StatusItemMenuReader.Selected] = [],
        workspace: NotificationCenter = NotificationCenter(),
        stallingFirstPress gate: Gate? = nil,
        fallingBack fallbackGate: Gate? = nil,
        stallingSelection selectGate: Gate? = nil,
        reveals: Bool = true,
        windows: [pid_t: [UInt32: Bool]]? = nil,
        infos: [UInt32: WindowServerInfo] = [:],
        subscribes: Bool = true,
        stallingMove moveGate: Gate? = nil,
        popupOpen: PopupOpen = PopupOpen(),
        pressed: AsyncStream<Void>.Continuation? = nil
    ) -> StatusItemSession {
        var selections = selections
        var reads = 0
        let backend = StatusItemBackend(
            resolve: { candidates, settles in
                XCTAssertEqual(candidates.map(\.bundleID), [Self.bundle])
                record.resolves += 1
                record.settledResolves.append(settles)
                return items(record.resolves)
            },
            press: { item, button, settles, dispatched in
                record.presses.append((item.key, button))
                record.pressedFrames.append(item.bounds)
                record.settledPresses.append(settles)
                dispatched?.send()
                let count = record.presses.count
                pressed?.yield()
                if count == 1, let gate { await withCheckedContinuation { gate.press = $0 } }
                if count == 1, let fallbackGate {
                    dispatched?.send()
                    pressed?.yield()
                    await withCheckedContinuation { fallbackGate.press = $0 }
                }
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
            openMenu: { _, _ in
                reads += 1
                return menu(reads)
            },
            selectMenu: { id in
                record.chosen.append(id)
                if record.chosen.count == 1, let selectGate {
                    await withCheckedContinuation {
                        selectGate.press = $0
                        pressed?.yield()
                    }
                }
                guard !Task.isCancelled else { return (.ignored, nil) }
                record.menuPresses += 1
                return selections.isEmpty ? (.ignored, nil) : selections.removeFirst()
            },
            closeMenu: {},
            reveal: { _, pid in
                record.reveals.append(pid)
                return reveals
            },
            conceal: { record.conceals.append($0) },
            windows: windows.map { windows in
                StatusItemWindows(
                    windows: { windows[$0] ?? [:] },
                    info: { infos[$0] },
                    subscribe: {
                        record.subscribed.append($0)
                        return subscribes
                    },
                    unsubscribe: { record.unsubscribed.append($0) },
                    observe: { observer in
                        record.observer = observer
                        return { record.observer = nil }
                    },
                    move: { move in
                        if let moveGate {
                            await withCheckedContinuation {
                                moveGate.press = $0
                                pressed?.yield()
                            }
                        }
                        if move.token.isCurrent { record.moves.append(move.window) }
                        pressed?.yield()
                    },
                    sequence: { [clock = record.clock] in clock.now },
                    shown: { _, _ in popupOpen.isOpen }
                )
            }
        )
        return StatusItemSession(
            backend: backend,
            access: .init(
                hiddenByBar: { hidden },
                autoHides: {
                    record.preferenceReads += 1
                    return autoHides
                },
                reveal: { display in
                    record.accessDisplays.append(display)
                    record.accesses.append(true)
                    return allowsAccess
                },
                release: { record.accesses.append(false) }
            ),
            covers: { _ in covered },
            displays: { displays },
            notifications: workspace
        )
    }

    private func request(
        button: CGMouseButton = .left,
        mode: StatusItemClickMode = .native,
        target: StatusItemTarget = StatusItemSessionTests.target,
        pid: pid_t = StatusItemSessionTests.pid,
        placement: StatusItemPopoverAnchor.Placement? = nil,
        concealed: Bool = false
    ) -> StatusItemSession.Request {
        var request = StatusItemSession.Request(
            target: target, candidates: [MenuBarAppCandidate(bundleID: Self.bundle, pid: pid)],
            displayID: Self.screenID, display: Self.display, button: button, mode: mode, placement: placement
        )
        request.concealed = concealed
        return request
    }

    private static let placement = StatusItemPopoverAnchor.Placement(
        windowServerAnchor: CGRect(x: 600, y: 4, width: 32, height: 28),
        visibleFrame: display,
        edge: .below
    )

    private static let otherDisplay = CGRect(
        x: display.maxX,
        y: display.minY,
        width: display.width,
        height: display.height
    )

    private static let visibleAttribute = (0 ..< UInt32.bitWidth).lazy.map { UInt32(1) << UInt32($0) }
        .first(where: WindowServerInfo.hasVisibleAttribute) ?? 0
    private static let nonActivatingTag = (0 ..< UInt64.bitWidth).lazy.map { UInt64(1) << UInt64($0) }
        .first(where: WindowServerInfo.hasPreventsActivationTag) ?? 0

    private static let pressed = items[1].bounds
    private static let popupSize = CGSize(width: pressed.width * 4, height: pressed.height * 8)
    private static let underItem = CGRect(
        origin: CGPoint(x: pressed.midX - popupSize.width / 2, y: pressed.maxY), size: popupSize
    )
    private static let elsewhere = CGRect(
        origin: CGPoint(x: display.minX, y: display.maxY - popupSize.height),
        size: popupSize
    )
    private static let tooFarBelow = underItem.offsetBy(dx: 0, dy: pressed.height * 2)
    private static let onOtherDisplay = underItem.offsetBy(dx: otherDisplay.minX - display.minX, dy: 0)

    private static func window(
        _ id: UInt32,
        pid: pid_t = StatusItemSessionTests.pid,
        frame: CGRect = StatusItemSessionTests.underItem,
        level: CGWindowLevelKey = .popUpMenuWindow,
        nonActivating: Bool = false,
        visible: Bool = true
    ) -> WindowServerInfo {
        WindowServerInfo(
            id: id, pid: pid, level: CGWindowLevelForKey(level), frame: frame,
            tags: nonActivating ? nonActivatingTag : 0, attributes: visible ? visibleAttribute : 0
        )
    }

    private final class PopupProbe {
        var moves: [StatusItemPopupWatch.Move] = []
        var landed: [UInt32] = []
        var observer: (@MainActor (CGSWindowEvent, UInt64) -> Void)?
        let clock = IntakeClock()

        @MainActor
        func deliver(_ event: CGSWindowEvent, at sequence: UInt64? = nil) {
            observer?(event, sequence ?? clock.stamp())
        }
    }

    private func popupWatch(
        _ probe: PopupProbe,
        menu: MenuBarMenuWatch = MenuBarMenuWatch(),
        windows snapshot: [UInt32: Bool],
        infos: [UInt32: WindowServerInfo],
        gate: Gate? = nil,
        moved: AsyncStream<Void>.Continuation? = nil,
        open: PopupOpen = PopupOpen(),
        tracked: @escaping @MainActor ([UInt32]) -> Bool = { _ in true }
    ) -> StatusItemPopupWatch {
        StatusItemPopupWatch(
            pid: Self.pid, placement: Self.placement, menu: menu,
            windows: StatusItemWindows(
                windows: { _ in snapshot },
                info: { infos[$0] },
                subscribe: tracked,
                unsubscribe: { _ in },
                observe: { observer in
                    probe.observer = observer
                    return { probe.observer = nil }
                },
                move: { move in
                    probe.moves.append(move)
                    if let gate {
                        await withCheckedContinuation {
                            gate.press = $0
                            moved?.yield()
                        }
                    }
                    if move.token.isCurrent { probe.landed.append(move.window) }
                },
                sequence: { [clock = probe.clock] in clock.now },
                shown: { _, _ in open.isOpen }
            )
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

    private static let remoteItems = items.map {
        ResolvedMenuBarItem(
            key: $0.key, pid: $0.pid,
            bounds: $0.bounds.offsetBy(dx: otherDisplay.minX - display.minX, dy: otherDisplay.minY - display.minY)
        )
    }

    func testMenuOpenedDuringAPressPreventsASecondPressOnLateFailure() async {
        let record = Record()
        let gate = Gate()
        defer { gate.open() }
        let (changes, changed) = boundedChanges()
        let session = session(
            record, hidden: true, covered: true, pressResults: [false, true],
            stallingFirstPress: gate, pressed: changed
        )
        let task = session.open(request(placement: Self.placement), menu: nil) { record.reports.append($0) }
        await changes.wait("press is waiting for the application's reply") { gate.press != nil }
        let watch = record.watches.first
        XCTAssertNotNil(watch)
        watch?.menuOpened()
        watch?.menuClosed()
        gate.open()
        await finish(task, record)
        XCTAssertEqual(record.pressedFrames, [Self.pressed])
        XCTAssertEqual(record.settledResolves, [false])
        XCTAssertTrue(record.accesses.isEmpty)
        XCTAssertTrue(record.reports.isEmpty)
    }

    func testLocalNativeClickNeverRequestsSystemVisibilityOrAnOverride() async {
        for items in [Self.items, Self.remoteItems + Self.items] {
            let record = Record()
            let session = session(
                record, autoHides: true, displays: [Self.display, Self.otherDisplay],
                covered: false, items: { _ in items }
            )
            await finish(session.open(request(), menu: nil) { record.reports.append($0) }, record)
            XCTAssertEqual(record.pressedFrames, [Self.items[Self.target.ordinal].bounds])
            XCTAssertEqual(record.settledResolves, [false])
            XCTAssertEqual(record.preferenceReads, 0)
            XCTAssertTrue(record.accesses.isEmpty)
            XCTAssertTrue(record.reports.isEmpty)
        }
    }

    func testRevealOnlyPressesTheClickedDisplaysCopy() async {
        for appears in [false, true] {
            let record = Record()
            let session = session(
                record, autoHides: true, displays: [Self.display, Self.otherDisplay], covered: false,
                items: { read in appears && read > 1 ? Self.items : Self.remoteItems },
                onArm: Self.closeMenu
            )
            await finish(session.open(request(), menu: nil) { record.reports.append($0) }, record)
            XCTAssertEqual(record.pressedFrames, appears ? [Self.items[Self.target.ordinal].bounds] : [])
            XCTAssertEqual(record.settledResolves, [false, true])
            XCTAssertEqual(record.accessDisplays, [Self.screenID])
            XCTAssertEqual(record.accesses, [true, false])
            XCTAssertEqual(record.reports, appears ? [] : ["item_not_found"])
        }
    }

    func testMenuOpeningDuringRelookupAlsoPreventsASecondPress() async {
        let record = Record()
        let session = session(
            record, hidden: true,
            items: { read in
                if read > 1, let watch = record.watches.first { Self.closeMenu(watch) }
                return Self.items
            },
            pressResults: [false, true]
        )
        let task = session.open(request(placement: Self.placement), menu: nil) { record.reports.append($0) }
        await finish(task, record)
        XCTAssertEqual(record.pressedFrames, [Self.pressed])
        XCTAssertEqual(record.settledResolves, [false, true])
        XCTAssertEqual(record.accesses, [true, false])
        XCTAssertTrue(record.reports.isEmpty)
    }

    func testAnEarlierMenuCannotConfirmTheNextPress() async {
        let record = Record()
        let session = session(record, pressResults: [false], onArm: Self.closeMenu)
        let task = session.open(request(placement: Self.placement), menu: nil) { record.reports.append($0) }
        await finish(task, record)
        XCTAssertEqual(record.pressedFrames, [Self.pressed])
        XCTAssertEqual(record.reports, ["press_failed"])
    }

    func testNativeIdentifierRequiresOneMatchOnTheRequestedDisplay() {
        let identity = MenuBarItemSemanticIdentity(
            identifier: "unique",
            title: nil,
            accessibilityDescription: nil,
            help: nil
        )
        let target = StatusItemTarget(bundleID: Self.bundle, ordinal: 0, identifier: identity.identifier)
        let items = (Self.remoteItems + Self.items).map {
            ResolvedMenuBarItem(key: $0.key, pid: $0.pid, bounds: $0.bounds, semanticIdentity: identity)
        }
        XCTAssertNil(target.nativeItem(in: items, on: Self.display))
        let oneLocal = Array(items.dropLast())
        XCTAssertEqual(target.nativeItem(in: oneLocal, on: Self.display)?.bounds, Self.items.first?.bounds)
        XCTAssertNil(target.nativeItem(in: oneLocal, on: Self.otherDisplay))
    }

    func testNativePressNeverUsesAnItemOnTheOtherDisplay() async {
        for button in [CGMouseButton.left, .right] {
            let record = Record()
            let session = session(
                record, displays: [Self.display, Self.otherDisplay], items: { _ in Self.remoteItems }
            )
            await finish(session.open(request(button: button), menu: nil) { record.reports.append($0) }, record)
            XCTAssertTrue(record.presses.isEmpty)
            XCTAssertEqual(record.reports, ["item_not_found"])
            XCTAssertTrue(record.accesses.isEmpty)
        }
    }

    func testRefusedPressCannotRetryOnAnotherDisplay() async {
        let record = Record()
        let session = session(
            record, hidden: true, displays: [Self.display, Self.otherDisplay],
            items: { $0 == 1 ? Self.items : Self.remoteItems },
            pressResults: [false, true], onArm: Self.closeMenu
        )
        await finish(session.open(request(), menu: nil) { record.reports.append($0) }, record)
        XCTAssertEqual(record.pressedFrames, [Self.items[Self.target.ordinal].bounds])
        XCTAssertEqual(record.reports, ["item_not_found"])
        XCTAssertEqual(record.accesses, [true, false])
    }

    func testProjectedMenuCanReadASharedItemWithoutAPhysicalPress() async {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let session = session(
            record, displays: [Self.display, Self.otherDisplay],
            items: { _ in Self.remoteItems }, menu: { _ in .init(result: .menu, page: Self.page) }
        )
        let task = session.open(request(mode: .menu), menu: menu(record, changed: changed)) {
            record.reports.append($0)
        }
        await changes.wait("the shared menu appears") { !record.menus.isEmpty }
        record.closed?()
        await finish(task, record)
        XCTAssertEqual(record.menus, [Self.page])
        XCTAssertTrue(record.accesses.isEmpty)
        XCTAssertTrue(record.presses.isEmpty)
        XCTAssertTrue(record.reports.isEmpty)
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
        watch.windowShown { true }
        XCTAssertEqual(record.accesses, [true])
        watch.windowDismissed()
        await finish(task, record)
        XCTAssertEqual(record.accesses, [true, false])
    }

    func testAPopupIsWatchedOnlyUntilItOpensWhenNothingIsHeld() async {
        let record = Record()
        let session = session(record, onArm: { $0.menuOpened() })
        await finish(session.open(request(placement: Self.placement), menu: nil) { record.reports.append($0) }, record)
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
            menu: { _ in .init(result: .menu, page: Self.page) },
            selections: [(.updated, next), (.performed, nil)]
        )
        let (changes, changed) = boundedChanges()
        let task = session.open(request(mode: .menu), menu: menu(record, changed: changed)) {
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
            record, menu: { _ in .init(result: .menu, page: Self.page) }, selections: [(.performed, nil)],
            stallingSelection: gate,
            pressed: changed
        )
        let task = session.open(request(mode: .menu), menu: menu(record, changed: changed)) {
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

    func testAChoiceMadeWhileTheLastOneRunsIsDroppedSoTheMenuKeepsItsPage() async {
        let record = Record()
        let gate = Gate()
        defer { gate.open() }
        let next = HiddenBarMenuPage(title: "More", rows: [], backID: "back")
        let (changes, changed) = boundedChanges()
        let session = session(
            record, menu: { _ in .init(result: .menu, page: Self.page) },
            selections: [(.updated, next), (.performed, nil)],
            stallingSelection: gate,
            pressed: changed
        )
        let task = session.open(request(mode: .menu), menu: menu(record, changed: changed)) {
            record.reports.append($0)
        }
        await changes.wait("the themed menu is shown") { !record.menus.isEmpty }
        record.select?("first")
        await changes.wait("the first choice waits on the worker") { gate.press != nil }
        record.select?("second")
        gate.open()
        await changes.wait("the first choice's page replaces the menu") { record.menus.count == 2 }
        record.select?("third")
        await finish(task, record)
        XCTAssertEqual(record.chosen, ["first", "third"])
        XCTAssertEqual(record.menus, [Self.page, next])
        XCTAssertEqual(record.menuCloses, 1)
        XCTAssertEqual(record.reports, [])
    }

    func testNativeAndRightClickNeverReadAnAccessibleMenu() async {
        for (button, mode) in [(CGMouseButton.left, StatusItemClickMode.native), (.right, .menu)] {
            let record = Record()
            let session = session(record, menu: { _ in
                XCTFail("A native click must skip menu discovery")
                return .init(result: .menu, page: Self.page)
            })
            await finish(
                session.open(request(button: button, mode: mode), menu: menu(record)) { record.reports.append($0) },
                record
            )
            XCTAssertEqual(record.menus, [])
            XCTAssertEqual(record.presses.map(\.0), [Self.items[1].key])
            XCTAssertEqual(record.presses.map(\.1), [button])
            XCTAssertEqual(record.reports, [])
        }
    }

    func testAnOmniWMClickWithoutAPresenterCannotPressTheItem() async {
        let record = Record()
        await finish(session(record).open(request(mode: .menu), menu: nil) { record.reports.append($0) }, record)
        XCTAssertEqual(record.reports, ["menu_unavailable"])
        XCTAssertTrue(record.presses.isEmpty)
        XCTAssertTrue(record.menus.isEmpty)
    }

    func testChangingAccessibilityResultsOnlyChangesTheContentsOfTheOmniWMMenu() async {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let responses: [HiddenBarMenuPage?] = [nil, Self.page, nil]
        let session = session(record, menu: { index in
            let page = responses[index - 1]
            return .init(result: page == nil ? .noMenu : .menu, page: page)
        })
        for (index, page) in responses.enumerated() {
            let click = session.open(request(mode: .menu), menu: menu(record, changed: changed)) {
                record.reports.append($0)
            }
            await changes.wait("the next menu appears") { record.menus.count > index }
            if let page {
                XCTAssertEqual(record.menus.last, page)
            } else {
                XCTAssertEqual(record.menus.last?.rows.map(\.title), ["Unavailable"])
                XCTAssertEqual(record.menus.last?.rows.map(\.enabled), [false])
            }
            record.closed?()
            await finish(click, record)
        }
        XCTAssertEqual(record.resolves, responses.count)
        XCTAssertTrue(record.presses.isEmpty)
        XCTAssertEqual(record.reports, responses.filter { $0 == nil }.map { _ in "no_menu" })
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

    func testAFailedReadWhileHiddenRevealsOnceAndReadsAgain() async {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let session = session(record, hidden: true, menu: { reads in
            reads == 1 ? .init(result: .unavailable, page: nil, failedReading: true) : .init(
                result: .menu,
                page: Self.page
            )
        })
        let task = session.open(request(mode: .menu), menu: menu(record, changed: changed)) {
            record.reports.append($0)
        }
        await changes.wait("the reread menu is shown") { !record.menus.isEmpty }
        XCTAssertEqual(record.accesses, [true])
        XCTAssertEqual(record.resolves, 2)
        record.closed?()
        await finish(task, record)
        XCTAssertEqual(record.accesses, [true, false])
        XCTAssertEqual(record.presses.count, 0)
        XCTAssertEqual(record.reports, [])
    }

    func testMissingChildrenRecoverOnlyUnderAHiddenBarAndOnlyOnce() async {
        for hidden in [false, true] {
            for recovers in [false, true] {
                let record = Record()
                let (changes, changed) = boundedChanges()
                let session = session(record, hidden: hidden, menu: { read in
                    if read > 1, recovers { return .init(result: .menu, page: Self.page) }
                    return .init(result: .missingChildren, page: nil)
                })
                let click = session.open(request(mode: .menu, concealed: true), menu: menu(record, changed: changed)) {
                    record.reports.append($0)
                }
                await changes.wait("menu recovery resolved") { !record.menus.isEmpty }
                let expected = hidden && recovers ? Self.page : HiddenBarMenuPage.unavailable
                XCTAssertEqual(record.menus.last, expected)
                XCTAssertEqual(record.resolves, hidden ? 2 : 1)
                XCTAssertEqual(record.reports, hidden && recovers ? [] : ["no_menu"])
                record.closed?()
                await finish(click, record)
                XCTAssertEqual(record.accesses, hidden ? [true, false] : [])
                XCTAssertEqual(record.conceals, [Self.bundle])
                XCTAssertTrue(record.presses.isEmpty)
            }
        }
    }

    func testMissingChildrenKeepUnavailableWhenAccessIsDeniedOrTheItemDisappears() async {
        for allowsAccess in [false, true] {
            let record = Record()
            let (changes, changed) = boundedChanges()
            let session = session(
                record, hidden: true, allowsAccess: allowsAccess,
                items: { $0 == 1 ? Self.items : nil },
                menu: { _ in .init(result: .missingChildren, page: nil) }
            )
            let click = session.open(request(mode: .menu, concealed: true), menu: menu(record, changed: changed)) {
                record.reports.append($0)
            }
            await changes.wait("unavailable after failed recovery") { !record.menus.isEmpty }
            XCTAssertEqual(record.menus, [.unavailable])
            XCTAssertEqual(record.reports, allowsAccess ? ["item_not_found"] : ["no_menu"])
            XCTAssertEqual(record.accesses, allowsAccess ? [true, false] : [true])
            XCTAssertEqual(record.resolves, allowsAccess ? 2 : 1)
            XCTAssertEqual(record.conceals, [Self.bundle])
            XCTAssertTrue(record.presses.isEmpty)
            record.closed?()
            await finish(click, record)
        }
    }

    func testAnItemExposingNoMenuIsConcealedBeforeShowingUnavailable() async {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let click = session(record, hidden: true).open(
            request(mode: .menu, concealed: true), menu: menu(record, changed: changed)
        ) {
            record.reports.append($0)
        }
        await changes.wait("the unavailable message appears") { !record.menus.isEmpty }
        XCTAssertEqual(record.menus.last?.rows.map(\.title), ["Unavailable"])
        XCTAssertEqual(record.resolves, 1)
        XCTAssertTrue(record.presses.isEmpty)
        XCTAssertEqual(record.accesses, [])
        XCTAssertEqual(record.conceals, [Self.bundle])
        XCTAssertEqual(record.reports, ["no_menu"])
        record.closed?()
        await finish(click, record)
        XCTAssertEqual(record.conceals, [Self.bundle])
    }

    func testAnExplicitMenuNeverFallsBackToTheNativeItem() async {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let session = session(record, hidden: true, menu: { _ in
            .init(result: .unavailable, page: nil, failedReading: true)
        })
        let click = session.open(request(mode: .menu), menu: menu(record, changed: changed)) {
            record.reports.append($0)
        }
        await changes.wait("the unavailable message appears") { !record.menus.isEmpty }
        XCTAssertEqual(record.menus.last?.rows.map(\.title), ["Unavailable"])
        XCTAssertEqual(record.resolves, 2)
        XCTAssertEqual(record.presses.count, 0)
        XCTAssertEqual(record.reports, ["menu_unavailable"])
        XCTAssertEqual(record.accesses, [true, false])
        record.closed?()
        await finish(click, record)
        XCTAssertEqual(record.accesses, [true, false])
    }

    func testAConcealedItemIsRevealedForItsSessionAndConcealedAfter() async {
        let record = Record()
        await finish(session(record).open(request(concealed: true), menu: nil) { record.reports.append($0) }, record)
        XCTAssertEqual(record.reveals, [Self.pid])
        XCTAssertEqual(record.presses.count, 1)
        XCTAssertEqual(record.conceals, [Self.bundle])

        let refused = Record()
        await finish(session(refused, reveals: false).open(request(concealed: true), menu: nil) {
            refused.reports.append($0)
        }, refused)
        XCTAssertEqual(refused.reports, ["item_hidden"])
        XCTAssertEqual(refused.resolves, 0)
        XCTAssertEqual(refused.presses.count, 0)
        XCTAssertEqual(refused.conceals, [])
    }

    func testAPressThatOpensNothingReleasesTheMenuBarAtItsBound() async {
        let record = Record()
        await finish(session(record, hidden: true, onArm: { $0.end() }).open(request(button: .right), menu: nil) {
            record.reports.append($0)
        }, record)
        XCTAssertEqual(record.bounded, 1)
        XCTAssertEqual(record.accesses, [true, false])
        XCTAssertEqual(record.reports, [])
    }

    func testAReusedPanelOrderedInByThePressIsMovedOnce() async {
        let record = Record()
        let (pressed, press) = boundedChanges()
        let session = session(
            record, windows: [Self.pid: [10: false, 11: true]], infos: [10: Self.window(10)], pressed: press
        )
        let task = session.open(request(placement: Self.placement), menu: nil) { record.reports.append($0) }
        await pressed.wait("the item is pressed") { !record.presses.isEmpty }
        record.deliver(.visibilityChanged(windowId: 10, orderedIn: true))
        record.deliver(.visibilityChanged(windowId: 10, orderedIn: true))
        await finish(task, record)
        XCTAssertEqual(record.moves, [10])
        XCTAssertEqual(record.subscribed, [[10]])
        XCTAssertEqual(record.unsubscribed, [[10]])
        XCTAssertNil(record.observer)
        XCTAssertEqual(record.accesses, [])
    }

    func testAPopupDismissalReleasesTheMenuBar() async {
        let record = Record()
        let (pressed, press) = boundedChanges()
        let session = session(
            record, hidden: true, windows: [Self.pid: [10: false]], infos: [10: Self.window(10)], pressed: press
        )
        let task = session.open(request(button: .right, placement: Self.placement), menu: nil) {
            record.reports.append($0)
        }
        await pressed.wait("the item is pressed") { !record.presses.isEmpty }
        record.deliver(.visibilityChanged(windowId: 10, orderedIn: true))
        await pressed.wait("the popup is moved") { record.moves == [10] }
        XCTAssertEqual(record.accesses, [true])
        record.deliver(.visibilityChanged(windowId: 10, orderedIn: false))
        await finish(task, record)
        XCTAssertEqual(record.moves, [10])
        XCTAssertEqual(record.accesses, [true, false])
    }

    func testARetargetDuringTheRevealWatchesTheNewProcessOnly() async {
        let record = Record()
        let (pressed, press) = boundedChanges()
        let other: pid_t = Self.pid + 1
        let session = session(
            record, hidden: true, items: { $0 == 1 ? Self.items : Self.menuItems(pid: other) },
            pressResults: [false, true], windows: [Self.pid: [10: false], other: [20: false]],
            infos: [10: Self.window(10), 20: Self.window(20, pid: other)], pressed: press
        )
        let task = session.open(request(placement: Self.placement), menu: nil) { record.reports.append($0) }
        await pressed.wait("the retargeted item is pressed") { record.presses.count == 2 }
        XCTAssertEqual(record.watched, [Self.pid, other])
        XCTAssertEqual(record.unsubscribed, [[10]])
        record.deliver(.visibilityChanged(windowId: 10, orderedIn: true))
        record.deliver(.visibilityChanged(windowId: 20, orderedIn: true))
        await pressed.wait("the new process's popup is moved") { record.moves == [20] }
        record.deliver(.visibilityChanged(windowId: 20, orderedIn: false))
        await finish(task, record)
        XCTAssertEqual(record.moves, [20])
        XCTAssertEqual(record.accesses, [true, false])
    }

    func testThePopupMoveLandsBeforeTheSessionEndsWhileTheMenuBarShows() async {
        let record = Record()
        let gate = Gate()
        defer { gate.open() }
        let (changes, changed) = boundedChanges()
        let session = session(
            record, windows: [Self.pid: [10: false]], infos: [10: Self.window(10)], stallingMove: gate, pressed: changed
        )
        let task = session.open(request(placement: Self.placement), menu: nil) { record.reports.append($0) }
        await changes.wait("the item is pressed") { !record.presses.isEmpty }
        record.deliver(.visibilityChanged(windowId: 10, orderedIn: true))
        await changes.wait("the popup's move waits on the worker") { gate.press != nil }
        XCTAssertTrue(session.isActive)
        gate.open()
        await finish(task, record)
        XCTAssertEqual(record.moves, [10])
        XCTAssertEqual(record.accesses, [])
        XCTAssertFalse(session.isActive)
    }

    func testOnlyAWindowAnchoredUnderThePressedItemIsTaken() async {
        for tracked in [true, false] {
            let probe = PopupProbe()
            let watch = MenuBarMenuWatch()
            let (seen, changes) = follow(watch)
            let popup = popupWatch(probe, menu: watch, windows: [10: false, 11: true], infos: [
                10: Self.window(10), 11: Self.window(11), 40: Self.window(40),
                41: Self.window(41, pid: Self.pid + 1),
                42: Self.window(42, frame: Self.elsewhere, level: .normalWindow),
                43: Self.window(43, frame: Self.onOtherDisplay),
                45: Self.window(45, frame: Self.elsewhere, level: .floatingWindow),
                46: Self.window(46, frame: Self.elsewhere),
                47: Self.window(47, level: .normalWindow),
                44: Self.window(44, level: .normalWindow, nonActivating: true)
            ]) { $0 == [44] ? tracked : true }
            await popup.arm()
            probe.deliver(.visibilityChanged(windowId: 10, orderedIn: true))
            probe.deliver(.created(windowId: 40, spaceId: 1))
            popup.beginPress(at: Self.pressed).send()
            popup.pressSucceeded()
            probe.deliver(.visibilityChanged(windowId: 40, orderedIn: true))
            probe.deliver(.visibilityChanged(windowId: 11, orderedIn: true))
            for window: UInt32 in [41, 42, 43, 45, 46, 47, 44] {
                probe.deliver(.created(windowId: window, spaceId: 1))
            }
            await changes.wait("the window under the pressed item is the popup") { seen.opens == 1 }
            await popup.settled()
            XCTAssertEqual(probe.moves.map(\.window), tracked ? [44] : [], "tracked \(tracked)")
            XCTAssertEqual(probe.landed, tracked ? [44] : [], "tracked \(tracked)")
            probe.deliver(.closed(windowId: 44))
            await changes.wait("the popup's dismissal ends the watch") { seen.ended }
            popup.end()
            XCTAssertNil(probe.observer)
        }
    }

    func testAWindowRacingThePopupLeavesThePopupInPlace() async {
        let probe = PopupProbe()
        let gate = Gate()
        defer { gate.open() }
        let watch = MenuBarMenuWatch()
        let (seen, changes) = follow(watch)
        let (moved, move) = boundedChanges()
        let popup = popupWatch(
            probe, menu: watch, windows: [:], infos: [50: Self.window(50, visible: false), 51: Self.window(51)],
            gate: gate, moved: move
        )
        await popup.arm()
        popup.beginPress(at: Self.pressed).send()
        popup.pressSucceeded()
        probe.deliver(.created(windowId: 50, spaceId: 1))
        probe.deliver(.created(windowId: 51, spaceId: 1))
        await moved.wait("the shown window's move waits on the worker") { gate.press != nil }
        XCTAssertEqual(probe.moves.map(\.window), [51])
        probe.deliver(.visibilityChanged(windowId: 50, orderedIn: true))
        gate.open()
        await popup.settled()
        XCTAssertEqual(probe.landed, [])
        await changes.wait("the popup is reported once") { seen.opens == 1 }
        popup.end()
    }

    func testAPopupThatIsNotUnderThePressedItemStaysWhereItOpenedAndHoldsNothing() async {
        let record = Record()
        let (pressed, press) = boundedChanges()
        let session = session(
            record, hidden: true, windows: [Self.pid: [10: false]],
            infos: [10: Self.window(10, frame: Self.tooFarBelow)], pressed: press
        )
        let task = session.open(request(button: .right, placement: Self.placement), menu: nil) {
            record.reports.append($0)
        }
        await pressed.wait("the item is pressed") { !record.presses.isEmpty }
        record.deliver(.visibilityChanged(windowId: 10, orderedIn: true))
        XCTAssertFalse(record.watches[0].expire())
        await finish(task, record)
        XCTAssertEqual(record.moves, [])
        XCTAssertEqual(record.accesses, [true, false])
    }

    func testAVerifiedPopupKeepsTheMenuBarShownPastItsBoundWhileItIsOpen() async {
        let record = Record()
        let open = PopupOpen()
        let (pressed, press) = boundedChanges()
        let session = session(
            record, hidden: true, windows: [Self.pid: [10: false]], infos: [10: Self.window(10)],
            popupOpen: open, pressed: press
        )
        let task = session.open(request(button: .right, placement: Self.placement), menu: nil) {
            record.reports.append($0)
        }
        await pressed.wait("the item is pressed") { !record.presses.isEmpty }
        record.deliver(.visibilityChanged(windowId: 10, orderedIn: true))
        await pressed.wait("the popup is moved") { record.moves == [10] }
        XCTAssertTrue(record.watches[0].expire())
        XCTAssertEqual(record.accesses, [true])
        open.close()
        XCTAssertFalse(record.watches[0].expire())
        await finish(task, record)
        XCTAssertEqual(record.accesses, [true, false])
    }

    func testAWindowEventQueuedBeforeThePressIsNeverThePopup() async {
        let probe = PopupProbe()
        let popup = popupWatch(probe, windows: [10: false], infos: [10: Self.window(10), 40: Self.window(40)])
        await popup.arm()
        let queued = probe.clock.stamp()
        popup.beginPress(at: Self.pressed).send()
        popup.pressSucceeded()
        probe.deliver(.visibilityChanged(windowId: 10, orderedIn: true), at: queued)
        probe.deliver(.created(windowId: 40, spaceId: 1), at: queued)
        await popup.settled()
        XCTAssertEqual(probe.moves.map(\.window), [])
        probe.deliver(.visibilityChanged(windowId: 10, orderedIn: true))
        await popup.settled()
        XCTAssertEqual(probe.moves.map(\.window), [10])
    }

    func testAWindowShownWhileThePressIsPendingWaitsForTheResult() async {
        enum Outcome: CaseIterable {
            case refused
            case retried
            case pressed
        }
        for outcome in Outcome.allCases {
            let record = Record()
            let gate = Gate()
            defer { gate.open() }
            let (changes, changed) = boundedChanges()
            let session = session(
                record,
                hidden: outcome == .retried,
                pressResults: outcome == .pressed ? [true] : [false, true],
                stallingFirstPress: gate,
                windows: [Self.pid: [10: false, 11: false]],
                infos: [10: Self.window(10), 11: Self.window(11)],
                pressed: changed
            )
            let task = session.open(request(placement: Self.placement), menu: nil) { record.reports.append($0) }
            await changes.wait("the first press is pending") { record.presses.count == 1 }
            record.deliver(.visibilityChanged(windowId: 10, orderedIn: true))
            gate.open()
            switch outcome {
            case .refused:
                await finish(task, record)
                XCTAssertEqual(record.reports, ["press_failed"])
            case .retried:
                await changes.wait("the retry is pressed") { record.presses.count == 2 }
                record.deliver(.visibilityChanged(windowId: 11, orderedIn: true))
                await changes.wait("the retry's popup is moved") { record.moves == [11] }
                record.deliver(.visibilityChanged(windowId: 11, orderedIn: false))
                await finish(task, record)
            case .pressed:
                await changes.wait("the popup is moved once the press lands") { record.moves == [10] }
                await finish(task, record)
            }
            let expected: [UInt32] = switch outcome {
            case .refused: []
            case .retried: [11]
            case .pressed: [10]
            }
            XCTAssertEqual(record.moves, expected, "\(outcome)")
        }
    }

    func testAWindowShownBeforeAFallbackClickIsNotTakenForItsPopup() async {
        for shownAfterFallback in [false, true] {
            let record = Record()
            let press = Gate()
            let fallback = Gate()
            defer {
                press.open()
                fallback.open()
            }
            let (changes, changed) = boundedChanges()
            let session = session(
                record,
                stallingFirstPress: press,
                fallingBack: fallback,
                windows: [Self.pid: [10: false, 11: false]],
                infos: [10: Self.window(10), 11: Self.window(11)],
                pressed: changed
            )
            let task = session.open(request(placement: Self.placement), menu: nil) { record.reports.append($0) }
            await changes.wait("the AXPress is dispatched") { press.press != nil }
            record.deliver(.visibilityChanged(windowId: 10, orderedIn: true))
            press.open()
            await changes.wait("the fallback click is dispatched") { fallback.press != nil }
            if shownAfterFallback { record.deliver(.visibilityChanged(windowId: 11, orderedIn: true)) }
            fallback.open()
            if shownAfterFallback {
                await changes.wait("the fallback's popup is moved") { record.moves == [11] }
                record.deliver(.visibilityChanged(windowId: 11, orderedIn: false))
            } else {
                await changes.wait("the menu watch is armed") { record.watches.count == 1 }
                record.watches[0].end()
            }
            await finish(task, record)
            XCTAssertEqual(record.moves, shownAfterFallback ? [11] : [], "shown after fallback \(shownAfterFallback)")
        }
    }

    func testARefusedPressTakesNoWindowUntilItsRetryIsSent() async {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let session = session(
            record,
            hidden: true,
            items: { resolves in
                if resolves == 2 { record.deliver(.visibilityChanged(windowId: 10, orderedIn: true)) }
                return Self.items
            },
            pressResults: [false, true],
            windows: [Self.pid: [10: false, 11: false]],
            infos: [10: Self.window(10), 11: Self.window(11)],
            pressed: changed
        )
        let task = session.open(request(placement: Self.placement), menu: nil) { record.reports.append($0) }
        await changes.wait("the retry is pressed") { record.presses.count == 2 }
        record.deliver(.visibilityChanged(windowId: 11, orderedIn: true))
        await changes.wait("the retry's popup is moved") { record.moves == [11] }
        record.deliver(.visibilityChanged(windowId: 11, orderedIn: false))
        await finish(task, record)
        XCTAssertEqual(record.moves, [11])
        XCTAssertEqual(record.accesses, [true, false])
        XCTAssertEqual(record.reports, [])
    }

    func testAPopupMoveIsWrittenOnlyWhileItsWatchRunsAndTheWindowIsShown() async {
        let probe = PopupProbe()
        let open = PopupOpen()
        let popup = popupWatch(probe, windows: [10: false], infos: [10: Self.window(10)], open: open)
        await popup.arm()
        popup.beginPress(at: Self.pressed).send()
        popup.pressSucceeded()
        probe.deliver(.visibilityChanged(windowId: 10, orderedIn: true))
        await popup.settled()
        XCTAssertEqual(probe.moves.map(\.window), [10])
        XCTAssertEqual(probe.moves.map(\.isWritable), [true])
        open.close()
        XCTAssertEqual(probe.moves.map(\.isWritable), [false])
        popup.end()
        XCTAssertEqual(probe.moves.map(\.token.isCurrent), [false])
    }

    func testAPopupMoveChecksItsWatchAfterTheBlockingVisibilityLookup() {
        let token = StatusItemPopupMoveToken()
        let move = StatusItemPopupWatch.Move(
            pid: Self.pid, window: 10, placement: Self.placement, token: token,
            shown: { _, _ in
                token.invalidate()
                return true
            }
        )
        XCTAssertFalse(move.isWritable)
    }

    func testOnlyAPressAfterARevealWaitsForTheItemToSettle() async {
        let visible = Record()
        await finish(session(visible).open(request(), menu: nil) { visible.reports.append($0) }, visible)
        XCTAssertEqual(visible.settledResolves, [false])
        XCTAssertEqual(visible.settledPresses, [false])

        let shown = Record()
        await finish(session(shown, hidden: true, covered: false, onArm: Self.closeMenu).open(request(), menu: nil) {
            shown.reports.append($0)
        }, shown)
        XCTAssertEqual(shown.accesses, [true, false])
        XCTAssertEqual(shown.settledResolves, [false, true])
        XCTAssertEqual(shown.settledPresses, [true])

        let concealed = Record()
        await finish(session(concealed).open(request(concealed: true), menu: nil) {
            concealed.reports.append($0)
        }, concealed)
        XCTAssertEqual(concealed.settledResolves, [true])
        XCTAssertEqual(concealed.settledPresses, [true])
    }

    func testThePopupObserverSeesOnlyWindowLifecycleEvents() async {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("StatusItemSessionTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = WMController(settings: SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        ))
        let handler = controller.axEventHandler
        handler.windowInfoProvider = { _ in nil }
        handler.lifecycleQueries.query = { [weak handler] in handler?.windowInfoProvider($0) }
        var seen: [CGSWindowEvent] = []
        var sequences: [UInt64] = []
        CGSEventObserver.shared.windowEventObserver = {
            seen.append($0)
            sequences.append($1)
        }
        defer { CGSEventObserver.shared.windowEventObserver = nil }
        let window: UInt32 = 945_101
        let lifecycle: [CGSWindowEvent] = [
            .created(windowId: window, spaceId: 0),
            .visibilityChanged(windowId: window, orderedIn: true),
            .visibilityChanged(windowId: window, orderedIn: false),
            .destroyed(windowId: window, spaceId: 0),
            .closed(windowId: window)
        ]
        let frequent: [CGSWindowEvent] = [
            .frameChanged(windowId: window), .orderChanged(windowId: window), .titleChanged(windowId: window)
        ]
        let events = frequent + lifecycle + frequent
        let interpreter = EventInterpreter(controller: controller)
        for (index, event) in events.enumerated() {
            interpreter.handleIntakeEvent(StampedIntakeEvent(seq: UInt64(index + 1), event: .cgs(event)))
        }
        await handler.lifecycleQueries.task?.value
        XCTAssertEqual(seen, lifecycle)
        XCTAssertEqual(sequences, lifecycle.indices.map { UInt64(frequent.count + $0 + 1) })
    }

    func testAMenuWatchFollowsTheMenuTreeItOpenedAndIgnoresLaterWindows() async {
        let watch = MenuBarMenuWatch()
        let (seen, changes) = follow(watch)
        watch.menuClosed()
        watch.menuOpened()
        watch.menuOpened()
        watch.windowShown { true }
        watch.menuClosed()
        watch.windowDismissed()
        await changes.wait("the menu opening is reported") { seen.opens == 1 }
        XCTAssertFalse(seen.ended)
        watch.menuClosed()
        await changes.wait("the watch ends with its menu") { seen.ended }
        XCTAssertEqual(seen.opens, 1)
    }

    func testAWindowWatchFollowsOnlyItsFirstWindow() async {
        let watch = MenuBarMenuWatch()
        let (seen, changes) = follow(watch)
        watch.windowShown { true }
        watch.windowShown { true }
        watch.menuOpened()
        watch.menuClosed()
        await changes.wait("the window opening is reported") { seen.opens == 1 }
        XCTAssertFalse(seen.ended)
        watch.windowDismissed()
        await changes.wait("the watch ends with its window") { seen.ended }
        XCTAssertEqual(seen.opens, 1)
    }

    func testAWindowWatchOutlivesItsBoundOnlyWhileTheWindowIsOpen() async {
        let watch = MenuBarMenuWatch()
        let open = PopupOpen()
        let (seen, changes) = follow(watch)
        watch.windowShown { open.isOpen }
        await changes.wait("the window opening is reported") { seen.opens == 1 }
        XCTAssertTrue(watch.expire())
        open.close()
        XCTAssertFalse(watch.expire())
        await changes.wait("the watch ends once the window is gone") { seen.ended }
        XCTAssertEqual(seen.opens, 1)
    }

    func testStoppingTheServiceEndsAWatchItsWorkerArmed() async {
        let service = MenuBarItemService()
        let watch = MenuBarMenuWatch()
        let armed = Mutex<MenuBarMenuWatch?>(nil)
        service.start()
        let returned = await service
            .watchMenus(of: ProcessInfo.processInfo.processIdentifier, watch: watch) { received, _ in
                armed.withLock { $0 = received }
                DispatchQueue.main.sync { service.stop() }
                return true
            }
        XCTAssertFalse(returned)
        XCTAssertTrue(armed.withLock { $0 === watch })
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
