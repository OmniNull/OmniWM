// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation

extension AXEventHandler.LifecycleQueries {
    mutating func nextReadyQuery() -> AXEventHandler.LifecycleQuery? {
        guard !pending.isEmpty else { return nil }
        guard !destructionProbes.isEmpty else { return pending.removeFirst() }

        var waitingWindows = Set<UInt32>()
        for index in pending.indices {
            let query = pending[index]
            guard destructionProbes[query.windowId] == nil, !waitingWindows.contains(query.windowId) else { continue }
            if case .spaceDestroyed = query.kind, let pid = query.destructionIdentity?.token?.pid,
               destructionProbes.values.contains(where: { $0.request.destructionIdentity?.token?.pid == pid })
            {
                waitingWindows.insert(query.windowId)
                continue
            }
            return pending.remove(at: index)
        }
        return nil
    }

    @MainActor
    static func probeAXElement(
        _ axRef: AXWindowRef,
        on worker: Thread?,
        setTimeout: @escaping @Sendable (AXWindowRef, Float) -> AXError = {
            AXUIElementSetMessagingTimeout($0.element, $1)
        },
        readRole: @escaping @Sendable (AXWindowRef) -> AXError = { axRef in
            var role: CFTypeRef?
            return AXUIElementCopyAttributeValue(axRef.element, kAXRoleAttribute as CFString, &role)
        }
    ) async -> Bool {
        guard let worker else { return false }
        return (try? await worker.runInLoop(timeout: .seconds(AXManager.perAppTimeout)) { job in
            let timeoutResult = setTimeout(axRef, Float(AXManager.perAppTimeout))
            guard timeoutResult == .success else { return timeoutResult == .invalidUIElement }
            defer { _ = setTimeout(axRef, 0) }
            try job.checkCancellation()
            return readRole(axRef) == .invalidUIElement
        }) ?? false
    }
}

extension AXEventHandler {
    // Some apps (WhatsApp) keep a closed window alive, ordered out, in the WindowServer and
    // post `closed` only on next activation. A dead AX element is the authoritative signal.
    func deferDestructionForAXProbe(
        _ request: LifecycleQuery, windowInfo: WindowServerInfo?, observedAtSeq: UInt64
    ) -> Bool {
        guard case .spaceDestroyed = request.kind, windowInfo?.isOrderedIn == false,
              let axRef = request.destructionIdentity?.axRef, let token = request.destructionIdentity?.token
        else { return false }

        let windowId = request.windowId
        let probe = lifecycleQueries.probe
        let worker = AppAXContextRegistry.contexts[token.pid]?.axThread
        let task = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            let invalid = await probe(axRef, worker)
            guard !Task.isCancelled, let self,
                  let current = self.lifecycleQueries.destructionProbes[windowId]?.request,
                  current.sequence == request.sequence, let identity = current.destructionIdentity
            else { return }
            lifecycleQueries.destructionProbes[windowId] = nil
            applyLifecycleObservation(
                current, identity: identity, observedAtSeq: observedAtSeq, windowInfo: windowInfo,
                closedButRetained: invalid && CFEqual(identity.axRef?.element, axRef.element)
            )
            finishLifecycleQuery(current)
            lifecycleQueries.resumeDrain()
        }
        lifecycleQueries.destructionProbes[windowId] = (request, task)
        return true
    }
}
