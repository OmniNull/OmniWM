// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation

@MainActor
@Observable
final class ShellPermissionPrompts {
    enum Request: Equatable, Sendable {
        case network(ShellNetworkApproval)
        case program(ShellProviderApproval)
        case link(ShellWidgetPrincipal)

        var key: Key {
            switch self {
            case let .network(approval): .network(approval.key)
            case let .program(approval): .program(approval.key)
            case let .link(principal): .link(principal)
            }
        }

        var principal: ShellWidgetPrincipal {
            switch self {
            case let .network(approval): approval.key.principal
            case let .program(approval): approval.principal
            case let .link(principal): principal
            }
        }

        fileprivate var order: [String] {
            switch self {
            case let .network(approval):
                [principal.name, principal.role.rawValue, principal.source, "network"] + approval.key.hosts.sorted()
            case let .program(approval):
                [
                    principal.name, principal.role.rawValue, principal.source, "program",
                    approval.key.version ?? "", approval.key.payload ?? ""
                ] + approval.command
            case .link:
                [principal.name, principal.role.rawValue, principal.source, "link"]
            }
        }
    }

    enum Key: Hashable, Sendable {
        case network(ShellNetworkApproval.Key)
        case program(ShellProviderApproval.Key)
        case link(ShellWidgetPrincipal)
    }

    typealias Present = @MainActor (Request, @escaping @MainActor (Bool) -> Void) -> @MainActor () -> Void

    private(set) var active: Request?
    private(set) var queue: [Request] = []
    @ObservationIgnored private let settings: ShellPermissionSettings
    @ObservationIgnored private let runtimePermissions: ShellNetworkPermissions?
    @ObservationIgnored private let onSessionDecisionsChange: @MainActor () -> Void
    @ObservationIgnored private let present: Present
    @ObservationIgnored private var dismissActive: (@MainActor () -> Void)?
    @ObservationIgnored private var presentation = 0
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var networkAdmissionHeld = false
    @ObservationIgnored private weak var host: ShellWidgetHost?
    @ObservationIgnored private var appNetwork: [ShellNetworkApproval] = []
    @ObservationIgnored private var appPrograms: [ShellProviderApproval] = []
    @ObservationIgnored private var surfaceLinks: [UInt64: Set<ShellWidgetPrincipal>] = [:]

    init(
        settings: ShellPermissionSettings, runtimePermissions: ShellNetworkPermissions? = nil,
        onSessionDecisionsChange: @escaping @MainActor () -> Void = {}, present: @escaping Present
    ) {
        self.settings = settings
        self.runtimePermissions = runtimePermissions
        self.onSessionDecisionsChange = onSessionDecisionsChange
        self.present = present
    }

    var pending: [Request] {
        (active.map { [$0] } ?? []) + queue
    }

    func observe(_ host: ShellWidgetHost) {
        self.host = host
        host.onApprovalsChange = { [weak self] in self?.refresh() }
        refresh()
    }

    func setAppApprovals(network: [ShellNetworkApproval], programs: [ShellProviderApproval]) {
        appNetwork = network
        appPrograms = programs
        refresh()
    }

    static func allowsBackgroundLink(
        _ consent: ShellConsentIdentity, permissions: ShellNetworkPermissions,
        prompts: ShellPermissionPrompts?, from generation: UInt64
    ) -> Bool {
        guard consent.stable else { return false }
        let principal = consent.principal
        if let allowed = permissions.decideLink(for: principal) { return allowed }
        if let prompts, prompts.surfaceLinks[generation, default: []].insert(principal).inserted {
            prompts.refresh()
        }
        return false
    }

    func hasLinkRequest(_ principal: ShellWidgetPrincipal, from generation: UInt64) -> Bool {
        surfaceLinks[generation]?.contains(principal) == true
    }

    func retireLinks(from generation: UInt64) {
        if surfaceLinks.removeValue(forKey: generation) != nil { refresh() }
    }

    func linksChanged(_ permissions: ShellNetworkPermissions) {
        surfaceLinks = surfaceLinks.compactMapValues { principals in
            let pending = principals.filter { permissions.decideLink(for: $0) == nil }
            return pending.isEmpty ? nil : pending
        }
        refresh()
    }

    func refresh() {
        let links = (host.map { Array($0.linkApprovals) } ?? []) + surfaceLinks.values.flatMap { $0 }
        update(
            network: (host.map { Array($0.networkApprovals.values) } ?? []) + appNetwork,
            programs: (host.map { Array($0.providerApprovals.values) } ?? []) + appPrograms,
            links: links.filter { runtimePermissions?.decideLink(for: $0) == nil }
        )
    }

    func update(
        network: some Sequence<ShellNetworkApproval>,
        programs: some Sequence<ShellProviderApproval>,
        links: [ShellWidgetPrincipal] = []
    ) {
        let requests = network.map(Request.network) + programs.map(Request.program) + links.map(Request.link)
        let current = Dictionary(requests.map { ($0.key, $0) }, uniquingKeysWith: { _, latest in latest })
        queue = queue.compactMap { current[$0.key] }
        if let active, current[active.key] != active || !canPresent(active) {
            cancelActive()
            if let latest = current[active.key] { queue.insert(latest, at: 0) }
        }
        let known = Set(pending.map(\.key))
        queue += current.values.filter { !known.contains($0.key) }
            .sorted { $0.order.lexicographicallyPrecedes($1.order) }
        presentNext()
    }

    func setSuspended(_ suspended: Bool) {
        guard self.suspended != suspended else { return }
        self.suspended = suspended
        if suspended, let active {
            cancelActive()
            queue.insert(active, at: 0)
        }
        presentNext()
    }

    func setNetworkAdmissionHeld(_ held: Bool) {
        guard networkAdmissionHeld != held else { return }
        networkAdmissionHeld = held
        if held, let active, case .network = active {
            cancelActive()
            queue.insert(active, at: 0)
        }
        presentNext()
    }

    private func presentNext() {
        guard active == nil, !suspended, let index = queue.firstIndex(where: canPresent) else { return }
        let request = queue.remove(at: index)
        presentation &+= 1
        let token = presentation
        active = request
        let dismiss = present(request) { [weak self] allowed in self?.answer(token, allowed: allowed) }
        if presentation == token, active != nil { dismissActive = dismiss }
    }

    private func canPresent(_ request: Request) -> Bool {
        switch request {
        case .network: !networkAdmissionHeld
        case let .program(approval): approval.acceptsPrompt
        case .link: true
        }
    }

    private func answer(_ token: Int, allowed: Bool) {
        guard token == presentation, let request = active else { return }
        guard canPresent(request) else {
            cancelActive()
            queue.insert(request, at: 0)
            presentNext()
            return
        }
        active = nil
        dismissActive = nil
        let decision: ShellPermissionDecisions.HostDecision = allowed ? .allowed : .denied
        switch request {
        case let .network(approval):
            if case let .saved(principal) = approval.key.subject {
                settings.setNetwork(decision, hosts: approval.key.hosts, for: principal)
            } else if runtimePermissions?.setSessionNetwork(decision, for: approval.key) == true {
                onSessionDecisionsChange()
            }
        case let .program(approval):
            settings.setProgram(
                decision, for: approval, runtimePermissions: runtimePermissions,
                onSessionDecisionsChange: onSessionDecisionsChange
            )
        case let .link(principal):
            settings.setLink(decision, for: principal)
        }
        presentNext()
    }

    private func cancelActive() {
        presentation &+= 1
        active = nil
        let dismiss = dismissActive
        dismissActive = nil
        dismiss?()
    }
}
