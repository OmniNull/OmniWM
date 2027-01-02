// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

extension AXEventHandler {
    private struct ScriptFrameObservation {
        let registrationGeneration: UInt64
        let queryGeneration: UInt64
        let pressGeneration: UInt64?
    }

    private enum ScriptFrameGeometry {
        case seed(CGRect)
        case ownChange(CGRect)
        case externalChange(CGRect)
    }

    struct FrameObservation {
        let generation: UInt64
        let hiddenState: HiddenState?
        let task: Task<Void, Never>
        var needsRequery = false
        var pressGeneration: UInt64?
        var scriptInvalidated = false
    }

    struct FrameObservations {
        var query: @MainActor (UInt32) async throws -> WindowServerInfo? = {
            try await SkyLight.shared.queryWindowInfoDeferred(windowIds: [$0])?[$0]
        }

        var nativeDragQuery: @MainActor (UInt32) -> WindowServerInfo? = {
            SkyLight.shared.queryWindowInfoOffMainConnection($0)
        }

        var scriptFrameTransform: (@MainActor (CGRect) -> CGRect)?
        var observedFrame: (@MainActor (borrowing WindowState) -> CGRect?)?
        #if OMNIWM_SCRIPT_ARC_AUDIT
            var ownsWindow: (@MainActor (Int) -> Bool)?
        #endif
        var byWindowId: [UInt32: FrameObservation] = [:]
        var nextGeneration: UInt64 = 1
        var parkedWindowGeometryRevision: UInt64 = 0
        var watchesNiriReveal = false
    }

    func handleFrameChanged(windowId: UInt32) {
        borderBoundsObservation.windowChanged(Int(windowId))
        guard let controller else { return }
        if ownsFrameObservationWindow(Int(windowId), controller: controller) {
            noteOwnedBorderFrameChanged(windowId: windowId, controller: controller)
            guard controller.mouseEventHandler.tracksNativeTitleBarDrag(windowId: Int(windowId)) else { return }
        }
        let refreshController = controller.layoutRefreshController
        refreshController.workspaceSwipe.windowFrameChanged(windowId)
        refreshController.slidePictures?.windowFrameChanged(windowId)
        let tracked = controller.workspaceManager.withEntry(forWindowId: Int(windowId)) {
            (mode: $0.mode, hiddenState: $0.hiddenState, workspaceId: $0.workspaceId)
        }
        if tracked?.hiddenState?.workspaceInactive == true {
            frameObservations.parkedWindowGeometryRevision &+= 1
        }
        if let tracked, tracked.mode == .tiling, tracked.hiddenState == nil,
           controller.niriLayoutHandler.hasScrollAnimation(for: tracked.workspaceId)
        {
            ConfigScriptEventObservers.invalidateWindowGeometry(Int(windowId), controller: controller)
            return
        }
        if controller.mouseEventHandler.tracksNativeTitleBarDrag(windowId: Int(windowId)) {
            cancelFrameObservation(windowId: windowId)
            applyFrameChange(
                windowId: windowId,
                identity: WindowServerIdentityResolution(
                    windowId: windowId,
                    info: frameObservations.nativeDragQuery(windowId)
                ),
                controller: controller
            )
        } else if frameObservations.byWindowId[windowId] != nil {
            frameObservations.byWindowId[windowId]?.needsRequery = true
        } else {
            startFrameObservation(windowId: windowId, hiddenState: tracked?.hiddenState)
        }
    }

