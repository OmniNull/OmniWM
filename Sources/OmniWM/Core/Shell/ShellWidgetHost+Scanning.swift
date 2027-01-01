// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellWidgetHost {
    struct SourceScanning {
        let loader = ShellWidgetSourceLoader()
        var revision: UInt64 = 0
        var pending = false
        var configuration: ShellSourceScan.Configuration?
        var task: Task<Void, Never>?
        var prepared: ShellSourceScan?
    }

    func scanSources(for loaded: ShellSourceScan.Configuration? = nil) {
        scanning.revision &+= 1
        scanning.configuration = loaded
        scanning.pending = true
        guard scanning.task == nil else { return }
        scanning.task = Task { [weak self] in await self?.runScans() }
    }

    func stopScanning() {
        scanning.task?.cancel()
        scanning.task = nil
        scanning.pending = false
        scanning.configuration = nil
    }

    func adopt(_ loaded: ShellConfigurationInputs.Prepared) async {
        guard started, !loaded.config.placesSameWidgets(as: config) else { return }
        scanSources(for: .init(loaded))
        await scanning.task?.value
    }

    func scanRequest(
        for loaded: ShellSourceScan.Configuration? = nil, reloadsConfiguration: Bool = false,
        barSnapshot: [ShellBarKey: ShellBarData]? = nil
    ) -> ShellSourceScan.Request {
        ShellSourceScan.Request(
            shellDirectory: shellDirectory, config: config, configuration: loaded, configVersions: configVersions,
            reloadsConfiguration: reloadsConfiguration, trips: trips,
            loaded: widgets.mapValues { .init(sourceURL: $0.sourceURL, fingerprint: $0.fingerprint) },
            placesBarComponents: !(barSnapshot ?? bars).isEmpty
        )
    }

    private func runScans() async {
        while scanning.pending, started, outbox != nil, !configurationCoordinator.packageAdmissionHeld,
              !Task.isCancelled
        {
            let revision = scanning.revision
            let scan = await scanning.loader.scan(scanRequest(
                for: scanning.configuration,
                reloadsConfiguration: scanning.configuration == nil
                    && configurationWriter?.deferReloadIfWriting() != true
            ))
            guard !Task.isCancelled, scanning.revision == revision, !configurationCoordinator.packageAdmissionHeld
            else { continue }
            scanning.pending = false
            scanning.configuration = nil
            scanning.prepared = scan
            let rescanned = scan.configuration.map { finishReload($0) } ?? false
            if !rescanned {
                let missing = missingWidgets
                rescan(reloadConfiguration: false)
                if missingWidgets != missing { onLayoutChange() }
            }
            scanning.prepared = nil
        }
        if !Task.isCancelled { scanning.task = nil }
    }
}
