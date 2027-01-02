// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Observation

@MainActor @Observable
final class CommandPaletteRunningApplications {
    private var paths: Set<String>
    @ObservationIgnored private var observation: NSKeyValueObservation?

    init(read: @escaping @MainActor @Sendable () -> Set<String>) {
        paths = read()
        observation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.paths = read() }
        }
    }

    func contains(_ application: LauncherApplicationResult) -> Bool {
        paths.contains(application.resolvedBundlePath)
    }

    static func currentPaths() -> Set<String> {
        NSWorkspace.shared.runningApplications.reduce(into: []) { paths, app in
            guard app.activationPolicy != .prohibited, let bundle = app.bundleURL else { return }
            paths.insert(bundle.resolvingSymlinksInPath().path)
        }
    }
}

extension CommandPaletteController {
    func isRunning(_ application: LauncherApplicationResult) -> Bool {
        let running = runningApplications
            ?? CommandPaletteRunningApplications(read: environment.runningApplicationPaths)
        runningApplications = running
        return running.contains(application)
    }
}