    func requestScriptGeometryObservationAfterRelease(for token: WindowToken, pressGeneration: UInt64) {
        guard let controller, controller.scriptGeometryObserver != nil,
              let windowId = UInt32(exactly: token.windowId)
        else { return }
        let canObserve = controller.workspaceManager.withEntry(token) {
            $0.mode == .floating && controller.isManagedWindowDisplayable($0)
        }
        guard canObserve == true else {
            ConfigScriptEventObservers.invalidateWindowGeometry(token.windowId, controller: controller)
            return
        }
        if frameObservations.byWindowId[windowId] != nil {
            frameObservations.byWindowId[windowId]?.needsRequery = true
            frameObservations.byWindowId[windowId]?.pressGeneration = pressGeneration
        } else {
            startFrameObservation(windowId: windowId, hiddenState: nil, pressGeneration: pressGeneration)
        }
    }

    func cancelFrameObservation(windowId: UInt32) {
        frameObservations.byWindowId.removeValue(forKey: windowId)?.task.cancel()
    }

    func invalidatePendingScriptGeometry(_ windowId: Int) {
        guard let id = UInt32(exactly: windowId) else { return }
        frameObservations.byWindowId[id]?.scriptInvalidated = true
    }

    func cancelFrameObservations() {
        borderBoundsObservation.invalidate()
        for observation in frameObservations.byWindowId.values {
            observation.task.cancel()
        }
        frameObservations.byWindowId.removeAll()
    }

    private func ownsFrameObservationWindow(_ windowId: Int, controller: WMController) -> Bool {
        #if OMNIWM_SCRIPT_ARC_AUDIT
            if let ownsWindow = frameObservations.ownsWindow { return ownsWindow(windowId) }
        #endif
        return controller.isOwnedWindow(windowNumber: windowId)
    }

    private func noteOwnedBorderFrameChanged(windowId: UInt32, controller: WMController) {
        guard controller.settings.borders.enabledUntracked,
              let token = controller.workspaceManager.borderFocusToken.flatMap({
                  $0.windowId == Int(windowId) ? $0 : nil
              }) ?? (controller.drawsInactiveBorders
                  ? controller.surfaceReconciler.inactiveBorders.token(windowId: Int(windowId)) : nil),
              controller.workspaceManager.withEntry(token, { controller.isManagedWindowDisplayable($0) }) == true
        else { return }
        if controller.drawsInactiveBorders {
            controller.surfaceReconciler.inactiveBorders.invalidateBounds(for: Int(windowId))
        }
        controller.surfaceReconciler.noteBorderChanged()
    }

    private func startFrameObservation(
        windowId: UInt32, hiddenState: HiddenState?, pressGeneration: UInt64? = nil
    ) {
        let generation = frameObservations.nextGeneration
        frameObservations.nextGeneration &+= 1
        let query = frameObservations.query
        let task = Task { @MainActor [weak self] in
            let info = try? await query(windowId)
            self?.completeFrameObservation(windowId: windowId, generation: generation, info: info)
        }
        frameObservations.byWindowId[windowId] = FrameObservation(
            generation: generation,
            hiddenState: hiddenState,
            task: task,
            pressGeneration: pressGeneration
        )
    }

    private func completeFrameObservation(windowId: UInt32, generation: UInt64, info: WindowServerInfo?) {
        guard let observation = frameObservations.byWindowId[windowId],
              observation.generation == generation
        else { return }
        let hiddenState = observation.hiddenState
        let needsRequery = observation.needsRequery
        let scriptInvalidated = observation.scriptInvalidated
        let pressGeneration = observation.pressGeneration
        frameObservations.byWindowId[windowId] = nil
        guard let controller, !ownsFrameObservationWindow(Int(windowId), controller: controller) else { return }
        let tracked = controller.workspaceManager.withEntry(forWindowId: Int(windowId)) {
            (mode: $0.mode, hiddenState: $0.hiddenState, workspaceId: $0.workspaceId)
        }
        if let tracked, tracked.mode == .tiling, tracked.hiddenState == nil,
           controller.niriLayoutHandler.hasScrollAnimation(for: tracked.workspaceId)
        {
            ConfigScriptEventObservers.invalidateWindowGeometry(Int(windowId), controller: controller)
            return
        }
        let isCurrent = tracked?.hiddenState == hiddenState
        let script = currentScriptFrameObservation(
            generation, invalidated: scriptInvalidated, pressGeneration: pressGeneration,
            controller: controller
        )
        if isCurrent {
            applyFrameChange(
                windowId: windowId,
                identity: WindowServerIdentityResolution(windowId: windowId, info: info),
                controller: controller,
                script: script,
                cleanGeneration: needsRequery ? nil : generation
            )
        } else if script != nil {
            ConfigScriptEventObservers.invalidateWindowGeometry(Int(windowId), controller: controller)
        }
        if !isCurrent || needsRequery {
            startFrameObservation(
                windowId: windowId,
                hiddenState: controller.workspaceManager
                    .withEntry(forWindowId: Int(windowId)) { $0.hiddenState } ?? nil,
                pressGeneration: pressGeneration
            )
        }
    }

