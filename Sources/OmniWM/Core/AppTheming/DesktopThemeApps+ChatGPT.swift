// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

enum ChatGPTThemeLoadState: Equatable {
    case readyAtLaunch, matchesSavedSettings, needsRelaunch, launchedAfterSave

    init(running: Bool, launched: Date?, saved: Date?) {
        guard running else { self = .readyAtLaunch
            return
        }
        guard let saved else { self = .matchesSavedSettings
            return
        }
        if let launched, launched >= saved {
            self = .launchedAfterSave
        } else {
            self = .needsRelaunch
        }
    }

    var message: String {
        switch self {
        case .readyAtLaunch: String(localized: "Light and dark colors are saved for the next time ChatGPT opens.")
        case .matchesSavedSettings: String(localized: "ChatGPT’s saved appearance already matches.")
        case .needsRelaunch: String(
                localized: "Both variants are saved. Choose Apply to Open ChatGPT to update the current window."
            )
        case .launchedAfterSave: String(localized: "ChatGPT started after the theme was saved.")
        }
    }
}

@MainActor
enum ChatGPTThemeRelaunch {
    enum Failure: LocalizedError {
        case didNotQuit

        var errorDescription: String? {
            String(localized: "ChatGPT is still open. Your theme is saved.")
        }
    }

    static func afterQuit(
        timeout: Duration = .seconds(8),
        requestQuit: () -> Bool,
        hasTerminated: () -> Bool,
        reopen: () async throws -> Void
    ) async throws {
        guard requestQuit() else { throw Failure.didNotQuit }
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !hasTerminated() {
            try await Task.sleep(until: min(ContinuousClock.now + .milliseconds(100), deadline), clock: .continuous)
            guard ContinuousClock.now < deadline else { throw Failure.didNotQuit }
        }
        try await reopen()
    }
}

extension DesktopThemeApps {
    @MainActor final class ChatGPTWindowSession {
        let target: NSRunningApplication
        private(set) var applied: [Bool: String] = [:]

        init(_ target: NSRunningApplication) {
            self.target = target
        }

        func apply(dark: Bool, digest: String, update: () async throws -> Void) async throws {
            guard applied[dark] != digest else { return }
            try Task.checkCancellation()
            try await update()
            applied[dark] = digest
        }
    }

    @MainActor struct ChatGPTAccess {
        static let managedDigestKey = "desktopTheme.chatGPTManagedDigest"
        static let lastWriteKey = "desktopTheme.chatGPTLastWrite"

        var defaults: UserDefaults = .standard
        var bundleURL: ()
            -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: DesktopThemeApp.chatGPT.bundleID) }
        var runningWindow: (URL) -> (app: NSRunningApplication?, matchesBundle: Bool) = { bundle in
            let instances = Self.runningApplications()
            let app = instances.first
            return (
                app,
                instances.count == 1 && app?.bundleURL?.resolvingSymlinksInPath() == bundle.resolvingSymlinksInPath()
            )
        }

        static func runningApplications() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: DesktopThemeApp.chatGPT.bundleID)
                .filter { !$0.isTerminated }
        }

        static func home(for engine: AppThemeEngine?) -> URL {
            if let path = engine?.environment.variables["CODEX_HOME"], path.hasPrefix("/") {
                return URL(fileURLWithPath: path)
            }
            return (engine?.policy.home ?? FileManager.default.homeDirectoryForCurrentUser)
                .appendingPathComponent(".codex")
        }

        func apply(
            _ selection: DesktopThemeSelection, home: URL, bundle: URL, store: AppThemeStateStore, replaceColors: Bool
        ) async throws {
            let result = try await DesktopChatGPTConfig.apply(
                selection, home: home, chatGPTBundle: bundle,
                expectedManagedDigest: defaults.string(forKey: Self.managedDigestKey),
                receipts: .init(directory: store.directory, home: home), replacingColors: replaceColors
            )
            defaults.set(result.managedDigest, forKey: Self.managedDigestKey)
            if let savedAt = result.savedAt { defaults.set(savedAt, forKey: Self.lastWriteKey) }
        }

        var importTheme: (NSRunningApplication, Bool, String) async throws -> Void = ChatGPTLiveAppearance.apply
    }
}
