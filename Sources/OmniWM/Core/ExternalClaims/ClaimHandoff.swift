// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMExternalClaims

extension ExternalClaims {
    private func finishFocus(_ controller: WMController) async {
        await withCheckedContinuation { continuation in
            controller.windowFocusOperations.afterSubmittedFocus { continuation.resume() }
        }
    }

    private func drainWrites(_ tokens: Set<WindowToken>, controller: WMController) async {
        let contexts = AppAXContextRegistry.contexts
        await finishFocus(controller)
        if tokens.count == 1, let token = tokens.first {
            if let worker = contexts[token.pid] {
                await drain(worker, pid: token.pid, tokens: tokens)
            }
            return
        }
        for pid in Set(tokens.lazy.map(\.pid)) {
            if let worker = contexts[pid] { await drain(worker, pid: pid, tokens: tokens) }
        }
    }

    private func drain(_ worker: AppAXContext, pid: pid_t, tokens: Set<WindowToken>) async {
        do {
            try await worker.finishExternalWindowWork()
            guard AppAXContextRegistry.contexts[pid] === worker else { throw CancellationError() }
        } catch {
            for token in tokens where token.pid == pid { windows.bindings[token]?.state = .waitingForFrame }
        }
    }

    func settle(_ tokens: Set<WindowToken>, controller: WMController) async {
        await drainWrites(tokens, controller: controller)
        let refresh = controller.layoutRefreshController
        while let task = refresh.layoutState.activeRefreshTask ?? refresh.layoutState.pendingDebounceTask {
            guard !stopping, !Task.isCancelled else { return }
            await task.value
        }
        guard !stopping else { return }
        if controller.hasStartedServices {
            guard refresh.layoutState.activeRefresh == nil, refresh.layoutState.pendingRefresh == nil else {
                for token in tokens { windows.bindings[token]?.state = .waitingForFrame }
                return
            }
            controller.surfaceReconciler.noteWorldChanged()
            controller.surfaceReconciler.reconcileNow()
            controller.windowSwitcherControllerStorage?.refreshWindows()
        }
        await confirmTransfers(tokens, controller: controller)
    }

    private func confirmTransfers(_ tokens: Set<WindowToken>, controller: WMController) async {
        let inventory: [UInt32: WindowServerInfo]?
        do {
            inventory = try await platform.settledInventory(Set(tokens.lazy.map { UInt32($0.windowId) }))
        } catch {
            for token in tokens { windows.bindings[token]?.state = .waitingForFrame }
            return
        }
        guard !stopping, !Task.isCancelled else { return }
        for token in tokens where windows.bindings[token]?.state == .draining {
            guard let info = inventory?[UInt32(token.windowId)], info.pid == token.pid,
                  !SkyLight.shared.isTransactionScopeActive,
                  controller.workspaceManager.entry(for: token) == nil,
                  !controller.axManager.hasOutstandingFrameWrite(for: token)
            else {
                windows.bindings[token]?.state = .waitingForFrame
                continue
            }
            let target = windows.bindings[token]?.target
            let settled = target.map { Self.reached($0, frame: info.frame) } ?? true
            windows.bindings[token]?.state = settled ? .settled : .waitingForFrame
        }
    }

    static func reached(_ target: CGPoint, frame: CGRect) -> Bool {
        let observed = ScreenCoordinateSpace.toAppKit(rect: frame)
        return AXFrameObservationDisposition.matches(observed, CGRect(origin: target, size: observed.size))
    }

    func releaseWithdrawn(_ controller: WMController) {
        for token in windows.bindings.keys.filter({ !windows.requested.contains($0) }) {
            guard let binding = windows.bindings[token] else { continue }
            if binding.state == .reserved {
                if hasOwner(token.pid) {
                    windows.bindings[token]?.expiry?.cancel()
                    windows.bindings[token]?.provisionalRevision = nil
                    continue
                }
                if let revision = binding.provisionalRevision, revision == snapshot?.revision { continue }
            }
            returnWindow(token, binding: binding, controller: controller)
        }
    }

    func releaseAll(_ controller: WMController) {
        windows.requested = []
        windows.ownerPIDs = []
        let bindings = windows.bindings
        windows.bindings = [:]
        for (token, binding) in bindings {
            if stopping, !controller.hasStartedServices {
                binding.expiry?.cancel()
            } else {
                returnWindow(token, binding: binding, controller: controller)
            }
        }
        controller.axEventHandler.releasePreparedWindowSubscriptions(Array(windows.byID.keys))
        windows = ClaimedWindows()
    }

    func returnWindow(_ token: WindowToken, binding: ClaimedWindows.Binding, controller: WMController) {
        binding.expiry?.cancel()
        let id = UInt32(token.windowId)
        guard let info = platform.inventory([id])?[id],
              info.pid == token.pid, let ref = platform.resolve(id, token.pid),
              binding.ref.map({ sameAXWindowIdentity($0, ref) }) ?? true
        else {
            retire(token)
            if controller.hasStartedServices { controller.axEventHandler.requestTargetedFullRescan(for: [token.pid]) }
            return
        }
        let canWait = installed && binding.state != .reserved
        if canWait, info.frame.isEmpty || isOnClaimedScreen(info.frame)
            || controller.axEventHandler.unmanagedDisplays.contains(info.frame, fallbackAppKitFrame: nil)
        {
            windows.bindings[token]?.state = .returning
            return
        }
        windows.bindings[token] = nil
        windows.released[token] = ref
        let handler = controller.axEventHandler
        let outcome = handler.prepareCreateCandidate(
            windowId: id, windowInfo: info, fallbackToken: token, fallbackAXRef: ref, placementOrigin: .discovery
        )
        if case var .prepared(candidate) = outcome {
            if let hint = binding.hint, controller.workspaceManager.descriptor(for: hint.workspace) != nil,
               candidate.scratchpadAdmission == nil
            {
                candidate.replacementMetadata.workspaceId = hint.workspace
                if hint.mode == .floating || candidate.replacementMetadata.readOnlyAdmissionFrame == nil {
                    candidate.replacementMetadata.mode = hint.mode
                }
            }
            handler.trackPreparedCreate(candidate)
            if binding.state != .reserved || !installed { retire(token) }
        } else if case .pending = outcome {
            handler.requestTargetedFullRescan(for: [token.pid])
        } else if canWait, case .ignored(_, .externallyHeld) = outcome {
            windows.released[token] = nil
            windows.bindings[token] = binding
            windows.bindings[token]?.state = .returning
        }
    }
}
