// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

extension NiriEdgePictures {
    func hasReadyStill(_ token: WindowToken, in workspaceId: WorkspaceDescriptor.ID, on monitor: LayoutMonitorSnapshot)
        -> Bool
    {
        guard readyTokens.contains(token), let index = capturedPictures.index(forKey: token) else { return false }
        let key = capturedPictures.values[index].key
        return key.workspaceId == workspaceId && key.displayId == monitor.displayId
            && key.displayFrame == monitor.frame && key.scale == monitor.scale
    }

    func readyTokens(in workspaceId: WorkspaceDescriptor.ID, on monitor: NiriMonitor) -> Set<WindowToken> {
        readyTokens.filter { token in
            guard let key = capturedPictures[token]?.key else { return false }
            return key.workspaceId == workspaceId && key.displayId == monitor.displayId
                && key.displayFrame == monitor.frame && key.scale == monitor.scale
        }
    }

    func needsMotionPreparation(in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        warmStates[workspaceId]?.isMoving != true
    }

    func preparePictures(
        _ plan: WorkspaceLayoutPlan, enabled: Bool, checkingSizesWith axManager: () -> AXManager? = { nil }
    ) {
        guard enabled else {
            releaseWorkspaceCaptures(plan.workspaceId)
            return
        }
        guard !plan.isInteractiveResize, let preparation = plan.diff.picturePreparation else { return }
        var state = warmStates[plan.workspaceId] ?? NiriPictureWarmState()
        if preparation.isSettled {
            state.isMoving = false
            state.capturedThisMotion.removeAll(keepingCapacity: true)
            state.warmCandidates = Set(preparation.warmCandidates.keys)
            state.motionCandidates.removeAll(keepingCapacity: true)
            warmStates[plan.workspaceId] = state
            if !isUnderMemoryPressure { prepareSettledPictures(preparation, plan: plan, checkingSizesWith: axManager) }
        } else {
            state.isMoving = true
            state.motionCandidates.formUnion(preparation.motionCandidates.keys)
            let fresh = preparation.motionCandidates.filter { state.capturedThisMotion.insert($0.key).inserted }
            warmStates[plan.workspaceId] = state
            for (token, size) in fresh {
                requestPicture(token, key: NiriPictureCaptureKey(plan: plan, size: size), refresh: true)
            }
        }
        discardUnusedCaptures(in: plan.workspaceId)
    }

    private func prepareSettledPictures(
        _ preparation: NiriPicturePreparation, plan: WorkspaceLayoutPlan, checkingSizesWith axManager: () -> AXManager?
    ) {
        prepareSpareSurfaces()
        for (token, size) in preparation.warmCandidates {
            guard isCaptureEligible(token) else { remove(token)
                continue
            }
            let key = NiriPictureCaptureKey(plan: plan, size: size)
            guard capturedPictures[token]?.key != key else { continue }
            if let change = plan.diff.frameChanges
                .first(where: { $0.token == token && $0.components.contains(.size) }),
               !hasVerifiedCaptureSize(token, change.frame, using: axManager())
            {
                discardCapture(token)
                pendingCaptures[token] = NiriPendingPictureCapture(key: key, targetFrame: change.applicationFrame)
            } else {
                requestPicture(token, key: key)
            }
        }
    }

    private func hasVerifiedCaptureSize(_ token: WindowToken, _ target: CGRect, using axManager: AXManager?) -> Bool {
        guard let axManager,
              axManager.animationFrameComponents(for: token.windowId, targetFrame: target) == .position
        else { return false }
        return !axManager.hasOutstandingFrameWrite(for: token)
    }

    func updatePendingCapture(for change: LayoutFrameChange, in workspaceId: WorkspaceDescriptor.ID) {
        guard let pending = pendingCaptures[change.token], pending.key.workspaceId == workspaceId else { return }
        guard isCaptureEligible(change.token) else {
            remove(change.token)
            return
        }
        if change.components.contains(.size) {
            let target = change.applicationFrame
            if pending.targetFrame != target {
                pendingCaptures[change.token] = NiriPendingPictureCapture(key: pending.key, targetFrame: target)
            }
        } else {
            requestPicture(change.token, key: pending.key)
        }
    }

    func preparePicture(_ token: WindowToken, picture: Picture, plan: WorkspaceLayoutPlan) {
        guard isCaptureEligible(token) else { remove(token)
            return
        }
        if let captured = capturedPictures[token],
           captured.key.workspaceId == picture.workspaceId, captured.key.displayId == picture.displayId,
           captured.key.displayFrame == picture.displayFrame, captured.key.scale == plan.monitor.scale
        {
            picture.acceptStill(captured.image)
            present(token, picture: picture)
            if captured.image == nil, captured.task == nil { scheduleMissingStillRetry(token, key: captured.key) }
            return
        }
        let size = plan.diff.picturePreparation?.motionCandidates[token]
            ?? plan.diff.picturePreparation?.warmCandidates[token] ?? picture.geometry.frame.size
        let key = NiriPictureCaptureKey(plan: plan, size: size)
        requestPicture(token, key: key)
        if capturedPictures[token]?.task == nil {
            scheduleMissingStillRetry(token, key: key)
        }
    }

