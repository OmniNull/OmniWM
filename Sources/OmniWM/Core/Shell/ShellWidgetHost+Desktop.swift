// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension ShellWidgetHost {
    func deliverDesktop(_ submissions: borrowing [ShellDesktopSubmission], package: ShellWidgetPackage) {
        guard !submissions.isEmpty else { return }
        desktopServices.deliver(
            submissions, package: package, requiresCurrentOrigin: false,
            source: { desktopSource(for: $0) },
            anchor: { [weak self] in self?.desktopAnchor(for: $0, resolution: $1) }
        )
    }

    func deliverDesktop(
        _ submissions: borrowing [ShellDesktopSubmission], for menu: ShellHiddenBarMenu,
        package: ShellWidgetPackage
    ) {
        let surface: @MainActor (ShellDesktopOrigin) -> ShellWidgetSurface? = { [weak self, weak menu] origin in
            guard let self, let menu, hiddenBarMenu === menu, menu.tracePackage === package,
                  origin.widget == menu.popout.widget, origin.generation == package.generation,
                  origin.key == ShellTreeKey(bar: menu.popout.key, view: .popout),
                  menu.popout.surface.sourceID == origin.sourceID, menu.popout.surface.visible,
                  menu.popout.panel.isVisible else { return nil }
            return menu.popout.surface
        }
        desktopServices.deliver(
            submissions, package: package,
            source: { origin in
                guard let current = surface(origin) else { return nil }
                return desktopSource(for: current) { surface(origin) != nil }
            },
            anchor: { surface($0)?.desktopAnchor($1) },
            linkAccess: { [weak self, weak menu] consent in
                guard let self, let menu, hiddenBarMenu === menu else { return false }
                return ShellPermissionPrompts.allowsBackgroundLink(
                    consent, permissions: permissions, prompts: desktopPrompts, from: package.services.generation
                )
            }
        )
    }
}
