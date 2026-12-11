// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

enum ScratchpadSlideLanding {
    case park(LayoutRefreshController.WindowPositionPlan)
    case reveal(ScratchpadSlideReveal)

    var token: WindowToken {
        switch self {
        case let .park(plan): plan.entry.token
        case let .reveal(reveal): reveal.entry.token
        }
    }
}

struct ScratchpadSlideReveal {
    let entry: WindowState
    let axRef: AXWindowRef
    let transactionId: UInt64
    let targetFrame: CGRect
    let parkedFrame: CGRect
}

@MainActor
final class ScratchpadSlideController {
    typealias Book = ScratchpadSlideBook<ScratchpadSlideLanding>

    private weak var refresh: LayoutRefreshController?
    private(set) var book = Book()
    var now: () -> TimeInterval = { CACurrentMediaTime() }

    init(refresh: LayoutRefreshController) {
        self.refresh = refresh
    }

    var isIdle: Bool {
        book.isEmpty
    }

    var isEnabled: Bool {
        guard let controller = refresh?.controller else { return false }
        return controller.settings.slideScratchpads && controller.motionPolicy.animationsEnabled
    }

    func isSliding(_ windowId: Int) -> Bool {
        book.flight(for: windowId) != nil
    }

    func hasDisplayWork(_ displayId: CGDirectDisplayID) -> Bool {
        !book.isEmpty && book.hasFlights(onDisplay: displayId)
    }

    func park(
        _ plan: LayoutRefreshController.WindowPositionPlan,
        from currentFrame: CGRect,
        monitor: Monitor,
        animated: Bool
    ) -> Bool {
        let windowId = plan.entry.windowId
        let inFlight = book.flight(for: windowId)
        guard animated || inFlight != nil else { return false }
        let time = now()
        let from = inFlight?.frame(at: time) ?? currentFrame
        guard canSlide(plan.entry, from: from, to: plan.frame, monitor: monitor) else {
            abandon(windowId)
            return false
        }
        let superseded = book.start(
            windowId: windowId,
            route: .init(from: from.origin, to: plan.frame.origin, size: from.size, displayId: monitor.displayId),
            payload: .park(plan),
            at: time,
            config: motionConfig()
        )
        resolve(superseded, replacedBy: .park(plan))
        return true
    }

    func reveal(
        _ entry: WindowState,
        transactionId: UInt64,
        targetFrame: CGRect,
        monitor: Monitor,
        animated: Bool
    ) -> Bool {
        guard let refresh, let controller = refresh.controller, let axRef = entry.axRef else { return false }
        let windowId = entry.windowId
        let inFlight = book.flight(for: windowId)
        guard animated || inFlight != nil else { return false }
        let time = now()
        let from = inFlight?.frame(at: time)
            ?? refresh.fastFrame(for: entry.token, axRef: axRef)
            ?? controller.axManager.lastAppliedFrame(for: windowId)
        guard let from, canSlide(entry, from: from, to: targetFrame, monitor: monitor) else {
            abandon(windowId)
            return false
        }
        let parkedFrame = switch inFlight?.payload {
        case let .park(plan): plan.frame
        case let .reveal(reveal): reveal.parkedFrame
        case nil: from
        }
        let landing = ScratchpadSlideLanding.reveal(ScratchpadSlideReveal(
            entry: entry,
            axRef: axRef,
            transactionId: transactionId,
            targetFrame: targetFrame,
            parkedFrame: parkedFrame
        ))
        let superseded = book.start(
            windowId: windowId,
            route: .init(from: from.origin, to: targetFrame.origin, size: from.size, displayId: monitor.displayId),
            payload: landing,
            at: time,
            config: motionConfig()
        )
        resolve(superseded, replacedBy: landing)
        return true
    }