    private func currentScriptFrameObservation(
        _ generation: UInt64,
        invalidated: Bool,
        pressGeneration: UInt64?,
        controller: WMController
    ) -> ScriptFrameObservation? {
        guard !invalidated, let observer = controller.scriptGeometryObserver,
              generation >= observer.geometryObservationFloor
        else { return nil }
        return .init(
            registrationGeneration: observer.geometryGeneration, queryGeneration: generation,
            pressGeneration: pressGeneration
        )
    }

    private func applyFrameChange(
        windowId: UInt32,
        identity: WindowServerIdentityResolution,
        controller: WMController,
        script: ScriptFrameObservation? = nil,
        cleanGeneration: UInt64? = nil
    ) {
        let isClean = cleanGeneration != nil
        guard case let .exact(windowServerToken, windowInfo) = identity,
              !retryAdmissionForFrameChange(windowId: windowId, windowServerToken: windowServerToken),
              let entry = controller.workspaceManager.entry(for: windowServerToken)
        else {
            if script != nil, isClean {
                ConfigScriptEventObservers.invalidateWindowGeometry(Int(windowId), controller: controller)
            }
            return
        }
        if controller.workspaceManager.borderFocusToken == entry.token
            || controller.drawsInactiveBorders
            && controller.surfaceReconciler.inactiveBorders.invalidateShownBounds(of: entry.token),
           isWindowDisplayable(token: entry.token)
        {
            controller.surfaceReconciler.noteBorderChanged()
        }
        if entry.mode == .tiling,
           controller.mouseEventHandler.handleNativeTitleBarDragFrameChanged(for: entry)
        {
            return
        }
        if repairParkedWindowFrame(entry, windowInfo: windowInfo, controller: controller) {
            if script !=
                nil { ConfigScriptEventObservers.invalidateWindowGeometry(Int(windowId), controller: controller) }
            return
        }
        let focusedObservedFrame = entry.mode == .floating ? nil : observedFrameForFocusedFrameChange(
            windowId: windowId,
            windowServerToken: windowServerToken,
            resolvedToken: windowServerToken
        )

        guard isWindowDisplayable(token: windowServerToken),
              entry.mode == .floating || (!controller.isInteractiveGestureActive
                  && !controller.niriLayoutHandler.hasScrollAnimation(for: entry.workspaceId))
        else {
            if script !=
                nil { ConfigScriptEventObservers.invalidateWindowGeometry(Int(windowId), controller: controller) }
            return
        }

        let geometry = observeFrameGeometry(
            script, entry: entry, windowInfo: windowInfo, cleanGeneration: cleanGeneration, controller: controller
        )
        applyObservedFrameChange(entry, focusedObservedFrame: focusedObservedFrame, controller: controller)
        if let geometry, let script {
            publishScriptFrameGeometry(
                geometry, token: entry.token, script: script, isClean: isClean, controller: controller
            )
        }
    }

