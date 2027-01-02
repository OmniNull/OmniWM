// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellWidgetHost {
    func syncComponents() {
        guard let root = config.island?.root, let state = widgets[root], !state.isBarComponent else { return }
        syncComponents(of: state, from: scanning.prepared?.packages[root])
    }

    func syncComponents(of state: WidgetState, from package: ShellSourceScan.Package? = nil) {
        guard state.package != nil, !configurationCoordinator.packageAdmissionHeld else { return }
        guard state.lastFailure == nil || state.failureStage != .loading else {
            load(state, from: package)
            return
        }
        do {
            let source = try package?.source?.get() ?? widgetSource(of: state)
            applyComponentSource(
                source, fingerprint: package?.fingerprint ?? fingerprint(of: state.sourceURL), to: state
            )
        } catch {
            let failure = error as? ShellScriptFailure
                ?? ShellScriptFailure(kind: .compile, message: error.localizedDescription)
            report(state, failure, during: .components)
        }
    }

    func applyComponentSource(
        _ source: ShellWidgetSource, fingerprint: [String: SettingsFileAccess.Fingerprint], to state: WidgetState
    ) {
        state.assetPackages = source.assetPackages
        setDeclarations(source, of: state)
        state.fingerprint = fingerprint
        for instance in state.instances.values { instance.surface?.replaceAssets(source.assetPackages) }
        if popout?.widget == state.name { popout?.surface.replaceAssets(source.assetPackages) }
        for section in drawer?.sections ?? [] where section.widget == state.name {
            section.surface.replaceAssets(source.assetPackages)
        }
        state.mailbox?.yield(.components(source))
        if clearFailure(state, through: .components) {
            showFailures()
            publishToggleNames()
        }
    }

    func refreshAssets(at url: URL) {
        for surface in surfaces { surface.refreshAssets(at: url) }
        closingPopout?.surface.refreshAssets(at: url)
        for section in closingDrawer?.sections ?? [] { section.surface.refreshAssets(at: url) }
        dropFoundPictures()
    }

    func retryMissingFiles() {
        for surface in surfaces { surface.retryMissingFiles() }
        dropFoundPictures()
    }

    func syncPreviews() {
        let shown = showsPreviews
        for surface in surfaces { surface.showsPreviews = shown }
    }

    private var surfaces: [ShellWidgetSurface] {
        widgets.values.flatMap(surfaces(of:))
    }

    func surfaces(of state: WidgetState) -> [ShellWidgetSurface] {
        var surfaces = state.instances.values.compactMap(\.surface)
        if let popout, popout.widget == state.name { surfaces.append(popout.surface) }
        for section in drawer?.sections ?? [] where section.widget == state.name { surfaces.append(section.surface) }
        return surfaces
    }
}
