// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension ShellAppRuntime {
    func deliverDesktop(_ submissions: borrowing [ShellDesktopSubmission]) {
        let package = package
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
            anchor: { [weak self] in self?.desktopSlot(for: $0)?.surface.desktopAnchor($1) },
            linkAccess: { [weak self, generation = package.services.generation] consent in
                guard let self, !closed else { return false }
                return ShellPermissionPrompts.allowsBackgroundLink(
                    consent, permissions: permissions, prompts: desktopPrompts, from: generation
                )
            }
        )
    }

    private func desktopSlot(for origin: ShellDesktopOrigin) -> Slot? {
        guard !closed, origin.widget == definition.id, origin.generation == Self.generation,
              origin.key.view == .window, case let .window(rootID) = origin.key.instance,
              let slot = slots[rootID], slot.surface.sourceID == origin.sourceID, slot.surface.visible,
              let window = slot.surface.view.window, window.isVisible, !window.isMiniaturized
        else { return nil }
        return slot
    }

    private func desktopSource(for origin: ShellDesktopOrigin) -> ShellDesktopSource? {
        guard let slot = desktopSlot(for: origin), let window = slot.surface.view.window else { return nil }
        let current: @MainActor () -> Bool = { [weak self, weak slot, weak window] in
            guard let self, let slot, let window else { return false }
            return desktopSlot(for: origin) === slot && slot.surface.view.window === window
        }
        return ShellDesktopSource(window: window, isCurrent: current) { [weak self, weak slot, weak window] child in
            guard let self, let slot, let window, current(), let beginDesktopFocus else {
                throw ShellResourceFailure("source_surface_unavailable")
            }
            let end = try beginDesktopFocus(window, child, slot)
            return { resume in end(resume && current()) }
        }
    }
}
