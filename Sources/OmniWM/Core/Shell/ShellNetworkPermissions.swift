// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Observation
import Synchronization

struct ShellWidgetPrincipal: Codable, Hashable, Sendable {
    enum Role: String, Codable, CaseIterable, Sendable {
        case root
        case bar
        case component
    }

    let role: Role
    let name: String
    let source: String
}

extension ShellWidgetPrincipal {
    init(role: Role, name: String, folder: URL) {
        self.init(role: role, name: name, source: Self.source(of: folder))
    }

    static func source(of folder: URL) -> String {
        folder.resolvingSymlinksInPath().standardizedFileURL.path
    }
}

enum ShellNetworkSubject: Hashable, Sendable {
    case saved(ShellWidgetPrincipal)
    case session(ShellWidgetPrincipal, SettingsFileAccess.Fingerprint)

    var principal: ShellWidgetPrincipal {
        switch self {
        case let .saved(principal),
             let .session(principal, _): principal
        }
    }
}

enum ShellNetworkDecision: Equatable, Sendable {
    case allowed
    case denied
    case blocked
    case notApproved

    var failure: ShellHTTPFailure? {
        switch self {
        case .allowed: nil
        case .denied: ShellHTTPFailure("network_denied")
        case .blocked: ShellHTTPFailure("network_blocked")
        case .notApproved: ShellHTTPFailure("network_not_approved")
        }
    }
}

struct ShellNetworkApproval: Equatable, Sendable {
    struct Key: Hashable, Sendable {
        let subject: ShellNetworkSubject
        let hosts: Set<String>

        init(subject: ShellNetworkSubject, hosts: Set<String>) {
            self.subject = subject
            self.hosts = hosts
        }

        init(principal: ShellWidgetPrincipal, hosts: Set<String>) {
            self.init(subject: .saved(principal), hosts: hosts)
        }

        var principal: ShellWidgetPrincipal {
            subject.principal
        }
    }

    let key: Key
    let purpose: String?
    let admissionEpoch: UInt64

    init(key: Key, purpose: String?, admissionEpoch: UInt64 = 0) {
        self.key = key
        self.purpose = purpose
        self.admissionEpoch = admissionEpoch
    }
}

struct ShellProviderApproval: Hashable, Sendable {
    struct Key: Hashable, Sendable {
        let subject: ShellNetworkSubject
        let command: [String]
        let version: String?
        let payload: String?

        init(subject: ShellNetworkSubject, command: [String], version: String? = nil, payload: String? = nil) {
            self.subject = subject
            self.command = command
            self.version = version
            self.payload = payload
        }

        init(principal: ShellWidgetPrincipal, command: [String]) {
            self.init(subject: .saved(principal), command: command)
        }

        var principal: ShellWidgetPrincipal {
            subject.principal
        }
    }

    let key: Key
    let sha256: String
    let launchGeneration: ShellProviderLaunchGate.Generation?

    init(key: Key, sha256: String, launchGeneration: ShellProviderLaunchGate.Generation? = nil) {
        self.key = key
        self.sha256 = sha256
        self.launchGeneration = launchGeneration
    }

    init(principal: ShellWidgetPrincipal, command: [String], sha256: String) {
        self.init(key: Key(principal: principal, command: command), sha256: sha256)
    }

    var principal: ShellWidgetPrincipal {
        key.principal
    }

    var command: [String] {
        key.command
    }

    var acceptsPrompt: Bool {
        ShellProviderLaunchGate.permits(launchGeneration)
    }
}

enum ShellServiceAccess: String, Sendable {
    case ok
    case off
    case blocked
}

extension ShellBuiltInService {
    private static let weatherHosts: Set<String> = ["api.open-meteo.com", "geocoding-api.open-meteo.com"]
    private static let lyricsHosts: Set<String> = ["lrclib.net"]

    var hosts: Set<String> {
        switch self {
        case .weather: Self.weatherHosts
        case .lyrics: Self.lyricsHosts
        }
    }
}

final class ShellHTTPDeclarations: Sendable {
    private let policies = Mutex<[String?: ShellHTTPPolicy]>([:])

