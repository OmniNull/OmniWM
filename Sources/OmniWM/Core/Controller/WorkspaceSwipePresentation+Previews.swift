// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WorkspaceSwipePresentation {
    private var allPreviews: [WorkspaceSwipePreview] {
        Array(previews.values) + (unclaimedPreview.map { [$0] } ?? [])
    }

    func cancelFlights(onDisplay displayId: CGDirectDisplayID, reason: String) {
        if pendingFlight?.preparation.monitor.displayId == displayId { pendingFlight = nil }
        for flight in Array(flights.values) where flight.preparation.monitor.displayId == displayId {
            cancel(flight, reason: reason, settlingFocus: false)
        }
        forgetNewestGesture(onDisplay: displayId)
        for monitorId in previews.keys where monitorId.displayId == displayId {
            previews.removeValue(forKey: monitorId)?.release()
        }
    }

    func windowRemoved(_ token: WindowToken) {
        for preview in allPreviews {
            preview.remove(token: token)
        }
    }

    func syncAvailability() {
        guard let controller else { return }
        let swipes = controller.settings.gestures.workspaceSwipeEnabled
        if !swipes { pendingFlight = nil }
        let slides = controller.settings.slideWorkspaceSwitchesUntracked
        for flight in Array(flights.values) where !(flight.isKeyboard ? slides : swipes) {
            cancel(flight, reason: "disabled", settlingFocus: false)
        }
        guard !allPreviews.isEmpty, !controller.motionPolicy.animationsEnabled || !(swipes || slides) else { return }
        cancelAll(reason: "disabled")
        for preview in allPreviews {
            preview.release()
        }
        previews.removeAll()
        unclaimedPreview = nil
    }

    func previewSurface(_ controller: WMController, for monitorId: Monitor.ID) -> WorkspaceSwipePreview {
        if let preview = previews[monitorId] { return preview }
        let preview = unclaimedPreview ?? previewFactory?(controller)
            ?? WorkspaceSwipePreview(ownedWindowRegistry: controller.ownedWindowRegistry)
        unclaimedPreview = nil
        previews[monitorId] = preview
        return preview
    }

    func awaitPreview(_ preview: WorkspaceSwipePreview, for flight: Flight) {
        guard preview.isWarming || preview.sourceSnapshotTask != nil else {
            trace("fallback-preview-unavailable")
            return
        }
        pendingFlight = flight
        preview.onFrameAvailable = { [weak self, weak flight] in
            guard let self, let flight, pendingFlight === flight else { return }
            startPendingFlight(flight)
        }
    }

    private func startPendingFlight(_ flight: Flight) {
        let monitorId = flight.preparation.monitor.id
        guard let controller, controller.motionPolicy.animationsEnabled, flights[monitorId] == nil,
              let preview = previews[monitorId], currentPreparation()?.monitor.id == monitorId,
              participantsAreCurrent(flight)
        else {
            pendingFlight = nil
            return
        }
        guard show(preview, for: flight) else { return }
        startTracking(flight, after: nil, controller: controller)
    }

    func present(_ flight: Flight, at timestamp: TimeInterval) {
        flight.progress = flight.motion.progress(at: timestamp)
        flight.carried = flight.carry?(timestamp) ?? .zero
        if flight.carried == .zero { flight.carry = nil }
        previews[flight.preparation.monitor.id]?.update(
            sourceOffset: flight.offset(destination: false),
            destinationOffset: flight.offset(destination: true)
        )
    }

    func trace(_ action: String, progress: Double = 0, flightSerial: Int? = nil) {
        guard TrackpadScrollTrace.shared.isActive else { return }
        TrackpadScrollTrace.record(.workspacePresentation(
            renderer: "preview",
            action: action,
            progress: progress,
            velocity: flight?.motion.velocity(at: mediaTimeProvider()),
            target: flight?.motion.target,
            flightSerial: flightSerial
        ))
    }
}
