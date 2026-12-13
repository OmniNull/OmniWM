// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct ScriptGeometryPressCapture: Sendable {
    let generation: UInt64
    let timestamp: CGEventTimestamp
    let windowID: Int?
    var annotatedWindowID: Int?
}

extension MouseEventHandler {
    func setScriptGeometryPressGeneration(_ generation: UInt64?, preservingCapture: Bool = false) {
        if !preservingCapture { state.scriptGeometryPress = nil }
        inputTapThread.updateFilterSnapshot { $0.scriptGeometryGeneration = generation ?? 0 }
    }

    func beginScriptGeometryPress(
        _ capture: ScriptGeometryPressCapture,
        windowServerFrames: [WindowToken: CGRect]?
    ) {
        guard let controller,
              let firstGeneration = controller.scriptGeometryObserver?.geometryGeneration,
              capture.generation >= firstGeneration,
              !state.isMoving, !state.isResizing
        else { return }
        state.scriptGeometryPress = .init(generation: capture.generation, timestamp: capture.timestamp)
        let exact = capture.windowID.flatMap { resolveScriptGeometryPressTarget($0, controller: controller) }
            ?? capture.annotatedWindowID.flatMap { resolveScriptGeometryPressTarget($0, controller: controller) }
        let token = exact ?? (state.nativeTitleBarDrag?.token ?? state.nativeTitleBarDragFallbackToken)
        guard let token else { return }
        if exact == nil { state.scriptGeometryPress?.tiledToken = token }
        let frame: CGRect? = if let start = state.nativeResizeStart, start.token == token {
            start.frame
        } else {
            windowServerFrames?[token].map(ScreenCoordinateSpace.toAppKit(rect:))
        }
        guard let frame, frame.size.hasFinitePositiveDimensions(), frame.origin.x.isFinite,
              frame.origin.y.isFinite
        else {
            return
        }
        ConfigScriptEventObservers.seedWindowGeometry(token, frame: frame, controller: controller)
    }

    private func resolveScriptGeometryPressTarget(_ windowID: Int, controller: WMController) -> WindowToken? {
        guard let entry = controller.workspaceManager.entry(forWindowId: windowID),
              controller.isManagedWindowDisplayable(entry)
        else { return nil }
        state.scriptGeometryPress?.targetResolved = true
        state.scriptGeometryPress?.floatingToken = entry.mode == .floating ? entry.token : nil
        state.scriptGeometryPress?.tiledToken = entry.mode == .tiling ? entry.token : nil
        return entry.token
    }

    func recordScriptGeometryDragTarget(_ windowID: Int, at location: CGPoint, timestamp: CGEventTimestamp) {
        guard let press = state.scriptGeometryPress, !press.targetResolved, timestamp >= press.timestamp,
              let controller, let firstGeneration = controller.scriptGeometryObserver?.geometryGeneration,
              press.generation >= firstGeneration
        else { return }
        _ = resolveScriptGeometryPressTarget(windowID, controller: controller)
        guard press.released, let start = state.leftPressLocation else { return }
        let displacement = max(abs(location.x - start.x), abs(location.y - start.y))
        releaseScriptGeometryPressIfNeeded(
            pointerWasDragged: state.leftPressWasDragged || displacement > FrameTolerance
                .frameWrite
        )
    }

    func blocksScriptGeometryObservation(for token: WindowToken, generation: UInt64) -> Bool {
        guard let press = state.scriptGeometryPress, press.generation >= generation,
              !press.released else { return false }
        return press.floatingToken == token || press.tiledToken == token
    }

    func releaseScriptGeometryPressIfNeeded(pointerWasDragged: Bool? = nil) {
        guard let press = state.scriptGeometryPress else { return }
        state.scriptGeometryPress?.released = true
        guard let token = press.floatingToken else { return }
        state.scriptGeometryPress = nil
        guard pointerWasDragged ?? state.leftPressWasDragged,
              let controller, let firstGeneration = controller.scriptGeometryObserver?.geometryGeneration,
              press.generation >= firstGeneration
        else { return }
        controller.axEventHandler.requestScriptGeometryObservationAfterRelease(
            for: token,
            pressGeneration: press.generation
        )
    }

    func cancelScriptGeometryPress() {
        guard let press = state.scriptGeometryPress else { return }
        state.scriptGeometryPress = nil
        guard !press.released, state.leftPressWasDragged,
              let controller, let firstGeneration = controller.scriptGeometryObserver?.geometryGeneration,
              press.generation >= firstGeneration,
              let token = press.floatingToken ?? press.tiledToken
        else { return }
        ConfigScriptEventObservers.invalidateWindowGeometry(token.windowId, controller: controller)
    }

    func observeReleasedTiledScriptGeometry(_ token: WindowToken, frame: CGRect?, controller: WMController) {
        guard let press = state.scriptGeometryPress, press.released, press.tiledToken == token,
              let firstGeneration = controller.scriptGeometryObserver?.geometryGeneration,
              press.generation >= firstGeneration
        else { return }
        state.scriptGeometryPress = nil
        guard let frame, frame.size.hasFinitePositiveDimensions(), frame.origin.x.isFinite, frame.origin.y.isFinite,
              controller.isManagedWindowDisplayable(token)
        else {
            ConfigScriptEventObservers.invalidateWindowGeometry(token.windowId, controller: controller)
            return
        }
        switch controller.axManager.frameObservationDisposition(for: token.windowId, observedFrame: frame) {
        case .pendingWrite:
            ConfigScriptEventObservers.invalidateWindowGeometry(token.windowId, controller: controller)
        case .matchesOwnFrame:
            ConfigScriptEventObservers.observeWindowGeometry(
                token, frame: frame, isOwnChange: true, pressGeneration: press.generation, controller: controller
            )
        case .invalidatesAppliedFrame,
             .external:
            ConfigScriptEventObservers.observeWindowGeometry(
                token, frame: frame, pressGeneration: press.generation, controller: controller
            )
        }
    }
}
