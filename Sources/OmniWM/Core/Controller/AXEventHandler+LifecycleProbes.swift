// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation

extension AXEventHandler.LifecycleQueries {
    mutating func activate(at index: Int) -> AXEventHandler.LifecycleQuery {
        let request = index == pending.startIndex ? pending.removeFirst() : pending.remove(at: index)
        active = request
        return request
    }

    mutating func nextReadyIndex() -> Int? {
        guard !pending.isEmpty else { return nil }

        waitingWindows.removeAll(keepingCapacity: true)
        for index in pending.indices {
            let query = pending[index]
            guard destructionProbes[query.windowId] == nil, !waitingWindows.contains(query.windowId) else { continue }
            if case .spaceDestroyed = query.kind, let pid = query.destructionIdentity?.token?.pid,
               destructionProbes.values.contains(where: { $0.request.destructionIdentity?.token?.pid == pid })
            {
                waitingWindows.insert(query.windowId)
                continue
            }
            return index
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
    func startOrResumeLifecycleDrain() {
        guard lifecycleQueries.task == nil else {
            lifecycleQueries.resumeDrain()
            return
        }
        lifecycleQueries.task = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self {
                let index: Int
                if self.lifecycleQueries.destructionProbes.isEmpty {
                    guard !self.lifecycleQueries.pending.isEmpty else { break }
                    index = self.lifecycleQueries.pending.startIndex
                } else if let ready = self.lifecycleQueries.nextReadyIndex() {
                    index = ready
                } else {
                    await self.waitForLifecycleWork()
                    continue
                }
                let request = self.lifecycleQueries.activate(at: index)
                await self.performLifecycleQuery(request)
            }
            guard !Task.isCancelled else { return }
            self?.lifecycleQueries.task = nil
        }
    }

    private func waitForLifecycleWork() async {
        await withCheckedContinuation { lifecycleQueries.waitingForWork = $0 }
    }

    func deferDestructionForAXProbe(
        _ request: LifecycleQuery, identity: LifecycleIdentity, windowInfo: WindowServerInfo?, observedAtSeq: UInt64
    ) -> Bool {
        guard let axRef = identity.axRef, let token = identity.token else { return false }
        var pending = request
        pending.destructionIdentity = identity
        let sequence = request.sequence

        let windowId = request.windowId
        let probe = lifecycleQueries.probe
        let worker = AppAXContextRegistry.contexts[token.pid]?.axThread
        let task = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            let invalid = await probe(axRef, worker)
            guard !Task.isCancelled, let self,
                  let current = self.lifecycleQueries.destructionProbes[windowId]?.request,
                  current.sequence == sequence, let identity = current.destructionIdentity
            else { return }
            lifecycleQueries.destructionProbes[windowId] = nil
            applyLifecycleObservation(
                current, identity: identity, observedAtSeq: observedAtSeq, windowInfo: windowInfo,
                closedButRetained: invalid && CFEqual(identity.axRef?.element, axRef.element)
            )
            finishLifecycleQuery(current)
            lifecycleQueries.resumeDrain()
        }
        lifecycleQueries.destructionProbes[windowId] = (pending, task)
        return true
    }
}
