// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension CommandPaletteShellPresenter {
    private var desktopWindow: NSWindow? {
        guard !closed, published?.open == true, surface.visible,
              let window = surface.view.window, window.isVisible
        else { return nil }
        return window
    }

    func deliverDesktop(_ submissions: borrowing [ShellDesktopSubmission]) {
        guard let package else { return }
        guard desktopWindow != nil else {
            for index in submissions.indices { ShellDesktopServices.refuse(submissions[index], in: package) }
            return
        }
        let services: ShellDesktopServices
        if let desktopServices {
            services = desktopServices
        } else {
            services = ShellDesktopServices(
                resources: package.resourceStore, presentations: desktopPresentations ?? ShellDesktopPresentations()
            )
            desktopServices = services
        }
        services.deliver(
            submissions, package: package, source: { desktopSource(for: $0) },
            anchor: { [weak self] origin, resolution in
                guard let self, currentDesktopOrigin(origin) else { return nil }
                return surface.desktopAnchor(resolution)
            },
            linkAccess: { [
                weak self,
                permissions = package.permissions,
                generation = package.services.generation
            ] consent in
                guard let self, desktopWindow != nil,
                      self.package?.services.generation == generation else { return false }
                return ShellPermissionPrompts.allowsBackgroundLink(
                    consent, permissions: permissions, prompts: desktopPrompts, from: generation
                )
            }
        )
    }

    func retireDesktopSession() {
        let retired = desktopSourceID
        desktopSourceID = ShellInvocation.next()
        onDesktopSessionRetired?()
        desktopServices?.cancelPresentations(from: retired)
    }

    private func currentDesktopOrigin(_ origin: ShellDesktopOrigin) -> Bool {
        origin.widget == ShellWidgetHost.commandPaletteWidget && origin.generation == bitmapGeneration
            && origin.key == ShellTreeKey(bar: key, view: .popout) && origin.sourceID == desktopSourceID
            && desktopWindow != nil
    }

    private func desktopSource(for origin: ShellDesktopOrigin) -> ShellDesktopSource? {
        guard currentDesktopOrigin(origin), let window = desktopWindow else { return nil }
        let current: @MainActor () -> Bool = { [weak self, weak window] in
            guard let self, let window else { return false }
            return currentDesktopOrigin(origin) && desktopWindow === window
        }
        return ShellDesktopSource(window: window, isCurrent: current) { [weak self, weak window] child in
            guard let self, let window, current(), let beginDesktopFocus else {
                throw ShellResourceFailure("source_surface_unavailable")
            }
            let end = try beginDesktopFocus(window, child)
            return { resume in end(resume && current()) }
        }
    }
}
