// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class StatusItemBridgeTests: XCTestCase {
    private final class Record {
        var publications: [StatusItemPublication] = []
        var resolves: [Set<String>] = []
        var captures = 0
        var capturedOwners: [pid_t] = []
        var stoppedCaptures = 0
    }

    private final class Processes {
        var byBundle: [String: [pid_t]]
        var onChange: (@MainActor @Sendable () -> Void)?

        init(_ byBundle: [String: [pid_t]]) {
            self.byBundle = byBundle
        }
    }

    private struct Running {
        let app: NSRunningApplication
        let bundle: String
    }

    @MainActor
    private final class Hold {
        private var held: CheckedContinuation<Void, Never>?
        private var armed = true

        var isHolding: Bool {
            held != nil
        }

        func once(_ changed: AsyncStream<Void>.Continuation) async {
            guard armed else { return }
            armed = false
            await withCheckedContinuation {
                held = $0
                changed.yield()
            }
        }

        func release() {
            held?.resume()
            held = nil
        }
    }

    private static let inert = StatusItemBackend(
        resolve: { _, _ in nil },
        press: { _, _, _, _ in false },
        watch: { _, _ in false },
        bound: { _ in },
        end: { _ in },
        openMenu: { _, _ in .init(result: .unavailable, page: nil) },
        selectMenu: { _ in (.ignored, nil) },
        closeMenu: {}
    )

    private static func runningApp(_ bundle: String) throws -> Running {
        let app = try XCTUnwrap(
            NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first,
            "\(bundle) runs in every login session"
        )
        return Running(app: app, bundle: bundle)
    }

    private static func items(_ bundle: String, pid: pid_t, titles: [String]) -> [ResolvedMenuBarItem] {
        let display = CGDisplayBounds(CGMainDisplayID())
        return titles.enumerated().map { ordinal, title in
            ResolvedMenuBarItem(
                key: MenuBarItemKey(bundleID: bundle, ordinal: ordinal),
                pid: pid,
                bounds: CGRect(x: display.minX + CGFloat(ordinal) * 40, y: display.minY, width: 40, height: 24),
                semanticIdentity: .init(identifier: nil, title: title, accessibilityDescription: nil, help: nil)
            )
        }
    }

    private static func icon(red: UInt8) throws -> CapturedIcon {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: CGFloat(red) / CGFloat(UInt8.max), green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        return CapturedIcon(image: try XCTUnwrap(context.makeImage()), scale: 1)
    }

    private func bridge(
        _ record: Record,
        running: [String: [pid_t]],
        processes: Processes? = nil,
        notifications: NotificationCenter = NotificationCenter(),
        resolve: @escaping ([MenuBarAppCandidate]) async -> [String: [ResolvedMenuBarItem]],
        captured: @escaping (Int) -> [MenuBarItemKey: CapturedIcon] = { _ in [:] },
        holdingCapture hold: Hold? = nil,
        changed: AsyncStream<Void>.Continuation
    ) -> StatusItemBridgeController {
        let processes = processes ?? Processes(running)
        let bridge = StatusItemBridgeController(
            access: .init(
                hiddenByBar: { false }, autoHides: { false }, reveal: { _ in true }, release: {}
            ),
            backend: Self.inert,
            sources: .init(
                running: { bundles in processes.byBundle.filter { bundles.contains($0.key) } },
                observeRunning: { onChange in
                    processes.onChange = onChange
                    return { processes.onChange = nil }
                },
                resolve: { candidates in
                    record.resolves.append(Set(candidates.map(\.bundleID)))
                    return await resolve(candidates)
                },
                capture: { items, previous in
                    record.captures += 1
                    record.capturedOwners += items.map(\.pid)
                    let count = record.captures
                    await hold?.once(changed)
                    guard !Task.isCancelled else {
                        record.stoppedCaptures += 1
                        changed.yield()
                        return [:]
                    }
                    return StatusItemBridgeController.changes(captured(count), from: previous)
                },
                notifications: notifications,
                agent: { nil }
            )
        )
        bridge.onPublish = {
            record.publications.append($0)
            changed.yield()
        }
        return bridge
    }

    func testRunningStateFollowsLaunchAndQuitNotificationsForConfiguredAppsOnly() async throws {
        let target = try Self.runningApp("com.apple.dock")
        let unrelated = try Self.runningApp("com.apple.finder")
        let record = Record()
        let center = NotificationCenter()
        let (changes, changed) = boundedChanges()
        let pid = target.app.processIdentifier
        let bridge = bridge(record, running: [:], notifications: center, resolve: { _ in
            [target.bundle: Self.items(target.bundle, pid: pid, titles: ["12%"])]
        }, changed: changed)
        defer { bridge.stop() }
        let targets = StatusItemBridgeController.Targets(bundles: [target.bundle])
        bridge.setTargets(targets, live: targets)
        XCTAssertEqual(record.publications.last?.items.map(\.running), [false])
        XCTAssertEqual(record.resolves, [])

        center.post(
            name: NSWorkspace.didLaunchApplicationNotification, object: nil,
            userInfo: [NSWorkspace.applicationUserInfoKey: unrelated.app]
        )
        let published = record.publications.count
        center.post(
            name: NSWorkspace.didLaunchApplicationNotification, object: nil,
            userInfo: [NSWorkspace.applicationUserInfoKey: target.app]
        )
        await changes.wait("the launched app's item is read") {
            record.publications.last?.items.map(\.title) == ["12%"]
        }
        XCTAssertGreaterThan(record.publications.count, published)
        XCTAssertEqual(record.resolves, [[target.bundle]])
        XCTAssertEqual(record.publications.last?.items.map(\.running), [true])

        center.post(
            name: NSWorkspace.didTerminateApplicationNotification, object: nil,
            userInfo: [NSWorkspace.applicationUserInfoKey: target.app]
        )
        await changes.wait("the quit app shows as not running") {
            record.publications.last?.items.map(\.running) == [false]
        }
        XCTAssertEqual(record.publications.last?.items.map(\.title), [""])
        XCTAssertEqual(record.resolves, [[target.bundle]])
    }

    func testMenuBarAppQuitsAndRelaunchesWithoutWorkspaceNotifications() async throws {
        let bundle = "com.example.agent"
        let processes = Processes([bundle: [4101]])
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bridge = bridge(record, running: [:], processes: processes, resolve: { candidates in
            guard let pid = candidates.first?.pid else { return [:] }
            return [bundle: Self.items(bundle, pid: pid, titles: ["PID \(pid)"])]
        }, changed: changed)
        defer { bridge.stop() }
        let targets = StatusItemBridgeController.Targets(bundles: [bundle], readouts: true)
        bridge.setTargets(targets, live: targets)
        await changes.wait("the pinned item is resolved") {
            record.publications.last?.items.first?.title == "PID 4101"
        }

        let notify = try XCTUnwrap(processes.onChange)
        processes.byBundle = [:]
        notify()
        XCTAssertEqual(record.publications.last?.items.first?.running, false)
        XCTAssertEqual(record.publications.last?.items.first?.title, "")
        XCTAssertFalse(bridge.isRefreshing)

        processes.byBundle = [bundle: [4102]]
        notify()
        await changes.wait("the replacement process supplies the new item") {
            record.publications.last?.items.first?.title == "PID 4102"
        }
        XCTAssertEqual(record.publications.last?.items.first?.running, true)
        XCTAssertEqual(record.resolves, [[bundle], [bundle]])

        bridge.setTargets(targets, live: .init())
        XCTAssertNil(processes.onChange)
    }

    func testRunningListChangesIgnoreUnrelatedAppsAndDuplicateNotifications() async throws {
        let bundle = "com.example.agent"
        let processes = Processes([:])
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bridge = bridge(record, running: [:], processes: processes, resolve: { _ in
            [bundle: Self.items(bundle, pid: 4101, titles: ["ready"])]
        }, changed: changed)
        defer { bridge.stop() }
        let targets = StatusItemBridgeController.Targets(bundles: [bundle])
        bridge.setTargets(targets, live: targets)
        let notify = try XCTUnwrap(processes.onChange)
        processes.byBundle[bundle] = [4101]
        notify()
        await changes.wait("the first read finishes") { !bridge.isRefreshing && record.resolves.count == 1 }

        let published = record.publications.count
        processes.byBundle["com.example.other"] = [4102]
        notify()
        bridge.applicationChanged(bundle, pid: 4101, name: nil, launched: true)
        XCTAssertEqual(record.publications.count, published)
        XCTAssertFalse(bridge.isRefreshing)

        processes.byBundle[bundle] = nil
        notify()
        bridge.applicationChanged(bundle, pid: 4101, name: nil, launched: false)
        XCTAssertEqual(record.publications.count, published + 1)
        XCTAssertEqual(record.publications.last?.items.first?.running, false)
    }

    func testLaunchPublishesAChangedTooltipNameWithoutRereadingTheItem() async throws {
        let bundle = "com.example.missing-name"
        let processes = Processes([:])
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bridge = bridge(record, running: [:], processes: processes, resolve: { _ in
            [bundle: Self.items(bundle, pid: 4101, titles: ["ready"])]
        }, changed: changed)
        defer { bridge.stop() }
        let targets = StatusItemBridgeController.Targets(bundles: [bundle], readouts: true)
        bridge.setTargets(targets, live: targets)
        processes.byBundle[bundle] = [4101]
        try XCTUnwrap(processes.onChange)()
        await changes.wait("the item is read before launch") { !bridge.isRefreshing && record.resolves.count == 1 }
        XCTAssertEqual(record.publications.last?.items.first?.appName, bundle)

        let published = record.publications.count
        bridge.applicationChanged(bundle, pid: 4101, name: "Stats", launched: true)
        XCTAssertEqual(record.publications.last?.items.first?.appName, "Stats")
        bridge.applicationChanged(bundle, pid: 4101, name: "Stats", launched: true)
        XCTAssertEqual(record.publications.count, published + 1)
        XCTAssertFalse(bridge.isRefreshing)
    }

    func testPublicationRetainsMainDisplayItemsWhenCopiesSpanActiveDisplays() async {
        let bundle = "com.example.per-display"
        let pid: pid_t = 4101
        let titles = ["first", "second"]
        let primary = CGDisplayBounds(CGMainDisplayID())
        let mainItems = Self.items(bundle, pid: pid, titles: titles)
        let copies = StatusItemSession.activeDisplays().filter { $0 != primary }.map { frame in
            ResolvedMenuBarItem(
                key: .init(bundleID: bundle, ordinal: mainItems.count), pid: pid,
                bounds: frame, semanticIdentity: .init(
                    identifier: nil,
                    title: "copy",
                    accessibilityDescription: nil,
                    help: nil
                )
            )
        }
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bridge = bridge(record, running: [bundle: [pid]], resolve: { _ in
            [bundle: mainItems + copies]
        }, changed: changed)
        defer { bridge.stop() }
        let targets = StatusItemBridgeController.Targets(bundles: [bundle], readouts: true)
        bridge.setTargets(targets, live: targets)
        await changes.wait("display items published") { !bridge.isRefreshing && !record.resolves.isEmpty }
        XCTAssertEqual(record.publications.last?.items.map(\.title), titles)
    }

    func testLaunchRetriesAMissingIdentifierButAcceptsASingleMatchingPin() async throws {
        let bundle = "com.example.by-identifier"
        let pid: pid_t = 4101
        let pin = StatusItemTarget(bundleID: bundle, ordinal: 0, identifier: "pinned")
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bridge = bridge(record, running: [bundle: [pid]], resolve: { _ in
            let identifier = record.resolves.count == 1 ? "other" : pin.identifier
            let item = ResolvedMenuBarItem(
                key: .init(bundleID: bundle, ordinal: pin.ordinal), pid: pid, bounds: .zero,
                semanticIdentity: .init(identifier: identifier, title: nil, accessibilityDescription: nil, help: nil)
            )
            return [bundle: [item]]
        }, changed: changed)
        defer { bridge.stop() }
        let targets = StatusItemBridgeController.Targets(bundles: [bundle], pins: [pin], readouts: true)
        bridge.setTargets(targets, live: targets)
        await changes.wait("initial resolution") { !bridge.isRefreshing && record.resolves.count == 1 }
        bridge.applicationChanged(bundle, pid: pid, name: nil, launched: true)
        await changes.wait("matching item published") {
            !bridge.isRefreshing && record.publications.last?.items.first?.identifier == pin.identifier
        }
        bridge.applicationChanged(bundle, pid: pid, name: nil, launched: true)
        XCTAssertFalse(bridge.isRefreshing)
        XCTAssertEqual(record.resolves, [[bundle], [bundle]])
    }

    func testLaunchRefreshesAPartialReadWhenTheSecondPinIsMissing() async throws {
        let bundle = "com.example.stats"
        let processes = Processes([:])
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bridge = bridge(record, running: [:], processes: processes, resolve: { _ in
            let titles = record.resolves.count == 1 ? ["first"] : ["first", "second"]
            return [bundle: Self.items(bundle, pid: 4101, titles: titles)]
        }, changed: changed)
        defer { bridge.stop() }
        var config = ShellConfig()
        for ordinal in 0 ... 1 {
            let slot = "status-item@stats\(ordinal)"
            config.trailing.append(slot)
            var writer = ShellValueWriter()
            writer.map(2)
            writer.key("bundleID")
            writer.string(bundle)
            writer.key("ordinal")
            writer.number(Double(ordinal))
            config.widgetSettings[slot] = writer.bytes
        }
        bridge.updateTargets(from: config)
        bridge.setShown(Set(config.trailing))
        processes.byBundle[bundle] = [4101]
        try XCTUnwrap(processes.onChange)()
        await changes.wait("only the first item is ready") { !bridge.isRefreshing && record.resolves.count == 1 }
        XCTAssertEqual(record.publications.last?.items.map(\.title), ["first"])

        bridge.applicationChanged(bundle, pid: 4101, name: nil, launched: true)
        await changes.wait("the launch read finishes") { !bridge.isRefreshing }
        XCTAssertEqual(record.publications.last?.items.map(\.title), ["first", "second"])
        bridge.applicationChanged(bundle, pid: 4101, name: nil, launched: true)
        XCTAssertFalse(bridge.isRefreshing)
        XCTAssertEqual(record.resolves.count, 2)
    }

    func testLaunchDoesNotRetryForAHiddenSecondPinUntilItIsShown() async {
        let bundle = "com.example.stats"
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bridge = bridge(record, running: [bundle: [4101]], resolve: { _ in
            let titles = record.resolves.count == 1 ? ["first"] : ["first", "second"]
            return [bundle: Self.items(bundle, pid: 4101, titles: titles)]
        }, changed: changed)
        defer { bridge.stop() }
        let first = StatusItemTarget(bundleID: bundle, ordinal: 0, identifier: nil)
        let second = StatusItemTarget(bundleID: bundle, ordinal: 1, identifier: nil)
        let visible = StatusItemBridgeController.Targets(bundles: [bundle], pins: [first], readouts: true)
        var all = visible
        all.pins.insert(second)
        bridge.setTargets(all, live: visible)
        await changes.wait("the visible pin is read") { !bridge.isRefreshing && record.resolves.count == 1 }
        bridge.applicationChanged(bundle, pid: 4101, name: nil, launched: true)
        XCTAssertFalse(bridge.isRefreshing)

        bridge.setTargets(all, live: all)
        await changes.wait("the newly visible pin is read") { !bridge.isRefreshing }
        XCTAssertEqual(record.publications.last?.items.map(\.title), ["first", "second"])
        XCTAssertEqual(record.resolves.count, 2)
    }

    func testLaunchRetriesAnEmptyReadAfterTheProcessListChanges() async throws {
        let bundle = "com.example.stats"
        let processes = Processes([:])
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bridge = bridge(record, running: [:], processes: processes, resolve: { _ in
            guard record.resolves.count > 1 else { return [:] }
            return [bundle: Self.items(bundle, pid: 4101, titles: ["ready"])]
        }, changed: changed)
        defer { bridge.stop() }
        let targets = StatusItemBridgeController.Targets(bundles: [bundle], readouts: true)
        bridge.setTargets(targets, live: targets)
        processes.byBundle[bundle] = [4101]
        try XCTUnwrap(processes.onChange)()
        await changes.wait("the early read finishes") { !bridge.isRefreshing && record.resolves.count == 1 }
        XCTAssertEqual(record.publications.last?.items.first?.title, "")

        bridge.applicationChanged(bundle, pid: 4101, name: nil, launched: true)
        await changes.wait("the launch read finishes") { !bridge.isRefreshing }
        XCTAssertEqual(record.resolves, [[bundle], [bundle]])
        XCTAssertEqual(record.publications.last?.items.first?.title, "ready")
    }

    func testRetainedPinRefreshesWhenConfigurationDiscoversARestart() async throws {
        let bundle = "com.example.stats"
        let hidden = "com.example.hidden"
        let processes = Processes([bundle: [4101]])
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bridge = bridge(record, running: [:], processes: processes, resolve: { candidates in
            guard let pid = candidates.first?.pid else { return [:] }
            return [bundle: Self.items(bundle, pid: pid, titles: ["PID \(pid)"])]
        }, changed: changed)
        defer { bridge.stop() }
        let live = StatusItemBridgeController.Targets(bundles: [bundle], readouts: true)
        bridge.setTargets(live, live: live)
        await changes.wait("the original process is read") { !bridge.isRefreshing && record.resolves.count == 1 }

        processes.byBundle = [bundle: [4102], hidden: [4103]]
        var configured = live
        configured.bundles.insert(hidden)
        bridge.setTargets(configured, live: live)
        try XCTUnwrap(processes.onChange)()
        await changes.wait("the configuration refresh finishes") { !bridge.isRefreshing }
        XCTAssertEqual(record.resolves, [[bundle], [bundle]])
        let pin = record.publications.last?.items.first { $0.bundleID == bundle }
        XCTAssertEqual(pin?.title, "PID 4102")
    }

    func testReorderingRunningProcessesDoesNotRefreshThePin() async throws {
        let bundle = "com.example.stats"
        let processes = Processes([bundle: [4101, 4102]])
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bridge = bridge(record, running: [:], processes: processes, resolve: { _ in [:] }, changed: changed)
        defer { bridge.stop() }
        let targets = StatusItemBridgeController.Targets(bundles: [bundle])
        bridge.setTargets(targets, live: targets)
        await changes.wait("both processes are read") { !bridge.isRefreshing && record.resolves.count == 1 }

        let published = record.publications.count
        processes.byBundle[bundle] = [4102, 4101]
        try XCTUnwrap(processes.onChange)()
        XCTAssertFalse(bridge.isRefreshing)
        XCTAssertEqual(record.publications.count, published)
    }

    func testTheBridgeReadsItemsOnlyWhenAnEventAsksForThem() async throws {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let stats = "com.example.stats"
        let clock = "com.example.clock"
        let pids: [String: pid_t] = [stats: 4101, clock: 4102]
        let titles: [String: [String]] = [stats: ["1%", "2%"], clock: ["9:41"]]
        let bridge = bridge(record, running: pids.mapValues { [$0] }, resolve: { candidates in
            Dictionary(uniqueKeysWithValues: candidates.map { candidate in
                (
                    candidate.bundleID,
                    Self.items(candidate.bundleID, pid: candidate.pid, titles: titles[candidate.bundleID] ?? [])
                )
            })
        }, changed: changed)
        defer { bridge.stop() }
        let targets = StatusItemBridgeController.Targets(bundles: [stats, clock])
        bridge.setTargets(targets, live: targets)
        await changes.wait("the first read finishes") { !bridge.isRefreshing && record.resolves.count == 1 }
        XCTAssertEqual(record.resolves, [[stats, clock]])
        XCTAssertEqual(record.publications.last?.items.map(\.title), ["9:41", "1%", "2%"])

        bridge.handle(.init(layout: false, owners: [9999]))
        XCTAssertFalse(bridge.isRefreshing)
        bridge.handle(.init(layout: false, owners: [pids[stats] ?? 0]))
        await changes.wait("the changed app is read") { !bridge.isRefreshing && record.resolves.count == 2 }
        XCTAssertEqual(record.resolves.last, [stats])
        bridge.handle(.init(layout: true, owners: []))
        await changes
            .wait("a layout change reads every running app") { !bridge.isRefreshing && record.resolves.count == 3 }
        XCTAssertEqual(record.resolves.last, [stats, clock])

        let published = record.publications.count
        bridge.setTargets(targets, live: .init())
        bridge.handle(.init(layout: true, owners: []))
        XCTAssertFalse(bridge.isRefreshing)
        XCTAssertEqual(record.resolves.count, 3)
        XCTAssertEqual(record.publications.count, published)

        bridge.setTargets(targets, live: targets)
        XCTAssertEqual(record.publications.last?.items.map(\.title), ["9:41", "1%", "2%"])
        await changes.wait("returning demand reads again") { !bridge.isRefreshing && record.resolves.count == 4 }
        bridge.setTargets(.init(), live: .init())
        XCTAssertEqual(record.publications.last?.items.count, 0)
    }

    func testHiddenStatusItemsAreNotReadUntilShownAndThenRefreshOnce() async throws {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let stats = "com.example.stats"
        let clock = "com.example.clock"
        let pids: [String: pid_t] = [stats: 4401, clock: 4402]
        let icon = try Self.icon(red: 1)
        let bridge = bridge(record, running: pids.mapValues { [$0] }, resolve: { candidates in
            Dictionary(uniqueKeysWithValues: candidates.map {
                ($0.bundleID, Self.items($0.bundleID, pid: $0.pid, titles: [$0.bundleID]))
            })
        }, captured: { _ in [MenuBarItemKey(bundleID: stats, ordinal: 0): icon] }, changed: changed)
        defer { bridge.stop() }
        let hidden = StatusItemBridgeController.Targets(
            bundles: [stats],
            mirrors: [StatusItemTarget(bundleID: stats, ordinal: 0, identifier: nil)]
        )
        let visible = StatusItemBridgeController.Targets(bundles: [clock])
        var all = hidden
        all.merge(visible)
        bridge.setTargets(all, live: all)
        await changes.wait("both apps are read") { !bridge.isRefreshing && record.resolves.count == 1 }
        let cached = try XCTUnwrap(record.publications.last)
        XCTAssertEqual(record.captures, 1)

        bridge.setTargets(all, live: visible)
        bridge.handle(.init(layout: false, owners: [pids[stats] ?? 0]))
        XCTAssertFalse(bridge.isRefreshing)
        bridge.handle(.init(layout: true, owners: []))
        await changes.wait("only the shown app is read") { !bridge.isRefreshing && record.resolves.count == 2 }
        XCTAssertEqual(record.resolves.last, [clock])
        XCTAssertEqual(record.captures, 1)

        let published = record.publications.count
        bridge.setTargets(all, live: all)
        XCTAssertEqual(record.publications.count, published)
        await changes.wait("the revealed app is read once") { !bridge.isRefreshing && record.resolves.count == 3 }
        XCTAssertEqual(record.resolves.last, [stats])
        XCTAssertEqual(record.captures, 2)

        bridge.setTargets(all, live: .init())
        bridge.handle(.init(layout: true, owners: []))
        XCTAssertFalse(bridge.isRefreshing)
        let beforeReveal = record.publications.count
        bridge.setTargets(all, live: all)
        let first = try XCTUnwrap(record.publications.dropFirst(beforeReveal).first)
        XCTAssertEqual(first.items, cached.items)
        await changes.wait("the revealed apps are read once") { !bridge.isRefreshing && record.resolves.count == 4 }
        XCTAssertEqual(record.resolves.last, [stats, clock])
        XCTAssertEqual(record.captures, 3)
    }

    func testAMirrorOnAHiddenSurfaceIsCapturedOnlyOnceItIsShown() async throws {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let stats = "com.example.stats"
        let pid: pid_t = 4501
        let icon = try Self.icon(red: 1)
        let bridge = bridge(record, running: [stats: [pid]], resolve: { _ in
            [stats: Self.items(stats, pid: pid, titles: ["1%"])]
        }, captured: { _ in [MenuBarItemKey(bundleID: stats, ordinal: 0): icon] }, changed: changed)
        defer { bridge.stop() }
        let readout = StatusItemBridgeController.Targets(bundles: [stats], readouts: true)
        var all = readout
        all.mirrors = [StatusItemTarget(bundleID: stats, ordinal: 0, identifier: nil)]
        bridge.setTargets(all, live: readout)
        await changes.wait("the shown readout is read") { !bridge.isRefreshing && record.resolves.count == 1 }
        bridge.handle(.init(layout: true, owners: []))
        await changes.wait("the readout is read again") { !bridge.isRefreshing && record.resolves.count == 2 }
        XCTAssertEqual(record.captures, 0)

        bridge.setTargets(all, live: all)
        await changes.wait("the revealed mirror is captured once") { !bridge.isRefreshing && record.captures == 1 }
        XCTAssertEqual(record.resolves.count, 3)
        XCTAssertNotNil(record.publications.last?.items.first?.mirrorImage)
    }

    func testHidingAnAppWhileItIsReadRereadsOnlyTheAppsStillShown() async {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let stats = "com.example.stats"
        let clock = "com.example.clock"
        let pids: [String: pid_t] = [stats: 4601, clock: 4602]
        let hold = Hold()
        let bridge = bridge(record, running: pids.mapValues { [$0] }, resolve: { candidates in
            await hold.once(changed)
            return Dictionary(uniqueKeysWithValues: candidates.map {
                ($0.bundleID, Self.items($0.bundleID, pid: $0.pid, titles: [$0.bundleID]))
            })
        }, changed: changed)
        defer { bridge.stop() }
        let all = StatusItemBridgeController.Targets(bundles: [stats, clock])
        let shown = StatusItemBridgeController.Targets(bundles: [clock])
        bridge.setTargets(all, live: all)
        await changes.wait("the read of both apps is held") { hold.isHolding }

        bridge.setTargets(all, live: shown)
        hold.release()
        await changes.wait("the shown app is read again") { !bridge.isRefreshing && record.resolves.count == 2 }
        XCTAssertEqual(record.resolves, [[stats, clock], [clock]])
        XCTAssertEqual(record.publications.last?.items.map(\.bundleID), [clock, stats])
        XCTAssertEqual(record.publications.last?.items.map(\.title), [clock, ""])
    }

    func testHidingAMirrorWhileItsAppStaysShownStopsItsCapture() async throws {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let stats = "com.example.stats"
        let pid: pid_t = 4701
        let hold = Hold()
        let icon = try Self.icon(red: 1)
        let bridge = bridge(
            record,
            running: [stats: [pid]],
            resolve: { _ in
                [stats: Self.items(stats, pid: pid, titles: ["1%"])]
            },
            captured: { _ in [MenuBarItemKey(bundleID: stats, ordinal: 0): icon] },
            holdingCapture: hold,
            changed: changed
        )
        defer { bridge.stop() }
        let readout = StatusItemBridgeController.Targets(bundles: [stats], readouts: true)
        var all = readout
        all.mirrors = [StatusItemTarget(bundleID: stats, ordinal: 0, identifier: nil)]
        bridge.setTargets(all, live: all)
        await changes.wait("the mirror's capture is held") { hold.isHolding }

        bridge.setTargets(all, live: readout)
        hold.release()
        await changes.wait("the capture stops and the shown readout is read again") {
            record.stoppedCaptures == 1 && !bridge.isRefreshing && record.resolves.count == 2
        }
        XCTAssertEqual(record.captures, 1)
        XCTAssertEqual(record.publications.last?.items.map(\.title), ["1%"])
        XCTAssertNil(record.publications.last?.items.first?.mirrorImage)
        XCTAssertEqual(record.publications.last?.bitmaps.isEmpty, true)
    }

    func testARestartDuringARefreshNeverPublishesTheEndedProcessesItemOrMirror() async throws {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bundle = "com.example.stats"
        let ended: pid_t = 4801
        let restarted: pid_t = 4802
        let hold = Hold()
        let icon = try Self.icon(red: 1)
        let bridge = bridge(record, running: [bundle: [ended]], resolve: { candidates in
            let pid = candidates.first?.pid ?? ended
            if pid == ended { await hold.once(changed) }
            return [bundle: Self.items(bundle, pid: pid, titles: [pid == ended ? "before" : "after"])]
        }, captured: { _ in [MenuBarItemKey(bundleID: bundle, ordinal: 0): icon] }, changed: changed)
        defer { bridge.stop() }
        let targets = StatusItemBridgeController.Targets(
            bundles: [bundle],
            mirrors: [StatusItemTarget(bundleID: bundle, ordinal: 0, identifier: nil)]
        )
        bridge.setTargets(targets, live: targets)
        await changes.wait("the ended process's read is held") { hold.isHolding }

        bridge.applicationChanged(bundle, pid: ended, name: nil, launched: false)
        bridge.applicationChanged(bundle, pid: restarted, name: nil, launched: true)
        let restartedAt = record.publications.count
        hold.release()
        await changes.wait("the restarted process is read") {
            !bridge.isRefreshing && record.publications.last?.items.map(\.title) == ["after"]
        }
        XCTAssertEqual(record.publications.dropFirst(restartedAt).flatMap { $0.items.map(\.title) }, ["", "after"])
        XCTAssertEqual(record.capturedOwners, [restarted])
        XCTAssertNotNil(record.publications.last?.items.first?.mirrorImage)
    }

    func testAQuitInstanceLosesItsItemsWhileAnotherInstanceKeepsRunning() async {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bundle = "com.example.stats"
        let first: pid_t = 4901
        let second: pid_t = 4902
        let bridge = bridge(record, running: [bundle: [first, second]], resolve: { _ in
            [
                bundle: Self.items(bundle, pid: first, titles: ["first"])
                    + Self.items(bundle, pid: second, titles: ["", "second"]).dropFirst()
            ]
        }, changed: changed)
        defer { bridge.stop() }
        let targets = StatusItemBridgeController.Targets(bundles: [bundle], readouts: true)
        bridge.setTargets(targets, live: targets)
        await changes.wait("both instances are read") {
            !bridge.isRefreshing && record.publications.last?.items.map(\.title) == ["first", "second"]
        }

        bridge.applicationChanged(bundle, pid: first, name: nil, launched: false)
        XCTAssertEqual(record.publications.last?.items.map(\.title), ["second"])
    }

    func testResumingKeepsCachedItemsAndMirrorsOnlyForProcessesStillRunning() async throws {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bundle = "com.example.stats"
        let ended: pid_t = 4301
        let restarted: pid_t = 4302
        let processes = Processes([bundle: [ended]])
        let icon = try Self.icon(red: 1)
        let key = MenuBarItemKey(bundleID: bundle, ordinal: 0)
        let restartedFirstCapture = 2
        let bridge = bridge(record, running: [:], processes: processes, resolve: { candidates in
            let pid = candidates.first?.pid ?? ended
            return [bundle: Self.items(bundle, pid: pid, titles: [pid == ended ? "before" : "after"])]
        }, captured: { count in count == restartedFirstCapture ? [:] : [key: icon] }, changed: changed)
        defer { bridge.stop() }
        let targets = StatusItemBridgeController.Targets(
            bundles: [bundle],
            mirrors: [StatusItemTarget(bundleID: bundle, ordinal: 0, identifier: nil)]
        )
        bridge.setTargets(targets, live: targets)
        await changes.wait("the first process is read") {
            !bridge.isRefreshing && record.publications.last?.items.map(\.title) == ["before"]
        }
        XCTAssertNotNil(record.publications.last?.items.first?.mirrorImage)

        bridge.setTargets(targets, live: .init())
        processes.byBundle = [bundle: [restarted]]
        let published = record.publications.count
        bridge.setTargets(targets, live: targets)
        let resumed = try XCTUnwrap(record.publications.dropFirst(published).first)
        XCTAssertEqual(resumed.items.map(\.title), [""])
        XCTAssertEqual(resumed.items.map(\.running), [true])
        XCTAssertNil(resumed.items.first?.mirrorImage)
        XCTAssertTrue(resumed.bitmaps.isEmpty)
        await changes.wait("the restarted process is read") {
            record.publications.last?.items.map(\.title) == ["after"]
        }
        XCTAssertEqual(record.captures, restartedFirstCapture)
        XCTAssertNil(record.publications.last?.items.first?.mirrorImage)
        XCTAssertEqual(record.publications.last?.bitmaps.isEmpty, true)

        bridge.handle(.init(layout: true, owners: []))
        await changes.wait("the restarted process shows its own capture") {
            !bridge.isRefreshing && record.publications.last?.items.first?.mirrorImage != nil
        }
        XCTAssertEqual(record.captures, restartedFirstCapture + 1)
    }

    func testAMirrorPublishesANewBitmapWhenItsPixelsChangeAtTheSameSize() async throws {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let bundle = "com.example.stats"
        let pid: pid_t = 4201
        let first = try Self.icon(red: 1)
        let second = try Self.icon(red: 2)
        let item = Self.items(bundle, pid: pid, titles: [""])[0]
        let icons = [first, second, second]
        let bridge = bridge(record, running: [bundle: [pid]], resolve: { _ in [bundle: [item]] }, captured: { count in
            [item.key: icons[min(count, icons.count) - 1]]
        }, changed: changed)
        defer { bridge.stop() }
        let mirror = StatusItemTarget(bundleID: bundle, ordinal: 0, identifier: nil)
        let targets = StatusItemBridgeController.Targets(bundles: [bundle], mirrors: [mirror])
        bridge.setTargets(targets, live: targets)
        await changes
            .wait("the first capture is published") { record.publications.last?.items.first?.mirrorImage != nil }
        let firstID = try XCTUnwrap(record.publications.last?.items.first?.mirrorImage)
        XCTAssertTrue(record.publications.last?.bitmaps[firstID] === first.image)

        bridge.handle(.init(layout: true, owners: []))
        await changes.wait("the changed pixels get a new bitmap") {
            record.publications.last?.items.first?.mirrorImage != firstID
        }
        let secondID = try XCTUnwrap(record.publications.last?.items.first?.mirrorImage)
        XCTAssertTrue(record.publications.last?.bitmaps[secondID] === second.image)
        XCTAssertEqual(record.publications.last?.items.first?.mirrorWidth, Double(second.image.width))

        bridge.handle(.init(layout: true, owners: []))
        await changes.wait("unchanged pixels are captured once more") { !bridge.isRefreshing && record.captures == 3 }
        XCTAssertEqual(record.publications.last?.items.first?.mirrorImage, secondID)
    }

    func testMirrorSettingsWithoutAWholeOrdinalNeverTrap() {
        var config = ShellConfig()
        let ordinals: [(String, Double)] = [
            ("nan", .nan), ("infinite", .infinity), ("huge", .greatestFiniteMagnitude), ("negative", -3),
            ("fraction", 2.5)
        ]
        for (name, ordinal) in ordinals {
            let slot = "status-item@\(name)"
            config.trailing.append(slot)
            var writer = ShellValueWriter()
            writer.map(3)
            writer.key("bundleID")
            writer.string("com.example.\(name)")
            writer.key("display")
            writer.string("mirror")
            writer.key("ordinal")
            writer.number(ordinal)
            config.widgetSettings[slot] = writer.bytes
        }
        let targets = StatusItemBridgeController.slots(in: config).values
            .reduce(into: StatusItemBridgeController.Targets()) {
                $0.merge($1)
            }
        XCTAssertEqual(targets.bundles, ["com.example.huge", "com.example.negative", "com.example.fraction"])
        XCTAssertFalse(targets.readouts)
        XCTAssertEqual(targets.mirrors, [
            StatusItemTarget(bundleID: "com.example.negative", ordinal: 0, identifier: nil),
            StatusItemTarget(
                bundleID: "com.example.fraction",
                ordinal: Int(ordinals[4].1.rounded(.down)),
                identifier: nil
            )
        ])
    }

    func testUnchangedMirrorBitmapsAreNotWrittenAgain() throws {
        var bitmaps = ShellBitmapSet()
        var writes: [(id: String, installed: Bool)] = []
        let image = try Self.icon(red: 1).image
        for ids in [["mirror/1"], ["mirror/1"], ["mirror/2"], ["mirror/2"]] {
            bitmaps.publish(Dictionary(uniqueKeysWithValues: ids.map { ($0, image) })) {
                writes.append(($1, $0 != nil))
            }
        }
        XCTAssertEqual(writes.map(\.id), ["mirror/1", "mirror/2", "mirror/1"])
        XCTAssertEqual(writes.map(\.installed), [true, true, false])
    }

    func testAClickCancelsAnInFlightRefreshAndRefreshesAgainAfterIt() async {
        let record = Record()
        let (changes, changed) = boundedChanges()
        let (release, releaser) = AsyncStream.makeStream(of: Void.self)
        defer { releaser.finish() }
        let bundle = "com.example.stats"
        let pid: pid_t = 4301
        var cancelled: [Bool] = []
        let bridge = bridge(record, running: [bundle: [pid]], resolve: { _ in
            if record.resolves.count == 1 {
                changed.yield()
                for await _ in release {
                    break
                }
                cancelled.append(Task.isCancelled)
            }
            return [bundle: Self.items(bundle, pid: pid, titles: ["1%"])]
        }, changed: changed)
        defer { bridge.stop() }
        let targets = StatusItemBridgeController.Targets(bundles: [bundle])
        bridge.setTargets(targets, live: targets)
        await changes.wait("the first read waits on the worker") { record.resolves.count == 1 }
        bridge.open(
            StatusItemSession.Request(
                target: StatusItemTarget(bundleID: bundle, ordinal: 0, identifier: nil),
                candidates: [MenuBarAppCandidate(bundleID: bundle, pid: pid)],
                displayID: CGMainDisplayID(), display: CGDisplayBounds(CGMainDisplayID()),
                button: .left, mode: .native, placement: nil
            ),
            menu: nil
        ) { _ in }
        await changes.wait("the click's read runs again afterwards") {
            record.resolves.count == 2 && !bridge.isRefreshing
        }
        XCTAssertEqual(cancelled, [true])
        XCTAssertEqual(record.publications.last?.items.map(\.title), ["1%"])
    }

    func testStatusItemsReachWidgetsThroughTheirOwnStoreAndRevision() {
        let store = ShellLatestWidgetData()
        let items = ShellStatusItemsData(items: [.placeholder(
            bundle: "com.example.stats",
            name: "Stats",
            running: true
        )])
        let first = store.setStatusItems(items)
        XCTAssertNotNil(first)
        XCTAssertNil(store.setStatusItems(items))
        XCTAssertEqual(store.statusItems, items)
        var data = ShellWidgetData()
        data.statusItemsRevision = first ?? 0
        XCTAssertEqual(data.changedKeys(from: ShellWidgetData()), ShellDataKey.statusItems.bit)

        store.reset()
        XCTAssertEqual(store.statusItems, ShellStatusItemsData())
        let republished = store.setStatusItems(items)
        XCTAssertNotNil(republished)
        XCTAssertNotEqual(republished, first)
    }

    func testOnlyChangedCapturesReplaceTheMirror() throws {
        let key = MenuBarItemKey(bundleID: "com.example.stats", ordinal: 0)
        let first = try Self.icon(red: 1)
        let same = try Self.icon(red: 1)
        let other = try Self.icon(red: 2)
        XCTAssertEqual(StatusItemBridgeController.changes([key: same], from: [key: first]).count, 0)
        XCTAssertTrue(StatusItemBridgeController.changes([key: other], from: [key: first])[key]?.image === other.image)
        XCTAssertTrue(StatusItemBridgeController.changes([key: first], from: [:])[key]?.image === first.image)
    }
}