    subscript(owner: String?) -> ShellHTTPPolicy {
        policies.withLock { $0[owner] } ?? .denied
    }

    func update(
        _ source: ShellWidgetSource,
        components: [ShellComponentInstance],
        permissions: ShellNetworkPermissions
    ) {
        var next: [String?: ShellHTTPPolicy] = [nil: .root(source, permissions: permissions)]
        for instance in components {
            next[instance.id] = .resolve(
                component: instance.id,
                instances: [instance],
                descriptors: source.componentDescriptors,
                permissions: permissions
            )
        }
        policies.withLock { $0 = next }
    }

    func declares(_ key: ShellNetworkApproval.Key) -> Bool {
        policies.withLock { policies in
            policies.values.contains { policy in
                guard case let .widget(subject, hosts, _) = policy else { return false }
                return subject == key.subject && hosts.isSuperset(of: key.hosts)
            }
        }
    }
}

extension ShellHTTPPolicy {
    static func declaredHosts(_ hosts: some Sequence<String>, extending: [String] = []) -> Set<String> {
        var result = Set(hosts.lazy.map(canonicalHost))
        result.formUnion(extending.lazy.map(canonicalHost))
        return result
    }

    static func componentHosts(
        _ descriptor: ShellComponentDescriptor,
        instance: ShellComponentInstance
    ) -> Set<String> {
        guard instance.enabled else { return [] }
        return declaredHosts(descriptor.capabilities.network, extending: instance.capabilities?.network ?? [])
    }
}

final class ShellNetworkPermissions: Observable, Sendable {
    struct Hosts: Equatable, Sendable {
        var allowed: Set<String> = []
        var denied: Set<String> = []
    }

    struct Pending: Sendable {
        let revision: UInt64
        let hosts: Set<String>
        let admissionEpoch: UInt64
    }

    struct ProgramTrust: Equatable, Sendable {
        let sha256: String?
        let denied: Bool
    }

    struct Snapshot: Equatable, Sendable {
        var revision: UInt64 = 0
        fileprivate var admissionEpoch: UInt64 = 0
        var widgets: [ShellWidgetPrincipal: Hosts] = [:]
        fileprivate var sessions: [ShellNetworkSubject: Hosts] = [:]
        var programs: [ShellProviderApproval.Key: ProgramTrust] = [:]
        fileprivate var sessionPrograms: [ShellProviderApproval.Key: ProgramTrust] = [:]
        var links: [ShellWidgetPrincipal: Bool] = [:]
        var services = ShellPermissionDecisions.Services()
        var managed = ShellManagedPolicy()

        func decide(_ host: String, for principal: ShellWidgetPrincipal) -> ShellNetworkDecision {
            guard !managed.blocks(host) else { return .blocked }
            return decideUnblocked(host, hosts: widgets[principal])
        }

        func decide(_ host: String, for subject: borrowing ShellNetworkSubject) -> ShellNetworkDecision {
            guard !managed.blocks(host) else { return .blocked }
            let user = switch subject {
            case let .saved(principal): widgets[principal]
            case let .session(principal, fingerprint): sessions[.session(principal, fingerprint)]
            }
            return decideUnblocked(host, hosts: user)
        }

        private func decideUnblocked(_ host: String, hosts user: Hosts?) -> ShellNetworkDecision {
            if user?.denied.contains(host) == true { return .denied }
            return managed.allowedHosts.contains(host) || user?.allowed.contains(host) == true ? .allowed : .notApproved
        }

        fileprivate func isPending(_ key: ShellNetworkApproval.Key) -> Bool {
            key.hosts.allSatisfy { decide($0, for: key.subject) == .notApproved }
        }

        func program(for key: borrowing ShellProviderApproval.Key) -> ProgramTrust? {
            switch key.subject {
            case .saved: programs[copy key]
            case .session: sessionPrograms[copy key]
            }
        }

        func decide(_ approval: borrowing ShellProviderApproval) -> ShellNetworkDecision {
            decide(approval.key, sha256: approval.sha256)
        }

