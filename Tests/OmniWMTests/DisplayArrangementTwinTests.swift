// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import Synchronization
import XCTest

private struct FakeWindowServer: Equatable {
    typealias Layout = [String: CGRect]

    enum Owner {
        case omniWM
        case game
    }

    static let desk = FakeDisplays.main
    static let side = FakeDisplays.side
    static let third = FakeDisplays.third
    static let all = [desk, side, third]

    private(set) var live: Layout
    private(set) var memory: [Set<String>: Layout]
    private(set) var saved: [Set<String>: Layout]
    private var temporaryOwners: Set<Owner> = []

    init() {
        live = Self.layout(of: [Self.desk, Self.side])
        memory = [Set(live.keys): live]
        saved = memory
    }

    static func layout(of displays: [ConnectedDisplay]) -> Layout {
        Dictionary(uniqueKeysWithValues: displays.map { ($0.uuid ?? "", $0.frame) })
    }

    var main: String {
        live.first { $0.value.origin == .zero }?.key ?? ""
    }

    var positions: [DisplayPosition] {
        live.map { DisplayPosition(displayUUID: $0.key, origin: $0.value.origin, size: $0.value.size) }.inOrder
    }

    var connected: [ConnectedDisplay] {
        Self.all.compactMap { display in
            live[display.uuid ?? ""].map {
                ConnectedDisplay(
                    id: display.id, uuid: display.uuid, frame: $0, isMain: $0.origin == .zero, isMirrored: false
                )
            }
        }
    }

    var summary: String {
        func text(_ layout: Layout) -> String {
            layout.sorted { $0.key < $1.key }.map { uuid, frame in
                "\(uuid.suffix(1)) \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
            }.joined(separator: " | ")
        }
        func text(_ layouts: [Set<String>: Layout]) -> String {
            layouts.values.map { text($0) }.sorted().joined(separator: " AND ")
        }
        return "live \(text(live)); memory \(text(memory)); saved \(text(saved))"
    }

    func savedArrangement(in saved: [Set<String>: Layout]) -> SavedArrangement? {
        let saved = saved[Set(live.keys)] ?? [:]
        return SavedArrangement(
            origins: saved.mapValues(\.origin),
            hasModesOnScreen: saved.mapValues(\.size) == live.mapValues(\.size)
        )
    }

    func remembersTheRest(without display: ConnectedDisplay) -> Bool {
        let rest = Set(live.keys).subtracting([display.uuid ?? ""])
        return rest.count == 1 || memory[rest] != nil
    }

    mutating func commit(by owner: Owner? = nil, _ option: CGConfigureOption, _ change: (inout Layout) -> Void) {
        change(&live)
        closeGaps()
        if option == .forAppOnly, let owner {
            temporaryOwners.insert(owner)
            return
        }
        temporaryOwners = []
        memory[Set(live.keys)] = live
        if option == .permanently { saved = memory }
    }

    @discardableResult
    mutating func end(_ owner: Owner) -> Bool {
        guard temporaryOwners.contains(owner) else { return false }
        temporaryOwners = []
        live = memory[Set(live.keys)] ?? live
        return true
    }

    mutating func setConnected(_ display: ConnectedDisplay, _ isConnected: Bool) {
        let uuid = display.uuid ?? ""
        temporaryOwners = []
        live[uuid] = isConnected ? display.frame : nil
        if let known = memory[Set(live.keys)] {
            live = known
            return
        }
        if main.isEmpty, let next = live.min(by: { $0.key < $1.key })?.value.origin {
            live = live.mapValues { $0.offsetBy(dx: -next.x, dy: -next.y) }
        }
        closeGaps()
        memory[Set(live.keys)] = live
    }

    private mutating func closeGaps() {
        guard var settled = live[main].map({ [$0] }) else { return }
        var waiting = live.filter { $0.key != main }.sorted { $0.key < $1.key }
        while !waiting.isEmpty {
            let gaps = waiting.map { display in
                settled.map { Self.gap(from: display.value, to: $0) }
                    .min { abs($0.dx) + abs($0.dy) < abs($1.dx) + abs($1.dy) } ?? .zero
            }
            let nearest = gaps.indices.min { abs(gaps[$0].dx) + abs(gaps[$0].dy) < abs(gaps[$1].dx) + abs(gaps[$1].dy) }
            guard let nearest else { return }
            let display = waiting.remove(at: nearest)
            let frame = display.value.offsetBy(dx: gaps[nearest].dx, dy: gaps[nearest].dy)
            live[display.key] = frame
            settled.append(frame)
        }
    }

    private static func gap(from frame: CGRect, to other: CGRect) -> CGVector {
        func gap(_ low: CGFloat, _ high: CGFloat, _ otherLow: CGFloat, _ otherHigh: CGFloat) -> CGFloat {
            low > otherHigh ? otherHigh - low : high < otherLow ? otherLow - high : 0
        }
        return CGVector(
            dx: gap(frame.minX, frame.maxX, other.minX, other.maxX),
            dy: gap(frame.minY, frame.maxY, other.minY, other.maxY)
        )
    }
}

