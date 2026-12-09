// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension ShellWidgetHost {
    private struct ApprovalDeclarations {
        var hosts: [ShellNetworkSubject: Set<String>] = [:]
        var programs: Set<ShellProviderApproval.Key> = []
        var links: Set<ShellWidgetPrincipal> = []

        func declares(_ key: ShellNetworkApproval.Key) -> Bool {
            hosts[key.subject]?.isSuperset(of: key.hosts) == true
        }
    }

    func permissionsChanged() {
        networkApprovals = networkApprovals.filter { permissions.isPending($0.key) }
        providerApprovals = providerApprovals
            .filter { $0.value.acceptsPrompt && permissions.decide($0.value) == .notApproved }
        linkApprovals = linkApprovals.filter { permissions.decideLink(for: $0) == nil }
        feed?.permissionsChanged()
        for state in widgets.values {
            state.mailbox?.yield(.permissions)
            state.loadingPackage?.permissionsChanged()
        }
        hiddenBarMenu?.permissionsChanged()
    }

    func recordNetworkApprovals(_ approvals: [ShellNetworkApproval]) {
        guard !approvals.isEmpty, !configurationCoordinator.packageAdmissionHeld else { return }
        let declarations = approvalDeclarations()
        for approval in approvals where declarations.declares(approval.key) && permissions.acceptsDelivery(approval) {
            networkApprovals[approval.key] = approval
        }
    }

    func retireNetworkApprovals(_ delta: ShellNetworkHostDelta) {
        guard !networkApprovals.isEmpty else { return }
        networkApprovals = networkApprovals.filter { key, _ in
            guard !delta.retiredSessions.contains(key.subject) else { return false }
            guard case let .saved(principal) = key.subject,
                  let change = delta.changes.first(where: { $0.principal == principal })
            else { return true }
            return key.hosts.isDisjoint(with: change.removed)
        }
    }

    func retireProgramApprovals() {
        providerApprovals = providerApprovals.filter { $0.value.acceptsPrompt }
    }

    func allowsLink(_ consent: ShellConsentIdentity) -> Bool {
        guard consent.stable else { return false }
        let principal = consent.principal
        if let allowed = permissions.decideLink(for: principal) { return allowed }
        linkApprovals.insert(principal)
        return false
    }

    func recordProviderApprovals(_ approvals: [ShellProviderApproval]) {
        guard !approvals.isEmpty else { return }
        let programs = approvalDeclarations().programs
        for approval in approvals
            where approval.acceptsPrompt && programs.contains(approval.key)
            && permissions.decide(approval) == .notApproved
        {
            providerApprovals[approval.key] = approval
        }
    }

    func pruneApprovals() {
        guard !networkApprovals.isEmpty || !providerApprovals.isEmpty || !linkApprovals.isEmpty else { return }
        let declarations = approvalDeclarations()
        networkApprovals = networkApprovals.filter { declarations.declares($0.key) }
        providerApprovals = providerApprovals
            .filter { $0.value.acceptsPrompt && declarations.programs.contains($0.key) }
        linkApprovals.formIntersection(declarations.links)
    }

    func setDeclarations(_ source: ShellWidgetSource, of state: WidgetState) {
        state.rootConsent = source.consent
        state.rootNetworkSubject = source.effectiveNetworkSubject
        state.declaredHosts = source.declaredHosts
        state.componentDescriptors = source.componentDescriptors
        pruneApprovals()
    }

    func title(of principal: ShellWidgetPrincipal) -> String {
        guard principal.role == .component else { return ShellBarLayout.title(of: principal.name) }
        return widgets.values.lazy.flatMap(\.componentDescriptors).first {
            $0.principal == principal || $0.effectiveNetworkSubject.principal == principal
        }?.title ?? principal.name
    }

    private func approvalDeclarations() -> ApprovalDeclarations {
        var result = ApprovalDeclarations()
        for state in widgets.values {
            let input = sourceInput(of: state.sourceURL, name: state.name)
            let enabled = input.componentInstances?.filter(\.enabled) ?? []
            if let subject = state.rootNetworkSubject, !state.declaredHosts.isEmpty {
                result.hosts[subject, default: []].formUnion(state.declaredHosts)
            }
            let running = state.package != nil || state.loadingPackage != nil
            if running, let consent = state.rootConsent, consent.thirdParty, consent.stable {
                result.links.insert(consent.principal)
            }
            for descriptor in state.componentDescriptors {
                let instances = enabled.filter { $0.widget == descriptor.widget }
                guard !instances.isEmpty else { continue }
                if running, let consent = descriptor.consent, consent.thirdParty, consent.stable {
                    result.links.insert(consent.principal)
                }
                for instance in instances {
                    result.hosts[descriptor.effectiveNetworkSubject, default: []]
                        .formUnion(ShellHTTPPolicy.componentHosts(descriptor, instance: instance))
                }
                if let key = descriptor.providerApprovalKey {
                    result.programs.insert(key)
                }
            }
        }
        if let subject = hiddenBarMenuNetworkSubject {
            result.hosts[subject, default: []].formUnion(hiddenBarMenuHosts)
        }
        result.programs.formUnion(hiddenBarMenuProgramKeys)
        return result
    }
}