        func decide(_ key: borrowing ShellProviderApproval.Key, sha256: borrowing String) -> ShellNetworkDecision {
            guard managed.providersAllowed else { return .blocked }
            guard let program = program(for: key) else { return .notApproved }
            if program.denied { return .denied }
            guard let digest = program.sha256 else { return .notApproved }
            return digest == sha256 ? .allowed : .notApproved
        }

        func access(_ service: ShellBuiltInService) -> ShellServiceAccess {
            guard !managed.blockedServices.contains(service), !service.hosts.contains(where: managed.blocks)
            else { return .blocked }
            let enabled = service == .weather ? services.weather : services.lyrics
            return enabled ? .ok : .off
        }
    }

    private let state: Mutex<Snapshot>
    private let registrar = ObservationRegistrar()

    init(
        decisions: ShellPermissionDecisions = ShellPermissionDecisions(),
        managed: ShellManagedPolicy = ShellManagedPolicy()
    ) {
        state = Mutex(Snapshot(
            widgets: Self.widgets(decisions), programs: Self.programs(decisions), links: Self.links(decisions),
            services: decisions.services, managed: managed
        ))
    }

    var snapshot: Snapshot {
        registrar.access(self, keyPath: \.snapshot)
        return state.withLock { $0 }
    }

    func decide(_ host: String, for principal: ShellWidgetPrincipal) -> ShellNetworkDecision {
        state.withLock { $0.decide(host, for: principal) }
    }

    func decide(_ host: String, for subject: borrowing ShellNetworkSubject) -> ShellNetworkDecision {
        state.withLock { $0.decide(host, for: subject) }
    }

    func decide(_ approval: borrowing ShellProviderApproval) -> ShellNetworkDecision {
        state.withLock { $0.decide(approval) }
    }

    func decide(_ key: borrowing ShellProviderApproval.Key, sha256: borrowing String) -> ShellNetworkDecision {
        state.withLock { $0.decide(key, sha256: sha256) }
    }

    func decideLink(for principal: ShellWidgetPrincipal) -> Bool? {
        state.withLock { $0.links[principal] }
    }

    func approvedDigest(for key: borrowing ShellProviderApproval.Key) -> String? {
        state.withLock { state in
            guard state.managed.providersAllowed, let program = state.program(for: key),
                  !program.denied else { return nil }
            return program.sha256
        }
    }

    func access(_ service: ShellBuiltInService) -> ShellServiceAccess {
        state.withLock { $0.access(service) }
    }

