// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Synchronization

@MainActor
final class ShellAppRuntime {
    nonisolated static let generation = 1
    let id = UUID()
    let definition: ShellAppDefinition
    @MainActor
    final class Slot {
        let surface: ShellWidgetSurface
        var context: ShellWindowContext
        var offer: ShellWindowOffer?
        var renderedSequence = 0
        var desktopFocus: UInt64?
        var failure: ShellScriptFailure?
        var failureLabel: NSTextField?

        init(id: UUID, viewName: String, window: NSWindow, resources: ShellResources, folder: URL) {
            let size = window.contentRect(forFrameRect: window.frame).size
            context = ShellWindowContext(
                id: id, width: size.width, height: size.height, visible: true, viewName: viewName
            )
            surface = ShellWidgetSurface(scale: window.backingScaleFactor, resources: resources, directories: [folder])
            surface.allowsFlexCommands = true
            surface.view.autoresizingMask = [.width, .height]
            surface.view.layer?.masksToBounds = true
            window.contentView = surface.view
            surface.layout.fillRootLimit()
            surface.setRootLimit(size)
        }
    }

    let primary: Slot
    private(set) var slots: [UUID: Slot] = [:]
    var surface: ShellWidgetSurface {
        primary.surface
    }

    var context: ShellWindowContext {
        primary.context
    }

    var renderedSequence: Int {
        primary.renderedSequence
    }

    var onWindowRequest: ((ShellWindowRequest) -> String?)?
    var beginDesktopFocus: ((NSWindow, NSWindow?, Slot) throws -> ShellDesktopSource.FocusEnd)?
    weak var commandManager: WorkspaceBarManager?
    var desktopPresentations: ShellDesktopPresentations?
    weak var desktopPrompts: ShellPermissionPrompts?
    var desktopServices: ShellDesktopServices?
    private(set) var closed = false
    private(set) var failure: ShellScriptFailure? {
        didSet {
            guard let failure, failure != oldValue else { return }
            Log.shell.scriptError("App \(definition.id)", failure.message)
        }
    }

    var onRender: (() -> Void)?
    var onApprovalsChange: (() -> Void)?
    private(set) var descriptors: [ShellComponentDescriptor] = []
    private(set) var networkApprovals: [ShellNetworkApproval.Key: ShellNetworkApproval] = [:] {
        didSet { if networkApprovals != oldValue { onApprovalsChange?() } }
    }

    private(set) var providerApprovals: [ShellProviderApproval.Key: ShellProviderApproval] = [:] {
        didSet { if providerApprovals != oldValue { onApprovalsChange?() } }
    }

    let permissions: ShellNetworkPermissions
    var missingPictures: Set<String> = []
    private var text = ShellTextStore()
    private var epoch = 0
    private var snapshot: ShellAppSnapshot?
    var networkApprovalAdmissionHeld = false
    private var mailbox: AsyncStream<ShellWidgetMessage>.Continuation?
    private var latestOffer: ShellWindowOffer?
    private var loading: Task<Void, Never>?
    private lazy var outbox = ShellWidgetOutbox { [weak self] deliveries in
        guard let self, !closed, let delivery = deliveries[definition.id],
              delivery.generation == Self.generation else { return }
        receive(delivery)
    }

    private(set) lazy var package = ShellWidgetPackage(
        name: definition.id, generation: Self.generation, outbox: outbox, permissions: permissions
    )

    init(
        definition: ShellAppDefinition,
        window: NSWindow,
        resources: ShellResources,
        permissions: ShellNetworkPermissions = ShellNetworkPermissions(),
        snapshot: consuming ShellAppSnapshot? = nil
    ) {
        self.definition = definition
        self.permissions = permissions
        self.snapshot = snapshot
        primary = Slot(
            id: id,
            viewName: definition.view,
            window: window,
            resources: resources,
            folder: definition.folder
        )
        attach(primary)
    }

    func addRoot(id rootID: UUID, viewName: String, window: NSWindow, resources: ShellResources) {
        guard !closed, slots[rootID] == nil else { return }
        attach(Slot(id: rootID, viewName: viewName, window: window, resources: resources, folder: definition.folder))
    }

    private func attach(_ slot: Slot) {
        let rootID = slot.context.id
        let surface = slot.surface
        slots[rootID] = slot
        surface.onMissingPicture = { [weak self] in self?.note(missingPicture: $0) }
        surface.onAction = { [weak self, weak surface] click in
            guard let self, !closed, let surface, slots[rootID]?.surface === surface else { return }
            var event = click.event
            event.sourceID = surface.sourceID
            if event.grantsFlexCommand { event.invocationID = ShellInvocation.next() }
            post(.invoke(
                .window(rootID), .window, action: click.action,
                sequence: click.sequence ?? surface.sequence, event: event
            ))
        }
        post(.window(slot.context))
    }

    private func post(_ message: ShellWidgetMessage) {
        guard let mailbox else { return }
        package.post(message, to: mailbox)
    }

    func removeRoot(_ rootID: UUID) {
        guard let slot = slots.removeValue(forKey: rootID) else { return }
        slot.surface.onAction = nil
        slot.surface.onUnhandledEscape = nil
        slot.surface.setVisible(false)
        desktopServices?.cancelPresentations(from: slot.surface.sourceID)
        post(.removeWindow(rootID))
    }

