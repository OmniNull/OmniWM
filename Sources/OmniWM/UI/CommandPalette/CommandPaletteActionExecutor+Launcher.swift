// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension LauncherEntry {
    var paletteApplication: LauncherApplicationResult? {
        guard kind == .application,
              let url = ApplicationCatalogFilter.resolvedBundleURL(LauncherPaths.expanded(path)) else { return nil }
        return LauncherApplicationResult(
            bundleURL: url, resolvedBundlePath: url.path, bundleIdentifier: Bundle(url: url)?.bundleIdentifier,
            displayName: name
        )
    }
}

@MainActor
extension CommandPaletteActionExecutor {
    func performLauncherAction(_ action: Action) {
        switch action {
        case let .openApplication(wmController, item, query):
            if let pid = environment.runningApplicationForResult(item),
               let handle = environment.mostRecentWindowForPID(wmController, pid),
               environment.navigateToApplicationWindow(wmController, handle)
            {
                environment.recordLauncherLaunch(wmController, item.id, query, item.displayName)
                return
            }
            environment.openApplication(item.bundleURL) { [weak self] failure in
                self?.completeLauncherOpen(failure, wmController, item.id, query, item.displayName)
            }
        case let .launchEntry(controller, entry, query):
            if entry.kind == .application {
                guard let item = entry.paletteApplication else {
                    environment.presentCommandFailure("The saved application is unavailable.")
                    return
                }
                perform(.openApplication(controller, item, query))
            } else {
                LauncherExecution.shared.run(entry, controller: controller, query: query)
            }
        case let .openFile(wmController, item, query):
            environment.openFile(item.fileURL) { [weak self] failure in
                self?.completeLauncherOpen(failure, wmController, item.id, query, item.displayName)
            }
        case let .revealApplication(url),
             let .revealFile(url):
            environment.revealInFinder(url)
        default:
            break
        }
    }

    private func completeLauncherOpen(
        _ failure: String?,
        _ wmController: WMController,
        _ targetID: String,
        _ query: String,
        _ displayName: String
    ) {
        if let failure {
            environment.presentCommandFailure(failure)
        } else {
            environment.recordLauncherLaunch(wmController, targetID, query, displayName)
        }
    }
}
