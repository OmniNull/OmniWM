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
        for instance in state.instances.values { instance.surface?.assetFolders = source.assetPackages }
        if popout?.widget == state.name { popout?.surface.assetFolders = source.assetPackages }
        for section in drawer?.sections ?? [] where section.widget == state.name {
            section.surface.assetFolders = source.assetPackages
        }
        state.mailbox?.yield(.components(source))
        if clearFailure(state, through: .components) {
            refreshSlots()
            onLayoutChange()
            publishToggleNames()
        }
    }

    func refreshAssets(at url: URL) {
        for state in widgets.values {
            for instance in state.instances.values {
                instance.surface?.refreshAssets(at: url)
            }
        }
        popout?.surface.refreshAssets(at: url)
        closingPopout?.surface.refreshAssets(at: url)
        for section in drawer?.sections ?? [] { section.surface.refreshAssets(at: url) }
        for section in closingDrawer?.sections ?? [] { section.surface.refreshAssets(at: url) }
    }
}