    func returnCancelledReveal(_ token: WindowToken) {
        guard let flight = book.flight(for: token.windowId),
              case let .reveal(reveal) = flight.payload,
              reveal.entry.token == token,
              let controller = refresh?.controller
        else { return }
        let entry = controller.workspaceManager.entry(for: token) ?? reveal.entry
        let plan = LayoutRefreshController.WindowPositionPlan(entry: entry, frame: reveal.parkedFrame)
        guard !isSuppressed(entry, controller: controller),
              let monitor = controller.workspaceManager.monitors.first(where: { $0.displayId == flight.displayId }),
              park(plan, from: flight.frame(at: now()), monitor: monitor, animated: true)
        else {
            book.remove(token.windowId)
            reassertPark(plan)
            return
        }
    }

    func abandon(_ windowId: Int) {
        guard let flight = book.remove(windowId) else { return }
        resolve(flight.payload, replacedBy: nil)
    }

    func settleAll() {
        for flight in book.removeAll() {
            land(flight)
        }
    }

    func settleFlights(onDisplay displayId: CGDirectDisplayID) {
        for flight in book.removeAll(onDisplay: displayId) {
            land(flight)
        }
    }

    func discardAll() {
        _ = book.removeAll()
    }

    func tick(displayId: CGDirectDisplayID, targetTime: TimeInterval) {
        guard hasDisplayWork(displayId), let controller = refresh?.controller else { return }
        guard isEnabled else {
            settleAll()
            return
        }
        validateFlights(onDisplay: displayId, controller: controller)
        let advance = book.advance(onDisplay: displayId, at: targetTime)
        move(advance.moves, controller: controller)
        for flight in advance.landed {
            land(flight)
        }
    }

    private func validateFlights(onDisplay displayId: CGDirectDisplayID, controller: WMController) {
        let visibleWorkspaceIds = controller.workspaceManager.visibleWorkspaceIds()
        let flights = book.flights.values.filter { $0.displayId == displayId }.sorted { $0.windowId < $1.windowId }
        for flight in flights {
            guard let entry = controller.workspaceManager.entry(for: flight.payload.token) else {
                book.remove(flight.windowId)
                continue
            }
            if isSuppressed(entry, controller: controller) {
                abandon(flight.windowId)
                continue
            }
            guard visibleWorkspaceIds.contains(entry.workspaceId),
                  controller.workspaceManager.monitors.contains(where: { $0.displayId == displayId })
            else {
                abandonAndPark(flight, entry: entry)
                continue
            }
            guard case let .reveal(reveal) = flight.payload else { continue }
            guard let transaction = refresh?.pendingRevealTransaction(for: flight.windowId),
                  transaction.id == reveal.transactionId
            else {
                returnCancelledReveal(entry.token)
                continue
            }
            if let groupId = transaction.revealGroupId, refresh?.revealGroups.contains(groupId) != true {
                refresh?.finalizePendingRevealTransactionFailure(
                    forWindowId: flight.windowId,
                    transactionId: reveal.transactionId
                )
                if case .reveal = book.flight(for: flight.windowId)?.payload {
                    returnCancelledReveal(entry.token)
                }
            }
        }
    }

    private func abandonAndPark(_ flight: Book.Flight, entry: WindowState) {
        let parkedFrame: CGRect = switch flight.payload {
        case let .park(plan): plan.frame
        case let .reveal(reveal): reveal.parkedFrame
        }
        abandon(flight.windowId)
        reassertPark(.init(entry: entry, frame: parkedFrame))
    }

    private func move(_ moves: [Book.Move], controller: WMController) {
        guard !moves.isEmpty else { return }
        var targets: [SkyLightPositionTarget] = []
        targets.reserveCapacity(moves.count)
        for move in moves {
            guard let entry = controller.workspaceManager.entry(forWindowId: move.windowId) else { continue }
            let size = book.flight(for: move.windowId)?.size ?? .zero
            targets.append(SkyLightPositionTarget(token: entry.token, frame: CGRect(origin: move.origin, size: size)))
        }
        guard !targets.isEmpty else { return }
        if controller.axManager.applyPositionsViaSkyLight(targets, allowInactive: true) == .submitted {
            for target in targets {
                controller.axManager.recordSkyLightMove(windowId: target.token.windowId, origin: target.frame.origin)
            }
        }
    }