    func start() {
        guard loading == nil, mailbox == nil, !closed else { return }
        let source: ShellWidgetSource
        do { source = try definition.source() } catch {
            stop(ShellScriptFailure(kind: .compile, message: error.localizedDescription))
            return
        }
        descriptors = source.componentDescriptors
        let package = package
        loading = Task { [weak self] in
            let failure = await package.load(source)
            guard let self, !closed else { await package.close()
                return
            }
            loading = nil
            if let failure {
                stop(failure)
                return
            }
            mailbox = ShellWidgetHost.connect(package)
            for slot in slots.values { post(.window(slot.context)) }
        }
    }

    private func stop(_ failure: ShellScriptFailure) {
        self.failure = failure
        for slot in slots.values { slot.failure = failure }
        finishRender()
    }

    func resize(_ size: CGSize, rootID: UUID? = nil) {
        let key = rootID ?? id
        guard !closed, let slot = slots[key], size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return }
        slot.surface.setRootLimit(size)
        guard slot.context.width != size.width || slot.context.height != size.height else { return }
        slot.context.width = size.width
        slot.context.height = size.height
        guard let mailbox else { return }
        let posted = package.posted.load(ordering: .acquiring)
        if let offer = slot.offer, offer.posted == posted, offer === latestOffer || !offer.withdraw() {
            latestOffer = offer
            if !offer.merge(size) { mailbox.yield(.window(offer)) }
            return
        }
        let offer = ShellWindowOffer(slot.context, after: posted)
        slot.offer = offer
        latestOffer = offer
        mailbox.yield(.window(offer))
    }

    func setVisible(_ visible: Bool, rootID: UUID? = nil) {
        let key = rootID ?? id
        guard !closed, let slot = slots[key] else { return }
        let hidesSurface = !visible && slot.context.visible
        slot.surface.setVisible(visible)
        if hidesSurface { desktopServices?.cancelPresentations(from: slot.surface.sourceID) }
        guard slot.context.visible != visible else { return }
        slot.context.visible = visible
        post(.window(slot.context))
    }

    func close() {
        guard !closed else { return }
        closed = true
        loading?.cancel()
        loading = nil
        for key in Array(slots.keys) { removeRoot(key) }
        mailbox?.finish()
        mailbox = nil
        onRender = nil
        onApprovalsChange = nil
        onWindowRequest = nil
        beginDesktopFocus = nil
        desktopPrompts?.retireLinks(from: package.services.generation)
        snapshot = nil
        ShellWidgetHost.close(package)
    }

    func retireNetworkApprovals(_ delta: ShellNetworkHostDelta) {
        networkApprovals = networkApprovals.filter { !delta.retires($0.key) }
    }

    func retireProgramApprovals() {
        providerApprovals = providerApprovals.filter { $0.value.acceptsPrompt }
    }

    func receive(_ delivery: ShellWidgetDelivery) {
        guard !closed, delivery.generation == Self.generation else { return }
        if let effects = delivery.effects, !deliverEffects(effects) { return }
        failure = delivery.failure
        if !delivery.trees.isEmpty {
            if delivery.epoch != epoch {
                epoch = delivery.epoch
                text = ShellTextStore()
            }
            text.ingest(delivery.strings, count: delivery.stringCount, shaped: delivery.shaped)
        }
        for (key, tree) in delivery.trees {
            guard key.view == .window, case let .window(rootID) = key.instance,
                  let slot = slots[rootID] else { continue }
            slot.surface.sequence = tree.sequence
            _ = slot.surface.apply(tree.nodes, text: text)
            slot.renderedSequence = tree.sequence
            slot.failure = nil
        }
        for (key, failed) in delivery.failures?.trees ?? [:] {
            if case let .window(rootID) = key.instance { slots[rootID]?.failure = failed.failure }
        }
        for request in delivery.windowRequests where package.services.contains(request.id) {
            let error: String?
            if slots[request.rootID]?.surface.sourceID == request.sourceID, let onWindowRequest {
                error = onWindowRequest(request)
            } else {
                error = "The owning app window is no longer available."
            }
            package.services.complete(ShellWindowRequest.completion(id: request.id, error: error))
        }
        finishRender()
    }

    func permissionsChanged() {
        guard !closed else { return }
        networkApprovals = networkApprovals.filter { permissions.isPending($0.key) }
        providerApprovals = providerApprovals
            .filter { $0.value.acceptsPrompt && permissions.decide($0.value) == .notApproved }
        package.permissionsChanged()
    }

    private func deliverEffects(_ effects: borrowing ShellWidgetDelivery.Effects) -> Bool {
        if let services = effects.services {
            if !services.desktop.isEmpty { deliverDesktop(services.desktop) }
            recordApprovals(services)
        }
        if !effects.commands.isEmpty { deliverCommands(effects.commands, mailbox: mailbox) }
        return !closed
    }

    private func recordApprovals(_ effects: borrowing ShellWidgetDelivery.ServiceEffects) {
        for approval in effects.network
            where !networkApprovalAdmissionHeld && permissions.acceptsDelivery(approval)
        {
            networkApprovals[approval.key] = approval
        }
        for approval in effects.providers
            where approval.acceptsPrompt && permissions.decide(approval) == .notApproved
        {
            providerApprovals[approval.key] = approval
        }
    }
}
