// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMExternalClaims

struct ClaimedWindows: ~Copyable {
    enum Admission { case ordinary, held, evaluate }

    @MainActor
    borrowing func admission(for token: WindowToken, axRef: borrowing AXWindowRef) -> Admission {
        if let binding = bindings[token] {
            return binding.ref?.element === axRef.element ? .held : .evaluate
        }
        if ownerPIDs.contains(token.pid) || requested.contains(token) || released[token] != nil { return .evaluate }
        return .ordinary
    }

    borrowing func frameState(for id: UInt32) -> State? {
        guard let token = byID[id], let binding = bindings[token] else { return nil }
        return binding.state
    }

    struct Hint {
        let workspace: WorkspaceDescriptor.ID
        let mode: TrackedWindowMode
    }

    enum State { case reserved, draining, waitingForFrame, settled, returning }

    struct Binding {
        var ref: AXWindowRef?
        var hint: Hint?
        var target: CGPoint?
        var state: State = .reserved
        var provisionalRevision: UInt64?
        var expiry: Task<Void, Never>?
    }

    var bindings: [WindowToken: Binding] = [:]
    var byID: [UInt32: WindowToken] = [:]
    var requested: Set<WindowToken> = []
    var retired: [WindowToken: Set<UUID>] = [:]
    struct OwnerBinding {
        let instance: ClaimProcess?
    }

    var owners: [ClaimReservationKey: OwnerBinding] = [:]
    var ownerPIDs: Set<pid_t> = []
    var released: [WindowToken: AXWindowRef] = [:]
}

extension ClaimedWindow {
    var token: WindowToken {
        WindowToken(pid: ownerPID, windowId: Int(id))
    }

    var resource: ClaimSkip.Resource {
        .window(id: id, ownerPID: ownerPID)
    }
}

extension ExternalClaims {
    func updateOwners(_ snapshot: ClaimSnapshot, outcomes: inout ClaimOutcomes) {
        var next: [ClaimReservationKey: ClaimedWindows.OwnerBinding] = [:]
        var instances: [pid_t: ClaimProcess] = [:]
        windows.ownerPIDs.removeAll(keepingCapacity: true)
        for producer in snapshot.producers {
            for owner in producer.ownerReservations {
                let key = ClaimReservationKey(producer: producer.producerID, token: owner.token)
                let instance = instances[owner.ownerPID] ?? platform.process(owner.ownerPID)
                instances[owner.ownerPID] = instance
                let binding = windows.owners[key] ?? .init(instance: instance)
                next[key] = binding
                guard let instance, binding.instance == instance else {
                    outcomes.refuse(key.producer, .reservation(token: key.token), "ownerInstanceUnavailable")
                    continue
                }
                windows.ownerPIDs.insert(owner.ownerPID)
            }
        }
        windows.owners = next
    }

    func hasOwner(_ pid: pid_t) -> Bool {
        guard windows.ownerPIDs.contains(pid), let instance = platform.process(pid) else { return false }
        return windows.owners.values.contains { $0.instance == instance }
    }

    private func updateRequests(_ snapshot: ClaimSnapshot) -> Set<UInt32> {
        windows.requested.removeAll(keepingCapacity: true)
        var ids: Set<UInt32> = []
        for producer in snapshot.producers {
            for window in producer.windows {
                windows.requested.insert(window.token)
                ids.insert(window.id)
            }
        }
        if !windows.retired.isEmpty {
            var remaining: [WindowToken: Set<UUID>] = [:]
            for producer in snapshot.producers {
                for window in producer.windows
                    where windows.retired[window.token]?.contains(producer.producerID) == true
                {
                    remaining[window.token, default: []].insert(producer.producerID)
                }
            }
            windows.retired = remaining
        }
        return ids
    }

    func prepareWindows(
        _ snapshot: ClaimSnapshot, controller: WMController, outcomes: inout ClaimOutcomes
    ) -> Set<WindowToken> {
        let ids = updateRequests(snapshot)
        guard !ids.isEmpty else { return [] }
        guard let inventory = platform.inventory(ids) else {
            for producer in snapshot.producers where !producer.windows.isEmpty {
                outcomes.pending.insert(producer.producerID)
            }
            return []
        }
        var transfers: Set<WindowToken> = []
        for producer in snapshot.producers {
            for window in producer.windows {
                let token = window.token
                let retired = windows.retired[token]?.contains(producer.producerID) == true
                if retired || inventory[window.id]?.pid != token.pid {
                    windows.retired[token, default: []].insert(producer.producerID)
                    outcomes.refuse(producer.producerID, window.resource, "windowNotPresent")
                    continue
                }
                if transfers.contains(token) { continue }
                if prepareTransfer(token, controller: controller) {
                    transfers.insert(token)
                }
            }
        }
        return transfers
    }

