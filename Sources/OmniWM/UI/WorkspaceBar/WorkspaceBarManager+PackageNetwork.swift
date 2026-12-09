// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WorkspaceBarManager {
    func configureShellPermissions(settings: SettingsStore) {
        refreshShellPermissionStyleReceipts(settings.shellPermissions)
        shellConfiguration.onStyleReceiptsChanged = { [weak settings] styles in
            settings?.shellPermissions.setStyleReceipts(styles.compactMap(\.receipt))
        }
        settings.shellPermissions.onDecisionsChange = { [weak self, weak settings] in
            guard let settings else { return }
            self?.updateShellPermissions(settings)
        }
        configurePackageNetworkUpdates(settings: settings)
        if shellPermissionPrompts == nil {
            shellPermissionPrompts = ShellPermissionPrompts(
                settings: settings.shellPermissions,
                runtimePermissions: shellPermissions,
                onSessionDecisionsChange: { [weak self] in self?.refreshShellPermissionConsumers() },
                present: { [weak self] request, answer in
                    ShellPermissionPromptPanel.present(
                        request, title: self?.shellPermissionTitle(of: request.principal) ?? request.principal.name,
                        allowInteraction: { self?.allowMenuInteraction(with: $0, for: request) }, answer: answer
                    )
                }
            )
        }
    }

    private func allowMenuInteraction(
        with window: NSWindow, for request: ShellPermissionPrompts.Request
    ) -> (() -> Void)? {
        guard case let .link(principal) = request, let menu = shellHost?.hiddenBarMenu,
              let generation = menu.tracePackage?.services.generation,
              shellPermissionPrompts?.hasLinkRequest(principal, from: generation) == true
        else { return nil }
        return menu.allowPromptInteraction(with: window)
    }

    func refreshShellPermissionStyleReceipts(_ permissions: ShellPermissionSettings) {
        let shell = shellConfiguration.shellDirectory
        permissions.setStyleReceipts(ShellProfiles.names(in: shell).compactMap { name in
            try? ShellStyleInstaller.receipt(in: shell.appendingPathComponent(name, isDirectory: true))
        })
    }

    private func configurePackageNetworkUpdates(settings: SettingsStore) {
        shellConfiguration.commitNetworkDecisions = { [weak self, weak settings] delta in
            guard let self, let settings else {
                throw ShellStyleInstaller.Failure("Network permissions are unavailable. Try again.")
            }
            try settings.commitPackageNetworkDecisions(delta)
            if shellPermissions.retireSessionDecisions(delta.retiredSessions) {
                refreshShellPermissionConsumers()
            }
            shellHost?.retireNetworkApprovals(delta)
            controller?.shellAppWindowManager.retireNetworkApprovals(delta)
            if let shellHost, let subject = shellHost.hiddenBarMenuNetworkSubject,
               delta.retiredSessions.contains(subject)
               || delta.changes.contains(where: { $0.principal == subject.principal && !$0.removed.isEmpty })
            {
                shellHost.closeHiddenBarMenu()
            }
        }
        shellConfiguration.onProviderAdmissionChange = { [weak self] committed in
            if committed {
                self?.shellHost?.retireProgramApprovals()
                self?.controller?.shellAppWindowManager.retireProgramApprovals()
            }
            self?.shellPermissionPrompts?.refresh()
        }
        shellConfiguration.onPackageAdmissionChange = { [weak self] held in
            self?.updatePackageAdmission(held: held)
        }
    }

    private func updatePackageAdmission(held: Bool) {
        if !held {
            shellPermissions.invalidateApprovalDeliveries()
            if let shellHost {
                shellHost.resumeAfterNetworkUpdate()
                controller?.commandPaletteController.prewarmShell(from: self)
            } else if !shellConfiguration.config.directories.isEmpty {
                shellConfigurationSaved(shellConfiguration.config)
            }
        }
        shellPermissionPrompts?.setNetworkAdmissionHeld(held)
    }

    func refreshShellPermissionConsumers() {
        shellHost?.permissionsChanged()
        controller?.shellAppWindowManager.permissionsChanged()
        shellPermissionPrompts?.linksChanged(shellPermissions)
    }
}
