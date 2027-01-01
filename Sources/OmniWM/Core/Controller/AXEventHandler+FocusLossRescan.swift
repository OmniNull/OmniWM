// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct FocusLossRescans {
    enum Trigger: Hashable {
        case firstFrame(Int)
        case scrollEnd(WorkspaceDescriptor.ID)
    }

    struct Held {
        var appPIDs: Set<pid_t>
        let deadline: Task<Void, Never>
    }

    var previouslyFocusedToken: WindowToken?
    var held: [Trigger: Held] = [:]
    var sleeper: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
}

extension AXEventHandler {
    static var focusLossRescanDeadline: Duration {
        stabilizationRetryDelay * (createdWindowRetryLimit + 1)
    }

    var previouslyFocusedManagedToken: WindowToken? {
        get { focusLossRescans.previouslyFocusedToken }
        set { focusLossRescans.previouslyFocusedToken = newValue }
    }

    func untrackedFocusWindowId(_ facts: ActivationFacts) -> Int? {
        guard let windowId = facts.focusedWindow?.axRef.windowId,
              controller?.workspaceManager.entry(forWindowId: windowId) == nil
        else { return nil }
        return windowId
    }

    func rescanAppThatLostFocus(newFocusWindowId: Int? = nil) {
        guard let controller else { return }
        let focusedToken = controller.workspaceManager.nativeManagedFocusToken
        guard focusedToken != nil || controller.workspaceManager.externalFocusToken != nil else { return }
        defer { previouslyFocusedManagedToken = focusedToken }
        guard let previousToken = previouslyFocusedManagedToken,
              previousToken != focusedToken,
              let previousWorkspaceId = controller.workspaceManager.workspace(for: previousToken)
        else { return }
        if let newFocusWindowId, awaitsFirstFrame(windowId: newFocusWindowId, controller: controller) {
            holdFocusLossRescan(of: previousToken.pid, until: .firstFrame(newFocusWindowId))
        } else if let focusedToken,
                  controller.niriLayoutHandler.hasScrollAnimation(for: previousWorkspaceId),
                  controller.workspaceManager.animationDriver.hasMotion(in: previousWorkspaceId),
                  controller.workspaceManager.workspace(for: focusedToken) == previousWorkspaceId
        {
            holdFocusLossRescan(of: previousToken.pid, until: .scrollEnd(previousWorkspaceId))
        } else {
            requestTargetedFullRescan(for: [previousToken.pid])
        }
    }

    func releaseFocusLossRescan(windowId: Int) {
        releaseFocusLossRescan(.firstFrame(windowId))
    }

    func releaseFocusLossRescan(_ trigger: FocusLossRescans.Trigger) {
        guard let held = focusLossRescans.held.removeValue(forKey: trigger) else { return }
        held.deadline.cancel()
        requestTargetedFullRescan(for: held.appPIDs)
    }

    func cancelFocusLossRescans() {
        for held in focusLossRescans.held.values { held.deadline.cancel() }
        focusLossRescans.held.removeAll()
    }

    private func awaitsFirstFrame(windowId: Int, controller: WMController) -> Bool {
        if let entry = controller.workspaceManager.entry(forWindowId: windowId) { return entry.mode == .tiling }
        guard let id = UInt32(exactly: windowId), let retry = admissionRetryStateByWindowId[id] else { return false }
        return !retry.exhausted
    }

    private func holdFocusLossRescan(of pid: pid_t, until trigger: FocusLossRescans.Trigger) {
        if focusLossRescans.held[trigger] != nil {
            focusLossRescans.held[trigger]?.appPIDs.insert(pid)
            return
        }
        let sleeper = focusLossRescans.sleeper
        let deadline = Task { @MainActor [weak self] in
            do { try await sleeper(Self.focusLossRescanDeadline) } catch { return }
            guard !Task.isCancelled else { return }
            self?.releaseFocusLossRescan(trigger)
        }
        focusLossRescans.held[trigger] = .init(appPIDs: [pid], deadline: deadline)
    }
}