    private func prepareTransfer(_ token: WindowToken, controller: WMController) -> Bool {
        let id = UInt32(token.windowId)
        let entry = controller.workspaceManager.entry(for: token)
        let ref = entry?.axRef ?? platform.resolve(id, token.pid)
        if let existing = windows.bindings[token]?.ref, let ref, !sameAXWindowIdentity(existing, ref) {
            retire(token)
            return false
        }
        if windows.bindings[token] == nil { hold(token, ref: ref, provisional: false) }
        guard var binding = windows.bindings[token] else { return false }
        if entry == nil, ref == nil {
            windows.bindings[token]?.state = .waitingForFrame
            return false
        }
        guard binding.state != .settled || entry != nil, let bound = binding.ref ?? ref else { return false }
        binding.expiry?.cancel()
        binding.expiry = nil
        binding.provisionalRevision = nil
        binding.ref = bound
        if let entry {
            binding.hint = .init(workspace: entry.workspaceId, mode: entry.mode)
        }
        let manager = controller.axManager
        if !manager.hasDeferredPark(for: token.windowId),
           let park = manager.pendingParkFrameRequest(for: token.windowId),
           park.pid == token.pid
        {
            binding.target = park.frame.origin
        } else if let origin = manager.skyLightLivePosition(for: token.windowId) {
            binding.target = origin
        }
        binding.state = .draining
        windows.bindings[token] = binding
        let handler = controller.axEventHandler
        handler.cancelQueuedWindowCreation(windowId: id)
        handler.cancelCreatedWindowRetry(windowId: token.windowId)
        handler.discardDeferredReplacementProtection(windowId: id)
        handler.discardCreatePlacementContext(for: token.windowId)
        controller.layoutRefreshController.cancelClosingAnimation(for: token)
        AppAXContextRegistry.contexts[token.pid]?.cancelExternalWindowWork(token.windowId)
        if let entry, let current = entry.axRef, sameAXWindowIdentity(current, bound) {
            handler.transferManagedWindow(entry, controller: controller)
        }
        return true
    }

    func finishDecisions(_ next: ClaimSnapshot, outcomes: inout ClaimOutcomes) {
        for producer in next.producers {
            for window in producer.windows {
                if outcomes.skipped[producer.producerID]?.contains(where: { $0.resource == window.resource }) == true {
                    continue
                }
                switch windows.bindings[window.token]?.state {
                case .settled: continue
                default: outcomes.pending.insert(producer.producerID)
                }
            }
        }
    }

    func hold(_ token: WindowToken, ref: AXWindowRef?, provisional: Bool) {
        let id = UInt32(token.windowId)
        if let previous = windows.byID[id], previous != token { retire(previous) }
        windows.byID[id] = token
        var binding = ClaimedWindows.Binding(ref: ref)
        if provisional, let revision = snapshot?.revision {
            binding.provisionalRevision = revision
            binding.expiry = Task { [weak self, wait = platform.wait] in
                do { try await wait(ClaimWire.provisionalHoldLimit) } catch { return }
                guard !Task.isCancelled, let self,
                      self.windows.bindings[token]?.provisionalRevision == revision else { return }
                self.windows.bindings[token]?.provisionalRevision = nil
                self.requestApplication()
            }
        }
        windows.bindings[token] = binding
        if windows.released.removeValue(forKey: token) == nil {
            controller?.axEventHandler.retainPreparedWindowSubscription(id)
        }
    }

    func retire(_ token: WindowToken) {
        if windows.requested.contains(token), let snapshot {
            for producer in snapshot.producers where producer.windows.contains(where: { $0.token == token }) {
                windows.retired[token, default: []].insert(producer.producerID)
            }
        }
        windows.bindings.removeValue(forKey: token)?.expiry?.cancel()
        windows.released[token] = nil
        let id = UInt32(token.windowId)
        if windows.byID[id] == token {
            windows.byID[id] = nil
            controller?.axEventHandler.releasePreparedWindowSubscription(id)
        }
    }
}