    private func land(_ flight: Book.Flight) {
        switch flight.payload {
        case let .park(plan):
            reassertPark(plan)
        case let .reveal(reveal):
            landReveal(reveal)
        }
    }

    private func reassertPark(_ plan: LayoutRefreshController.WindowPositionPlan) {
        guard let refresh, let controller = refresh.controller,
              let entry = controller.workspaceManager.entry(for: plan.entry.token),
              controller.workspaceManager.hiddenState(for: entry.token)?.isScratchpad == true
        else { return }
        let current = LayoutRefreshController.WindowPositionPlan(entry: entry, frame: plan.frame)
        refresh.applyParkPositionPlans([current], movablePlans: [current], animationTick: false)
    }

    private func landReveal(_ reveal: ScratchpadSlideReveal) {
        guard let refresh, let controller = refresh.controller else { return }
        let windowId = reveal.entry.windowId
        guard refresh.pendingRevealTransactionId(forWindowId: windowId) == reveal.transactionId else {
            reassertPark(.init(entry: reveal.entry, frame: reveal.parkedFrame))
            return
        }
        refresh.refreshPendingRevealTransactionPlannedSeq(forWindowId: windowId, transactionId: reveal.transactionId)
        let frameEntry = [(pid: reveal.entry.pid, windowId: windowId)]
        controller.axManager.unsuppressFrameWrites(frameEntry)
        controller.axManager.forceApplyNextFrame(for: windowId)
        let transactionId = reveal.transactionId
        controller.axManager.applyFramesParallel(
            [.init(pid: reveal.entry.pid, window: reveal.axRef, frame: reveal.targetFrame)],
            terminalObserver: { [weak refresh] result in
                refresh?.completePendingRevealTransaction(with: result, transactionId: transactionId)
            }
        )
    }

    private func resolve(_ superseded: ScratchpadSlideLanding?, replacedBy replacement: ScratchpadSlideLanding?) {
        guard case let .reveal(reveal) = superseded, let refresh else { return }
        if case let .reveal(next) = replacement, next.transactionId == reveal.transactionId { return }
        guard refresh.pendingRevealTransactionId(forWindowId: reveal.entry.windowId) == reveal.transactionId
        else { return }
        refresh.finalizePendingRevealTransactionFailure(
            forWindowId: reveal.entry.windowId,
            transactionId: reveal.transactionId
        )
    }

    private func canSlide(_ entry: WindowState, from: CGRect, to: CGRect, monitor: Monitor) -> Bool {
        guard isEnabled, let refresh, let controller = refresh.controller,
              entry.axRef != nil,
              !isSuppressed(entry, controller: controller),
              hypot(to.minX - from.minX, to.minY - from.minY) >= 1,
              !ScratchpadSlidePath.crossesOtherDisplay(
                  from: from,
                  to: CGRect(origin: to.origin, size: from.size),
                  otherDisplays: controller.workspaceManager.monitors
                      .filter { $0.displayId != monitor.displayId }
                      .map(\.frame)
              )
        else { return false }
        return activateDisplayLink(for: monitor.displayId)
    }

    private func isSuppressed(_ entry: WindowState, controller: WMController) -> Bool {
        controller.workspaceManager.isWindowSuppressedByMacOS(entry.token)
            || controller.workspaceManager.isAppHidden(pid: entry.pid)
            || controller.isManagedWindowSuspendedForNativeFullscreen(entry.token)
    }

    private func activateDisplayLink(for displayId: CGDirectDisplayID) -> Bool {
        guard let refresh else { return false }
        if refresh.displayLinkActivationForTests?(displayId) == true { return true }
        if refresh.layoutState.displayLinksByDisplay[displayId] != nil { return true }
        guard let link = refresh.getOrCreateDisplayLink(for: displayId) else { return false }
        link.add(to: .main, forMode: .common)
        return true
    }

    private func motionConfig() -> CubicConfig {
        refresh?.controller?.motionPolicy.snapshot().scaled(ScratchpadSlideMotion.config) ?? ScratchpadSlideMotion
            .config
    }
}