    func permits(_ url: URL, service: ShellBuiltInService) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user(percentEncoded: false) == nil,
              url.password(percentEncoded: false) == nil,
              let host = url.host(percentEncoded: false),
              service.hosts.contains(ShellHTTPPolicy.canonicalHost(host)) else { return false }
        return access(service) == .ok
    }

    func undecided(
        _ hosts: Set<String>,
        for principal: ShellWidgetPrincipal
    ) -> (revision: UInt64, hosts: Set<String>) {
        let pending = undecided(hosts, for: .saved(principal))
        return (pending.revision, pending.hosts)
    }

    func undecided(
        _ hosts: Set<String>,
        for subject: borrowing ShellNetworkSubject
    ) -> Pending {
        state.withLock { state in
            Pending(
                revision: state.revision,
                hosts: hosts.filter { state.decide($0, for: subject) == .notApproved },
                admissionEpoch: state.admissionEpoch
            )
        }
    }

    func isPending(_ key: ShellNetworkApproval.Key) -> Bool {
        state.withLock { $0.isPending(key) }
    }

    func acceptsDelivery(_ approval: ShellNetworkApproval) -> Bool {
        state.withLock { $0.admissionEpoch == approval.admissionEpoch && $0.isPending(approval.key) }
    }

    func invalidateApprovalDeliveries() {
        state.withLock {
            $0.revision &+= 1
            $0.admissionEpoch &+= 1
        }
    }

    @discardableResult
    func retireSessionDecisions(_ subjects: Set<ShellNetworkSubject>) -> Bool {
        guard !subjects.isEmpty else { return false }
        let changed = state.withLock { state in
            let count = state.sessions.count
            let programCount = state.sessionPrograms.count
            for subject in subjects {
                state.sessions.removeValue(forKey: subject)
            }
            if programCount > 0 {
                state.sessionPrograms = state.sessionPrograms.filter { !subjects.contains($0.key.subject) }
            }
            guard state.sessions.count != count || state.sessionPrograms.count != programCount else { return false }
            state.revision &+= 1
            return true
        }
        if changed { registrar.withMutation(of: self, keyPath: \.snapshot) {} }
        return changed
    }

    @discardableResult
    func setSessionNetwork(
        _ decision: ShellPermissionDecisions.HostDecision, for key: ShellNetworkApproval.Key
    ) -> Bool {
        guard case .session = key.subject else { return false }
        let changed = state.withLock { state in
            var hosts = state.sessions[key.subject] ?? Hosts()
            let pending = key.hosts.filter { state.decide($0, for: key.subject) == .notApproved }
            guard !pending.isEmpty else { return false }
            switch decision {
            case .allowed: hosts.allowed.formUnion(pending)
            case .denied: hosts.denied.formUnion(pending)
            }
            state.sessions[key.subject] = hosts
            state.revision &+= 1
            return true
        }
        if changed { registrar.withMutation(of: self, keyPath: \.snapshot) {} }
        return changed
    }

    func setSessionProgram(
        _ decision: ShellPermissionDecisions.HostDecision, for approval: ShellProviderApproval
    ) -> Bool {
        setSessionProgram(ProgramTrust(sha256: approval.sha256, denied: decision == .denied), for: approval.key)
    }

    func resetSessionProgram(_ key: ShellProviderApproval.Key) -> Bool {
        setSessionProgram(nil, for: key)
    }

    private func setSessionProgram(_ trust: ProgramTrust?, for key: ShellProviderApproval.Key) -> Bool {
        guard case .session = key.subject else { return false }
        let changed = state.withLock { state in
            guard state.sessionPrograms[key] != trust else { return false }
            state.sessionPrograms[key] = trust
            state.revision &+= 1
            return true
        }
        if changed { registrar.withMutation(of: self, keyPath: \.snapshot) {} }
        return changed
    }

    @discardableResult
    func update(decisions: ShellPermissionDecisions? = nil, managed: ShellManagedPolicy? = nil) -> Bool {
        let widgets = decisions.map(Self.widgets)
        let programs = decisions.map(Self.programs)
        let links = decisions.map(Self.links)
        let changed = state.withLock { state in
            var next = state
            if let widgets { next.widgets = widgets }
            if let programs { next.programs = programs }
            if let links { next.links = links }
            if let decisions { next.services = decisions.services }
            if let managed { next.managed = managed }
            guard next != state else { return false }
            next.revision &+= 1
            state = next
            return true
        }
        if changed { registrar.withMutation(of: self, keyPath: \.snapshot) {} }
        return changed
    }

    static func widgets(_ decisions: ShellPermissionDecisions) -> [ShellWidgetPrincipal: Hosts] {
        decisions.widgets.reduce(into: [:]) { result, widget in
            result[widget.principal, default: Hosts()].allowed
                .formUnion(widget.allowed.map(ShellHTTPPolicy.canonicalHost))
            result[widget.principal, default: Hosts()].denied
                .formUnion(widget.denied.map(ShellHTTPPolicy.canonicalHost))
        }
    }

    static func programs(
        _ decisions: ShellPermissionDecisions
    ) -> [ShellProviderApproval.Key: ProgramTrust] {
        decisions.programs.reduce(into: [:]) { result, program in
            let key = program.key
            if result[key]?.denied != true {
                result[key] = ProgramTrust(sha256: program.sha256, denied: program.denied)
            }
        }
    }

    static func links(_ decisions: ShellPermissionDecisions) -> [ShellWidgetPrincipal: Bool] {
        Dictionary(uniqueKeysWithValues: decisions.effectiveLinks.map { ($0.link.principal, $0.link.allowed) })
    }
}
