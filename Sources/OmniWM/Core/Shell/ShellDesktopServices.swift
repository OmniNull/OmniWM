// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
final class ShellDesktopServices {
    typealias LinkAccess = @MainActor (ShellConsentIdentity) -> Bool

    @MainActor
    final class Operation {
        let request: ShellDesktopRequest
        let ledger: ShellServiceLedger
        let bridge: ShellDesktopResourceBridge
        let fence: ShellResourceOperation
        let clicked: Bool
        let consent: ShellConsentIdentity?
        let sourceID: UInt64?
        let linkAccess: LinkAccess?
        var reservation: ShellDesktopPresentations.Reservation?
        var cancelPresentation: ShellDesktopPlatform.CancelPresentation?
        var pin: ShellResourceStore.Pin?
        var finishing = false

        init(
            request: ShellDesktopRequest,
            ledger: ShellServiceLedger,
            bridge: ShellDesktopResourceBridge,
            fence: ShellResourceOperation,
            clicked: Bool,
            consent: ShellConsentIdentity?,
            sourceID: UInt64?,
            linkAccess: LinkAccess?
        ) {
            self.request = request
            self.ledger = ledger
            self.bridge = bridge
            self.fence = fence
            self.clicked = clicked
            self.consent = consent
            self.sourceID = sourceID
            self.linkAccess = linkAccess
        }
    }

    let resources: ShellResourceStore
    let platform: ShellDesktopPlatform
    var operations: [ShellServiceID: Operation] = [:]
    let presentations: ShellDesktopPresentations
    var linkAccess: LinkAccess?

    init(
        resources: ShellResourceStore,
        platform: ShellDesktopPlatform? = nil,
        presentations: ShellDesktopPresentations = ShellDesktopPresentations()
    ) {
        self.resources = resources
        self.presentations = presentations
        self.platform = platform ?? presentations.platform
    }

    @discardableResult
    func perform(
        _ request: ShellDesktopRequest,
        ledger: ShellServiceLedger,
        bridge: ShellDesktopResourceBridge,
        source: ShellDesktopSource? = nil,
        anchor: ShellDesktopAnchor? = nil,
        resolveAnchor: (@MainActor () async throws -> ShellDesktopAnchor)? = nil,
        registered: Bool = false,
        clicked: Bool = false,
        consent: ShellConsentIdentity? = nil,
        sourceID: UInt64? = nil,
        linkAccess: LinkAccess? = nil
    ) -> Bool {
        let fence = ShellResourceOperation()
        let cancel: @Sendable () -> Void = { [weak self] in
            fence.cancel()
            Task { @MainActor in self?.cancel(request.id) }
        }
        let discard: @Sendable (ShellServiceCompletion) -> Void = { [resources] completion in
            guard let ids = completion.desktopResources, !ids.isEmpty else { return }
            Task { await bridge.release(ids, owner: completion.id.owner, store: resources) }
        }
        let accepted = registered
            ? ledger.adopt(request.id, cancel: cancel, discard: discard)
            : ledger.register(request.id, cancel: cancel, discard: discard)
        guard accepted else { return false }
        var ownerCount = 0
        var generationCount = 0
        for id in operations.keys where id.owner.generation == request.id.owner.generation {
            generationCount += 1
            if id.owner == request.id.owner { ownerCount += 1 }
        }
        guard ownerCount < 32, generationCount < 256 else {
            ledger.complete(ShellServiceCompletion(
                id: request.id,
                payload: ShellDesktopResult(error: "desktop_busy").payload
            ))
            return true
        }
        let operation = Operation(
            request: request, ledger: ledger, bridge: bridge, fence: fence, clicked: clicked,
            consent: consent, sourceID: sourceID, linkAccess: linkAccess
        )
        operations[request.id] = operation
        guard current(operation) else {
            finish(operation, result: ShellDesktopResult(error: "cancelled"))
            return true
        }
        dispatch(operation, source: source, anchor: anchor, resolveAnchor: resolveAnchor)
        return true
    }

    func open(_ url: URL, operation: Operation) {
        guard current(operation) else {
            finish(operation, result: ShellDesktopResult(error: "cancelled"))
            return
        }
        guard url.isFileURL || allowsLink(operation) else {
            finish(operation, result: ShellDesktopResult(error: "url_needs_click"))
            return
        }
        platform.open(url) { [self] error in
            Task { @MainActor in finish(operation, result: ShellDesktopResult(error: error)) }
        }
    }

    private func allowsLink(_ operation: Operation) -> Bool {
        guard !operation.clicked, let consent = operation.consent, consent.thirdParty else { return true }
        return (operation.linkAccess ?? linkAccess)?(consent) ?? false
    }

    func cancel(_ id: ShellServiceID) {
        operations[id]?.cancelPresentation?()
    }

    func cancelPresentations(from sourceID: UInt64) {
        let presentations = operations.values.compactMap {
            $0.sourceID == sourceID ? $0.cancelPresentation : nil
        }
        for cancel in presentations { cancel() }
    }

    func current(_ operation: Operation) -> Bool {
        operations[operation.request.id] === operation && operation.fence.isActive && resources.catalog
            .isActive(operation.request.id.owner)
    }

    @discardableResult
    func finish(_ operation: Operation, result: ShellDesktopResult) -> Bool {
        let id = operation.request.id
        guard operations[id] === operation, !operation.finishing else { return false }
        let deliver = current(operation)
        operation.finishing = true
        operation.cancelPresentation = nil
        if let pin = operation.pin {
            operation.pin = nil
            Task { [self] in
                await resources.release(pin)
                retire(operation)
                if operation.fence.isActive {
                    let completion = deliver ? result : ShellDesktopResult(error: "cancelled")
                    operation.ledger.complete(ShellServiceCompletion(id: id, payload: completion.payload))
                }
            }
            return false
        }
        retire(operation)
        guard deliver else {
            if operation.fence.isActive {
                operation.ledger.complete(ShellServiceCompletion(
                    id: id,
                    payload: ShellDesktopResult(error: "cancelled").payload
                ))
            }
            return false
        }
        return operation.ledger.complete(ShellServiceCompletion(
            id: id,
            payload: result.payload,
            desktopResources: result.resources
        ))
    }

    func retire(_ operation: Operation) {
        let id = operation.request.id
        guard operations[id] === operation else { return }
        operations.removeValue(forKey: id)
        releasePresentation(operation)
    }

    func releasePresentation(_ operation: Operation) {
        guard let reservation = operation.reservation else { return }
        operation.reservation = nil
        presentations.release(reservation)
    }

    static func urlError(_ url: URL) -> String? {
        if url.isFileURL { return "file_url_requires_resource" }
        guard let scheme = url.scheme, !scheme.isEmpty else { return "invalid_url" }
        return nil
    }
}
