// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
enum CommandPaletteRunningAction: String, CaseIterable {
    case hide
    case quit
    case restart

    static func available(for item: LauncherApplicationResult, runtime: Runtime) -> [Self] {
        eligibleApplication(for: item, runtime: runtime) == nil ? [] : allCases
    }

    func perform(on item: LauncherApplicationResult, environment: CommandPaletteEnvironment, runtime: Runtime) async {
        guard let app = Self.eligibleApplication(for: item, runtime: runtime) else {
            environment.presentCommandFailure("The application is no longer available for this action.")
            return
        }
        switch self {
        case .hide:
            if !app.hide() {
                environment.presentCommandFailure("Could not hide \(item.displayName).")
            }
        case .quit,
             .restart:
            guard app.terminate() else {
                environment.presentCommandFailure("Could not quit \(item.displayName).")
                return
            }
            guard self == .restart else { return }
            for _ in 0 ..< 120 {
                if app.isTerminated() { break }
                do {
                    try await runtime.sleep()
                } catch {
                    return
                }
            }
            guard app.isTerminated() else {
                environment.presentCommandFailure("\(item.displayName) did not quit, so it was not restarted.")
                return
            }
            environment.openApplication(item.bundleURL) { failure in
                if let failure { environment.presentCommandFailure(failure) }
            }
        }
    }

    private static func eligibleApplication(for item: LauncherApplicationResult, runtime: Runtime) -> Application? {
        let target = item.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
        guard target.isFileURL, let app = runtime.application(item),
              !app.isTerminated(), app.pid > 0, app.pid != runtime.ownPID, app.isRegular,
              app.bundleURL?.standardizedFileURL.resolvingSymlinksInPath() == target,
              !target.path.hasPrefix("/System/Library/"), !target.path.hasPrefix("/usr/")
        else { return nil }
        if let identifier = app.bundleIdentifier,
           identifier == runtime.ownBundleIdentifier || identifier == "com.apple.finder" { return nil }
        return app
    }

    struct Application {
        let pid: pid_t
        let bundleURL: URL?
        let bundleIdentifier: String?
        let isRegular: Bool
        let isTerminated: () -> Bool
        let hide: () -> Bool
        let terminate: () -> Bool
    }

    struct Runtime {
        let application: (LauncherApplicationResult) -> Application?
        let ownPID: pid_t
        let ownBundleIdentifier: String?
        let sleep: () async throws -> Void

        @MainActor
        static func live(_ environment: CommandPaletteEnvironment) -> Self {
            Self(
                application: { item in
                    guard let pid = environment.runningApplicationForResult(item),
                          let app = environment.runningApplication(pid) else { return nil }
                    return Application(
                        pid: pid,
                        bundleURL: app.bundleURL,
                        bundleIdentifier: app.bundleIdentifier,
                        isRegular: app.activationPolicy == .regular,
                        isTerminated: { app.isTerminated },
                        hide: { app.hide() },
                        terminate: { app.terminate() }
                    )
                },
                ownPID: environment.ownProcessIdentifier(),
                ownBundleIdentifier: environment.ownBundleIdentifier(),
                sleep: { try await Task.sleep(for: .milliseconds(250)) }
            )
        }
    }
}
