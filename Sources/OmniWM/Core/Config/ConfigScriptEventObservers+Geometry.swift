// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
struct ConfigScriptObservedGeometry {
    static var nextGeneration: UInt64 = 0

    struct Observation {
        let token: WindowToken
        let frame: CGRect
    }

    var generation: UInt64 = 0
    var observationFloor: UInt64 = 0
    var moves = false
    var resizes = false
    var frames: [Int: Observation] = [:]

    static func newGeneration() -> UInt64 {
        nextGeneration &+= 1
        return nextGeneration
    }

    mutating func update(_ token: WindowToken, frame: CGRect) -> CGRect? {
        let observation = Observation(token: token, frame: frame)
        guard let index = frames.index(forKey: token.windowId) else {
            frames[token.windowId] = observation
            return nil
        }
        let previous = frames.values[index]
        if previous.token == token, previous.frame == frame { return nil }
        frames.values[index] = observation
        return previous.token == token ? previous.frame : nil
    }

    mutating func seed(_ token: WindowToken, frame: CGRect) {
        if frames[token.windowId]?.token != token { frames[token.windowId] = Observation(token: token, frame: frame) }
    }
}

extension ConfigScriptEventObservers {
    var geometryGeneration: UInt64 {
        geometry.generation
    }

    var geometryObservationFloor: UInt64 {
        geometry.observationFloor
    }

    func updateGeometry(
        on controller: WMController, previous: Set<ConfigScriptEventKind>, adding: ConfigScriptEventObservers?
    ) {
        let hadGeometry = !previous.isDisjoint(with: [.windowMoved, .windowResized])
        geometry.moves = kinds.contains(.windowMoved)
        geometry.resizes = kinds.contains(.windowResized)
        if geometry.moves || geometry.resizes {
            let floor = controller.axEventHandler.frameObservations.nextGeneration
            if !hadGeometry {
                geometry.generation = ConfigScriptObservedGeometry.newGeneration()
                geometry.observationFloor = floor
                controller.workspaceManager.scriptGeometryObserver = self
                controller.workspaceManager.reserveScriptWindowGeometry()
            }
            if let adding, adding.subscribesToGeometry {
                let press = hadGeometry ? ConfigScriptObservedGeometry.newGeneration() : geometry.generation
                adding.geometryQueryFloor = floor
                adding.geometryPressFloor = press
                controller.mouseEventHandler.setScriptGeometryPressGeneration(press, preservingCapture: hadGeometry)
            }
        } else if hadGeometry, controller.scriptGeometryObserver === self {
            controller.workspaceManager.scriptGeometryObserver = nil
            controller.mouseEventHandler.setScriptGeometryPressGeneration(nil)
            geometry.frames.removeAll()
        }
    }

    static func seedWindowGeometry(_ token: WindowToken, frame: CGRect, controller: WMController) {
        controller.scriptGeometryObserver?.geometry.seed(token, frame: frame)
    }

    static func invalidateWindowGeometry(_ windowID: Int, controller: WMController) {
        controller.workspaceManager.invalidateScriptWindowGeometry(windowID)
    }

    static func observeWindowGeometry(
        _ token: WindowToken, frame: CGRect, isOwnChange: Bool = false, maySeed: Bool = true,
        queryGeneration: UInt64? = nil, pressGeneration: UInt64? = nil, controller: WMController
    ) {
        func observe(_ observer: ConfigScriptEventObservers) {
            guard maySeed || observer.geometry.frames[token.windowId]?.token == token else { return }
            observer.recordGeometry(
                token, frame: frame, isOwnChange: isOwnChange,
                admission: .geometry(query: queryGeneration, press: pressGeneration), controller: controller
            )
        }
        if let observer = borrowRegistration(&controller.workspaceManager.scriptGeometryObserver, observe) {
            observe(observer)
        }
    }

    private func recordGeometry(
        _ token: WindowToken, frame: CGRect, isOwnChange: Bool, admission: Admission, controller: WMController
    ) {
        guard let previous = geometry.update(token, frame: frame), !isOwnChange else { return }
        let moved = geometry.moves && previous.origin != frame.origin
        let resized = geometry.resizes && previous.size != frame.size
        guard moved || resized else { return }
        var identity = controller.workspaceManager.configWindow(for: token)
        let bundle = identity?.takeBundle() ?? nativeInput.cachedBundleID(for: token.pid)
        let event = ConfigScriptNativeEvent(
            id: .window(token, nativeInput.session.identity, nativeInput.session.epoch),
            bundleId: bundle,
            edge: .geometry(frame: frame, previousFrame: previous, visibleFrame: nil)
        )
        if moved, resized {
            publishNative(.windowMoved, event, controller: controller, admission: admission)
            if !hasSynchronousDelivery || controller.scriptGeometryObserver === self {
                publishNative(.windowResized, consume event, controller: controller, admission: admission)
            }
        } else {
            publishNative(
                moved ? .windowMoved : .windowResized,
                consume event,
                controller: controller,
                admission: admission
            )
        }
    }
}

extension WMController {
    var scriptGeometryObserver: ConfigScriptEventObservers? {
        _read { yield workspaceManager.scriptGeometryObserver }
    }
}

extension WorkspaceManager {
    func reserveScriptWindowGeometry() {
        guard let scriptGeometryObserver else { return }
        let count = windowQueries.count
        if count > scriptGeometryObserver.geometry.frames.capacity {
            scriptGeometryObserver.geometry.frames.reserveCapacity(count)
        }
    }

    func invalidateScriptWindowGeometry(_ windowID: Int) {
        guard let scriptGeometryObserver else { return }
        scriptGeometryObserver.geometry.frames.removeValue(forKey: windowID)
        scriptGeometryObserver.controller?.axEventHandler.invalidatePendingScriptGeometry(windowID)
    }

    func invalidateAllScriptWindowGeometry() {
        guard let scriptGeometryObserver, let controller = scriptGeometryObserver.controller else { return }
        scriptGeometryObserver.geometry.frames.removeAll(keepingCapacity: true)
        scriptGeometryObserver.geometry.observationFloor = controller.axEventHandler.frameObservations.nextGeneration
    }
}