    func requestPicture(_ token: WindowToken, key: NiriPictureCaptureKey, refresh: Bool = false) {
        guard isCaptureEligible(token) else { remove(token)
            return
        }
        let previous = capturedPictures[token]
        if previous?.key == key, !refresh || previous?.task != nil { return }
        previous?.task?.cancel()
        let captured = NiriCapturedPicture(
            key: key, image: previous?.key.hasSameContext(as: key) == true ? previous?.image : nil
        )
        capturedPictures[token] = captured
        pendingCaptures[token] = nil
        if captured.image == nil { readyTokens.remove(token) }
        captured.task = capture(token) { [weak self, weak captured] image in
            guard let self, let captured, capturedPictures[token] === captured else { return }
            captured.task = nil
            guard isCaptureEligible(token) else { return }
            guard let image else {
                if captured.image == nil { scheduleMissingStillRetry(token, key: key) }
                return
            }
            captured.image = image
            readyTokens.insert(token)
            guard let picture = pictures[token], picture.workspaceId == key.workspaceId,
                  picture.displayId == key.displayId, picture.displayFrame == key.displayFrame,
                  picture.scale == key.scale
            else { return }
            picture.captureRetry?.cancel()
            picture.captureRetry = nil
            picture.acceptStill(image)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            present(token, picture: picture)
            CATransaction.commit()
        }
        if let image = captured.image, let picture = pictures[token], picture.content?.image !== image {
            picture.acceptStill(image)
            present(token, picture: picture)
        }
    }

    private func scheduleMissingStillRetry(_ token: WindowToken, key: NiriPictureCaptureKey) {
        guard let picture = pictures[token],
              picture.workspaceId == key.workspaceId, picture.displayId == key.displayId,
              picture.displayFrame == key.displayFrame, picture.scale == key.scale,
              picture.content == nil, picture.revealFrame == nil, picture.captureRetry == nil,
              !isUnderMemoryPressure, picture.stillRetriesScheduled < Self.stillRetryDelays.count
        else { return }
        let delay = Self.stillRetryDelays[picture.stillRetriesScheduled]
        picture.stillRetriesScheduled += 1
        let attempt = picture.stillRetriesScheduled
        picture.captureRetry = scheduleStillRetry(delay) { [weak self, weak picture] in
            guard let self, let picture, pictures[token] === picture,
                  picture.captureRetry != nil, picture.stillRetriesScheduled == attempt else { return }
            picture.captureRetry = nil
            guard picture.content == nil, picture.revealFrame == nil, !isUnderMemoryPressure,
                  capturedPictures[token]?.task == nil, isCaptureEligible(token) else { return }
            requestPicture(token, key: key, refresh: true)
        }
    }

    func finishPendingCapture(_ token: WindowToken, targetFrame: CGRect, applied: Bool) {
        guard let pending = pendingCaptures[token], pending.targetFrame == targetFrame else { return }
        pendingCaptures[token] = nil
        guard warmStates[pending.key.workspaceId]?.warmCandidates.contains(token) == true else { return }
        if applied, !isUnderMemoryPressure {
            requestPicture(token, key: pending.key)
        } else if !applied {
            discardCapture(token)
            capturedPictures[token] = NiriCapturedPicture(key: pending.key)
        }
    }

    func retirePicture(_ token: WindowToken) {
        guard let picture = pictures.removeValue(forKey: token) else { return }
        clearReveal(picture)
        picture.captureRetry?.cancel()
        picture.stream?.stop()
        if let surface = picture.surface {
            surface.observeVisibility(nil)
            surface.hide()
            spareSurfaces.append(surface)
            onPresentationEvent(.mountedOrRemoved)
        }
        if !retainsCapture(token, in: picture.workspaceId) { discardCapture(token) }
        reconcileLiveStreams()
    }

    private func prepareSpareSurfaces() {
        let capacity = trimSpareSurfaces()
        while spareSurfaces.count < capacity { spareSurfaces.append(makeSurface()) }
    }

    @discardableResult
    func trimSpareSurfaces() -> Int {
        let capacity = warmStates.values.reduce(0) { $0 + $1.warmCandidates.count }
        while spareSurfaces.count > capacity { spareSurfaces.removeLast().destroy() }
        return capacity
    }

    func retainsCapture(_ token: WindowToken, in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        guard let state = warmStates[workspaceId] else { return false }
        return state.warmCandidates.contains(token) || state.motionCandidates.contains(token)
    }

    func discardCapture(_ token: WindowToken) {
        capturedPictures.removeValue(forKey: token)?.task?.cancel()
        readyTokens.remove(token)
    }

    func discardUnusedCaptures(in workspaceId: WorkspaceDescriptor.ID) {
        for (token, captured) in capturedPictures
            where captured.key.workspaceId == workspaceId && pictures[token] == nil
            && !retainsCapture(token, in: workspaceId)
        { discardCapture(token) }
        for (token, pending) in pendingCaptures
            where pending.key.workspaceId == workspaceId && !retainsCapture(token, in: workspaceId)
        { pendingCaptures[token] = nil }
    }

    func releaseWorkspaceCaptures(_ workspaceId: WorkspaceDescriptor.ID) {
        let released = warmStates.removeValue(forKey: workspaceId) != nil
        for (token, captured) in capturedPictures
            where captured.key.workspaceId == workspaceId { discardCapture(token) }
        for (token, pending) in pendingCaptures
            where pending.key.workspaceId == workspaceId { pendingCaptures[token] = nil }
        if released { trimSpareSurfaces() }
    }

    func handleMemoryPressure(_ underPressure: Bool) {
        isUnderMemoryPressure = underPressure
        reconcileLiveStreams()
        guard underPressure else { return }
        for surface in spareSurfaces { surface.destroy() }
        spareSurfaces.removeAll()
        for token in capturedPictures.keys where pictures[token]?.content == nil { discardCapture(token) }
        for token in pendingCaptures.keys where pictures[token]?.content == nil { pendingCaptures[token] = nil }
    }
}