private enum Event: CaseIterable {
    case thirdDisplayComesOrGoes
    case sideDisplaySleeps
    case sideDisplaySleepsUnseen
    case gameStartsOrEnds
    case sideDisplayResizedForGood
    case savedAgainAsItIs
    case sideDisplayMovedForGood
    case otherDisplayBecomesMain
    case displaySettingsOpenedOrLeft
    case switchedOffOrOn
    case omniWMRestarts

    var changesTheSet: Bool {
        [.thirdDisplayComesOrGoes, .sideDisplaySleeps, .sideDisplaySleepsUnseen].contains(self)
    }
}

private final class Worlds: Sendable {
    struct State {
        var with = FakeWindowServer()
        var without = FakeWindowServer()
        var conditions = DisplayArranger.Conditions()
        var isGameRunning = false
        var savesLate = false
        var readableSaved = FakeWindowServer().saved
        var instant = ContinuousClock.now
        var moves = 0
        var violations: [String] = []

        mutating func finishSaving() -> Bool {
            defer { readableSaved = with.saved }
            return readableSaved != with.saved
        }

        mutating func checkNeed(for option: CGConfigureOption) {
            let displays = Set(with.live.keys)
            if option == .forSession, with.memory[displays] == without.memory[displays] {
                violations.append("changed what macOS remembers without need")
            }
            if option == .permanently, with.saved[displays] == without.saved[displays] {
                violations.append("changed what macOS saved without need")
            }
        }

        mutating func both(_ change: (inout FakeWindowServer) -> Void) {
            change(&with)
            change(&without)
        }
    }

    let state = Mutex(State())

    var positioning: DisplayPositioning {
        DisplayPositioning(
            connected: { self.state.withLock { $0.with.connected } },
            saved: { _ in self.state.withLock { $0.with.savedArrangement(in: $0.readableSaved) } },
            move: { origins, option in
                self.state.withLock { state in
                    state.moves += 1
                    state.checkNeed(for: option)
                    state.with.commit(by: .omniWM, option) { live in
                        for display in FakeWindowServer.all {
                            guard let uuid = display.uuid, let origin = origins[display.id] else { continue }
                            live[uuid]?.origin = origin
                        }
                    }
                }
                return .success
            }
        )
    }
}

@MainActor
private final class TwinRun {
    private static let smallSide = CGSize(width: 1280, height: 720)

    private let worlds = Worlds()
    private let isHurried: Bool
    private let noticesSilentSaves: Bool
    private var arranger: DisplayArranger
    private var mayStandBack = false
    private var problems: [String] = []

    init(isHurried: Bool, savesLate: Bool, noticesSilentSaves: Bool) {
        self.isHurried = isHurried
        self.noticesSilentSaves = noticesSilentSaves
        worlds.state.withLock { $0.savesLate = savesLate }
        arranger = Self.makeArranger(worlds)
    }

    private static func makeArranger(_ worlds: Worlds) -> DisplayArranger {
        DisplayArranger(
            system: worlds.positioning,
            now: { worlds.state.withLock(\.instant) },
            conditions: { worlds.state.withLock(\.conditions) },
            deskSettled: {}
        )
    }

    func play(_ events: [Event]) async -> [String] {
        await settle(after: nil)
        for event in events {
            if event.changesTheSet { await finishRepair() }
            await take(event)
            if event != .savedAgainAsItIs || noticesSilentSaves { await settle(after: event) }
            if !problems.isEmpty { return problems }
        }
        await quit()
        worlds.state.withLock { state in
            state.both { $0.end(.game) }
            if state.with != state.without {
                problems.append("after OmniWM: \(state.with.summary), without OmniWM: \(state.without.summary)")
            }
        }
        return problems
    }

    private func take(_ event: Event) async {
        worlds.state.withLock { $0.readableSaved = $0.with.saved }
        let side = FakeWindowServer.side
        switch event {
        case .thirdDisplayComesOrGoes:
            change { world in
                world.setConnected(FakeWindowServer.third, world.live[FakeWindowServer.third.uuid ?? ""] == nil)
            }
        case .sideDisplaySleeps:
            change { $0.setConnected(side, false) }
            await settle(after: event)
            change { $0.setConnected(side, true) }
        case .sideDisplaySleepsUnseen:
            change { world in
                guard world.remembersTheRest(without: side) else { return }
                world.setConnected(side, false)
                world.setConnected(side, true)
            }
        case .gameStartsOrEnds:
            worlds.state.withLock { $0.isGameRunning.toggle() }
            let isRunning = worlds.state.withLock(\.isGameRunning)
            change { world in
                if isRunning {
                    Self.resizeSide(in: &world, by: .game, .forAppOnly)
                } else {
                    world.end(.game)
                }
            }
        case .sideDisplayResizedForGood:
            change { Self.resizeSide(in: &$0, by: nil, .permanently) }
        case .savedAgainAsItIs:
            change { $0.commit(.permanently) { _ in } }
        case .sideDisplayMovedForGood:
            moveSideForGood()
        case .otherDisplayBecomesMain:
            makeAnotherDisplayMainForGood()
        case .displaySettingsOpenedOrLeft:
            worlds.state.withLock { $0.conditions.showsDisplaySettings.toggle() }
        case .switchedOffOrOn:
            worlds.state.withLock { $0.conditions.isWanted.toggle() }
        case .omniWMRestarts:
            await quit()
            arranger = Self.makeArranger(worlds)
        }
    }