    private func publishScriptFrameGeometry(
        _ geometry: ScriptFrameGeometry,
        token: WindowToken,
        script: ScriptFrameObservation,
        isClean: Bool,
        controller: WMController
    ) {
        guard let observer = controller.scriptGeometryObserver,
              observer.geometryGeneration == script.registrationGeneration,
              script.queryGeneration >= observer.geometryObservationFloor,
              controller.isManagedWindowDisplayable(token)
        else { return }
        switch geometry {
        case let .seed(frame):
            ConfigScriptEventObservers.seedWindowGeometry(token, frame: frame, controller: controller)
        case let .ownChange(frame):
            ConfigScriptEventObservers.observeWindowGeometry(
                token,
                frame: frame,
                isOwnChange: true,
                maySeed: isClean,
                queryGeneration: script.queryGeneration,
                pressGeneration: script.pressGeneration,
                controller: controller
            )
        case let .externalChange(frame):
            ConfigScriptEventObservers.observeWindowGeometry(
                token, frame: frame, queryGeneration: script.queryGeneration,
                pressGeneration: script.pressGeneration, controller: controller
            )
        }
    }

    private func observeFrameGeometry(
        _ script: ScriptFrameObservation?,
        entry: borrowing WindowState,
        windowInfo: borrowing WindowServerInfo,
        cleanGeneration: UInt64?,
        controller: WMController
    ) -> ScriptFrameGeometry? {
        if let cleanGeneration, frameObservations.watchesNiriReveal,
           windowInfo.isOrderedIn != false
        {
            controller.niriEdgePictures.observeNativeReveal(
                entry.token, frame: ScreenCoordinateSpace.toAppKit(rect: windowInfo.frame), generation: cleanGeneration
            )
        }
        guard let script else { return nil }
        let isClean = cleanGeneration != nil
        guard windowInfo.isOrderedIn != false else {
            if isClean {
                ConfigScriptEventObservers.invalidateWindowGeometry(entry.windowId, controller: controller)
            }
            return nil
        }
        let isPressed = controller.mouseEventHandler.blocksScriptGeometryObservation(
            for: entry.token, generation: script.registrationGeneration
        )
        let frame = frameObservations.scriptFrameTransform?(windowInfo.frame)
            ?? ScreenCoordinateSpace.toAppKit(rect: windowInfo.frame)
        guard frame.size.hasFinitePositiveDimensions(), frame.origin.x.isFinite, frame.origin.y.isFinite else {
            if isClean { ConfigScriptEventObservers.invalidateWindowGeometry(entry.windowId, controller: controller) }
            return nil
        }
        switch controller.axManager.frameObservationDisposition(for: entry.windowId, observedFrame: frame) {
        case .pendingWrite:
            if isClean, !isPressed { ConfigScriptEventObservers.invalidateWindowGeometry(
                entry.windowId,
                controller: controller
            ) }
            return nil
        case .matchesOwnFrame:
            return .ownChange(frame)
        case .invalidatesAppliedFrame,
             .external:
            guard isClean else { return nil }
            return isPressed ? .seed(frame) : .externalChange(frame)
        }
    }

    private func retryAdmissionForFrameChange(windowId: UInt32, windowServerToken: WindowToken) -> Bool {
        guard let retryState = admissionRetryStateByWindowId[windowId], !retryState.exhausted else { return false }
        guard retryState.expectedToken.map({ $0 == windowServerToken }) ?? true else { return true }
        return retryAdmissionAfterFrameChangeRequiresEarlyReturn(windowId: windowId)
    }

    private func repairParkedWindowFrame(
        _ entry: WindowState,
        windowInfo: WindowServerInfo,
        controller: WMController
    ) -> Bool {
        guard let hiddenState = controller.workspaceManager.hiddenState(for: entry.token) else { return false }
        let observedFrame = ScreenCoordinateSpace.toAppKit(rect: windowInfo.frame)
        if hiddenState.workspaceInactive {
            controller.layoutRefreshController.repairWorkspaceInactivePark(for: entry, observedFrame: observedFrame)
        } else if let side = hiddenState.offscreenSide {
            controller.layoutRefreshController.repairLayoutTransientPark(
                for: entry,
                side: side,
                observedFrame: observedFrame
            )
        }
        return true
    }

