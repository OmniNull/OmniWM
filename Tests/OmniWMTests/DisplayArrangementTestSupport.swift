// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import Synchronization

final class FakeDisplays: Sendable {
    private final class Watch: Sendable {}

    private struct State {
        var displays: [ConnectedDisplay]
        var origins: [String: CGPoint] {
            Dictionary(uniqueKeysWithValues: displays.map { ($0.uuid ?? "", $0.frame.origin) })
        }

        var moves: [[CGDirectDisplayID: CGPoint]] = []
        var options: [CGConfigureOption] = []
        var saved: [String: CGPoint]? = [:]
        var isSavedWatched: @Sendable () -> Bool = { false }
        var hasSavedModes = true
        var result = CGError.success
        var adjustment = CGPoint.zero
        var changesDuringMove: [CGDirectDisplayID: CGPoint] = [:]
        var missesReadsAfterMove = false
        var isReadable = true
    }

    static let main = ConnectedDisplay(
        id: 5, uuid: "00000000-0000-0000-0000-00000000000A",
        frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), isMain: true, isMirrored: false
    )
    static let side = ConnectedDisplay(
        id: 2, uuid: "00000000-0000-0000-0000-00000000000B",
        frame: CGRect(x: 2560, y: 360, width: 1920, height: 1080), isMain: false, isMirrored: false
    )
    static let third = ConnectedDisplay(
        id: 7, uuid: "00000000-0000-0000-0000-00000000000C",
        frame: CGRect(x: -1440, y: 0, width: 1440, height: 900), isMain: false, isMirrored: false
    )
    static let corner = CGPoint(x: main.frame.maxX, y: main.frame.minY - side.frame.height)

    private let state: Mutex<State>

    init(_ displays: [ConnectedDisplay] = [main, side]) {
        state = Mutex(State(displays: displays))
    }

    var displays: [ConnectedDisplay] {
        get { state.withLock { $0.displays } }
        set { state.withLock { $0.displays = newValue } }
    }

    var result: CGError {
        get { state.withLock { $0.result } }
        set { state.withLock { $0.result = newValue } }
    }

    var nextMoveMisses: CGPoint {
        get { state.withLock { $0.adjustment } }
        set { state.withLock { $0.adjustment = newValue } }
    }

    var changesDuringMove: [CGDirectDisplayID: CGPoint] {
        get { state.withLock { $0.changesDuringMove } }
        set { state.withLock { $0.changesDuringMove = newValue } }
    }

    var missesReadsAfterMove: Bool {
        get { state.withLock { $0.missesReadsAfterMove } }
        set { state.withLock { $0.missesReadsAfterMove = newValue } }
    }

    var saved: SavedArrangement? {
        state.withLock { state in
            state.saved.map { SavedArrangement(origins: $0, hasModesOnScreen: state.hasSavedModes) }
        }
    }

    var isSavedWatched: Bool {
        state.withLock(\.isSavedWatched)()
    }

    var moves: [[CGDirectDisplayID: CGPoint]] {
        state.withLock { $0.moves }
    }

    var options: [CGConfigureOption] {
        state.withLock { $0.options }
    }

    func positioning(afterMove: @escaping @MainActor () -> Void) -> DisplayPositioning {
        DisplayPositioning(
            connected: { self.read() }, saved: { _ in self.saved },
            watchSaved: { _ in
                let watch = Watch()
                self.state.withLock { $0.isSavedWatched = { [weak watch] in watch != nil } }
                return watch
            },
            move: { origins, option in
                let result = self.move(origins, option)
                await afterMove()
                return result
            }
        )
    }

    var monitors: [Monitor] {
        let displays = displays
        let mainHeight = displays.first(where: \.isMain)?.frame.height ?? 0
        return displays.map { display in
            let frame = CGRect(
                origin: CGPoint(x: display.frame.minX, y: mainHeight - display.frame.maxY), size: display.frame.size
            )
            return Monitor(
                id: .init(displayId: display.id), displayId: display.id, frame: frame,
                deskFrame: DisplayDesk.frame(of: display.id, actual: frame, mainHeight: mainHeight),
                visibleFrame: frame, hasNotch: false, name: "Display \(display.id)",
                displayUUID: display.uuid, isMain: display.isMain
            )
        }
    }

    func place(_ id: CGDirectDisplayID, at origin: CGPoint) {
        displays = displays.map { $0.id == id ? $0.moved(to: origin) : $0 }
    }

    var hasSavedModes: Bool {
        get { state.withLock { $0.hasSavedModes } }
        set { state.withLock { $0.hasSavedModes = newValue } }
    }

    func mirror(_ id: CGDirectDisplayID) {
        displays = displays.map {
            ConnectedDisplay(
                id: $0.id, uuid: $0.uuid, frame: $0.frame, isMain: $0.isMain, isMirrored: $0.isMirrored || $0.id == id
            )
        }
    }

    func saveWhatIsOnScreen() {
        state.withLock { $0.saved = $0.origins }
    }

    func makeSavedUnreadable() {
        state.withLock { $0.saved = nil }
    }

    private func read() -> [ConnectedDisplay] {
        state.withLock { state in
            defer { state.isReadable = true }
            return state.isReadable ? state.displays : []
        }
    }

    private func move(_ origins: [CGDirectDisplayID: CGPoint], _ option: CGConfigureOption) -> CGError {
        state.withLock { state in
            defer { state.isReadable = !state.missesReadsAfterMove }
            state.moves.append(origins)
            state.options.append(option)
            for (id, origin) in state.changesDuringMove {
                state.displays = state.displays.map { $0.id == id ? $0.moved(to: origin) : $0 }
            }
            guard state.result == .success else { return state.result }
            let miss = state.adjustment
            state.adjustment = .zero
            state.displays = state.displays.map { display in
                guard let origin = origins[display.id], !display.isMain else { return display }
                return display.moved(to: CGPoint(x: origin.x + miss.x, y: origin.y + miss.y))
            }
            if option == .permanently { state.saved = state.origins }
            return .success
        }
    }
}

extension ConnectedDisplay {
    func moved(to origin: CGPoint) -> ConnectedDisplay {
        ConnectedDisplay(
            id: id, uuid: uuid, frame: CGRect(origin: origin, size: frame.size), isMain: isMain, isMirrored: isMirrored
        )
    }
}

@MainActor
final class DisplayArrangerFixture {
    let system: FakeDisplays
    var conditions = DisplayArranger.Conditions()
    var isStopping = false
    var stopsAfterMove = false
    var instant = ContinuousClock.now
    var desksWhenSettled: [CGRect] = []
    lazy var arranger = makeArranger()

    init(_ displays: [ConnectedDisplay] = [FakeDisplays.main, FakeDisplays.side]) {
        system = FakeDisplays(displays)
    }

    func makeArranger() -> DisplayArranger {
        DisplayArranger(
            system: system.positioning(afterMove: { [weak self] in self?.finishMove() }),
            now: { [unowned self] in instant },
            conditions: { [unowned self] in isStopping ? nil : conditions },
            deskSettled: { [unowned self] in
                desksWhenSettled.append(DisplayDesk.frame(of: FakeDisplays.side.id, actual: .zero, mainHeight: 0))
            }
        )
    }

    private func finishMove() {
        if stopsAfterMove { isStopping = true }
    }

    func settle(_ arranger: DisplayArranger? = nil) async {
        let arranger = arranger ?? self.arranger
        arranger.reconcile()
        await arranger.waitUntilSettled()
    }
}