    private func finishRepair() async {
        guard worlds.state.withLock({ $0.with.saved != $0.without.saved }) else { return }
        if worlds.state.withLock(\.isGameRunning) { await take(.gameStartsOrEnds) }
        await settle(after: .savedAgainAsItIs)
    }

    private func quit() async {
        if worlds.state.withLock(\.isGameRunning) { await finishRepair() }
        worlds.state.withLock { $0.readableSaved = $0.with.saved }
        await arranger.leaveTheDeskSaved()
        worlds.state.withLock { state in
            if state.with.end(.omniWM) {
                state.without.end(.game)
                state.isGameRunning = false
            }
        }
    }

    private func change(_ change: (inout FakeWindowServer) -> Void) {
        worlds.state.withLock { $0.both(change) }
    }

    private static func resizeSide(
        in world: inout FakeWindowServer, by owner: FakeWindowServer.Owner?, _ option: CGConfigureOption
    ) {
        world.commit(by: owner, option) { live in
            guard let uuid = FakeWindowServer.side.uuid, let size = live[uuid]?.size else { return }
            live[uuid]?.size = size == smallSide ? FakeWindowServer.side.frame.size : smallSide
        }
    }

    private func makeAnotherDisplayMainForGood() {
        change { world in
            world.commit(.permanently) { live in
                let next = live.keys.sorted().first { live[$0]?.origin != .zero }.flatMap { live[$0]?.origin } ?? .zero
                live = live.mapValues { $0.offsetBy(dx: -next.x, dy: -next.y) }
            }
        }
    }

    private func moveSideForGood() {
        let uuid = FakeWindowServer.side.uuid ?? ""
        worlds.state.withLock { state in
            guard state.without.live.count == 2, state.without.main != uuid, let frame = state.without.live[uuid]
            else { return }
            let beside = FakeWindowServer.side.frame.origin
            let place = frame.origin == beside ? CGPoint(x: beside.x, y: beside.y + 1) : beside
            state.both { $0.commit(.permanently) { $0[uuid]?.origin = place } }
            mayStandBack = true
        }
    }

    private func settle(after event: Event?) async {
        if !isHurried {
            worlds.state.withLock { $0.instant += DisplayArranger.disturbanceMemory }
        }
        await pass()
        while worlds.state.withLock({ $0.finishSaving() }) { await pass() }
        let moves = worlds.state.withLock(\.moves)
        await pass()
        check(movesBefore: moves, after: event)
    }

    private func pass() async {
        worlds.state.withLock { if !$0.savesLate { $0.readableSaved = $0.with.saved } }
        arranger.reconcile()
        await arranger.waitUntilSettled()
    }

    private func check(movesBefore moves: Int, after event: Event?) {
        let state = worlds.state.withLock { $0 }
        let name = event.map { "\($0)" } ?? "start"
        problems += state.violations.map { "\(name): \($0)" }
        if state.moves != moves { problems.append("\(name): moved again without a change") }
        let desk = state.without.positions
        let staircase = DisplayStaircase.positions(for: desk, main: state.without.main, scrollingVertically: [])
        let standsBack = arranger.status == .changedElsewhere
        if standsBack, !mayStandBack, !isHurried || event == .sideDisplayResizedForGood {
            problems.append("\(name): stood back for no reason")
        }
        let isArranging = state.conditions.isWanted && !state.conditions.showsDisplaySettings && !standsBack
        let expected = isArranging ? staircase?.inOrder ?? desk : desk
        if state.with.positions != expected {
            problems.append("\(name): \(state.with.summary), expected \(expected.map(\.frame)), \(arranger.status)")
        }
        if let arrangement = arranger.arrangement, arrangement.desk != desk {
            problems.append("\(name): takes \(arrangement.desk) for the desk \(desk)")
        }
    }
}

@MainActor
final class DisplayArrangementTwinTests: XCTestCase {
    private static let eventsPerSequence = 3

    override func setUp() async throws {
        addTeardownBlock { DisplayDesk.publish([:]) }
    }

    func testDisplaysEndUpAsTheyWouldWithoutOmniWM() async {
        var sequences: [[Event]] = [[]]
        for _ in 0 ..< Self.eventsPerSequence {
            sequences = sequences.flatMap { sequence in Event.allCases.map { sequence + [$0] } }
        }
        let ways = [(false, false, true), (false, true, false), (true, false, false), (true, true, true)]
        for (isHurried, savesLate, noticesSilentSaves) in ways {
            for sequence in sequences {
                let problems = await TwinRun(
                    isHurried: isHurried, savesLate: savesLate, noticesSilentSaves: noticesSilentSaves
                ).play(sequence)
                XCTAssertEqual(problems, [], "\(isHurried), \(savesLate), \(noticesSilentSaves): \(sequence)")
                if !problems.isEmpty { return }
            }
        }
    }
}