    private func applyObservedFrameChange(
        _ entry: WindowState,
        focusedObservedFrame: CGRect?,
        controller: WMController
    ) {
        if entry.mode == .floating {
            if let observation = observedFloatingFrame(for: entry),
               !shouldSuppressFrameChangedRelayout(for: entry, observedFrame: observation.frame)
            {
                updateFloatingWindowGeometryAndMonitorMembership(
                    entry: entry,
                    frame: observation.frame,
                    sampledDisplay: observation.display
                )
            }
            return
        }

        guard entry.axRef != nil else { return }

        if shouldSuppressFrameChangedRelayout(
            for: entry,
            observedFrame: focusedObservedFrame
        ) {
            return
        }

        let suppressionObservedFrame = focusedObservedFrame
            ?? (controller.axManager.lastAppliedFrame(for: entry.windowId) == nil ? nil : observedFrame(for: entry))
        if suppressionObservedFrame != focusedObservedFrame,
           shouldSuppressFrameChangedRelayout(
               for: entry,
               observedFrame: suppressionObservedFrame
           )
        {
            return
        }

        controller.layoutRefreshController.requestRelayout(
            reason: .axWindowChanged,
            affectedWorkspaceIds: [entry.workspaceId]
        )
    }

    private func shouldSuppressFrameChangedRelayout(
        for entry: WindowState,
        observedFrame: CGRect?
    ) -> Bool {
        guard let controller else { return false }
        return controller.axManager.shouldSuppressFrameChangeRelayout(
            for: entry.windowId,
            observedFrame: observedFrame
        )
    }

    private func observedFrameForFocusedFrameChange(
        windowId: UInt32,
        windowServerToken: WindowToken?,
        resolvedToken: WindowToken?
    ) -> CGRect? {
        guard let controller else { return nil }
        guard let target = controller.workspaceManager.renderableFocusToken,
              let entry = controller.workspaceManager.entry(for: target)
        else { return nil }

        if let windowServerToken {
            guard windowServerToken == target else { return nil }
        } else {
            guard resolvedToken == target,
                  entry.mode == .floating
            else { return nil }
            if needsFocusedAXConfirmationForUnresolvedFrameChange(entry),
               focusedWindowToken(for: target.pid) != target
            {
                return nil
            }
        }

        guard controller.axManager.pendingFrameWrite(for: entry.windowId) == nil else { return nil }
        guard let frame = observedFrame(for: entry) else { return nil }
        return frame
    }

    private func needsFocusedAXConfirmationForUnresolvedFrameChange(_ entry: WindowState) -> Bool {
        guard let controller else { return true }
        return entry.layoutReason == .nativeFullscreen
            || controller.workspaceManager.nativeFullscreenRecord(for: entry.token) != nil
    }

    func observedFrame(for axRef: AXWindowRef) -> CGRect? {
        AXWindowService.framePreferFast(axRef)
            ?? (try? AXWindowService.frame(axRef))
    }

    func observedFrame(for entry: WindowState) -> CGRect? {
        if let observedFrame = frameObservations.observedFrame { return observedFrame(entry) }
        return entry.axRef.flatMap { observedFrame(for: $0) }
    }

    private func observedFloatingFrame(
        for entry: borrowing WindowState
    ) -> ScreenCoordinateSpace.FloatingFrameObservation? {
        if let observedFrame = frameObservations.observedFrame {
            guard let frame = observedFrame(entry) else { return nil }
            return .init(frame: frame, display: nil)
        }
        guard let axRef = entry.axRef else { return nil }
        return AXWindowService.floatingFrameObservation(axRef)
    }
}
