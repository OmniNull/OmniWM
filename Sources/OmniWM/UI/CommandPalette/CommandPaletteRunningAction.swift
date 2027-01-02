// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
protocol PaletteRunningApplication: AnyObject {
    var processIdentifier: pid_t { get }
    var localizedName: String? { get }
    var bundleURL: URL? { get }
    var bundleIdentifier: String? { get }
    var activationPolicy: NSApplication.ActivationPolicy { get }
    var isTerminated: Bool { get }
    func hide() -> Bool
    func terminate() -> Bool
    func forceTerminate() -> Bool
    func observeTermination(_ onExit: @escaping @MainActor @Sendable () -> Void) -> () -> Void
}

extension NSRunningApplication: PaletteRunningApplication {
    func observeTermination(_ onExit: @escaping @MainActor @Sendable () -> Void) -> () -> Void {
        let observation = observe(\.isTerminated, options: [.new]) { _, change in
            guard change.newValue == true else { return }
            Task { @MainActor in onExit() }
        }
        return { observation.invalidate() }
    }
}

@MainActor
enum CommandPaletteRunningAction: CaseIterable {
    case hide
    case quit
    case restart
    case forceQuit

    static func target(
        for item: LauncherApplicationResult, selection: CommandPaletteSelectionID?,
        environment: CommandPaletteEnvironment
    ) -> NSRunningApplication? {
        let pid: pid_t?
        if case let .window(token) = selection {
            pid = token.pid
        } else {
            pid = environment.runningApplicationForResult(item)
        }
        guard let pid, let app = environment.runningApplication(pid),
              eligible(app, for: item, environment: environment) else { return nil }
        return app
    }

    static func eligible(
        _ app: some PaletteRunningApplication, for item: LauncherApplicationResult,
        environment: CommandPaletteEnvironment
    ) -> Bool {
        guard !app.isTerminated, app.processIdentifier > 0, app.processIdentifier != environment.ownProcessIdentifier(),
              app.activationPolicy != .prohibited, let url = app.bundleURL, url.isFileURL, item.bundleURL.isFileURL
        else { return false }
        if let identifier = app.bundleIdentifier,
           identifier == environment.ownBundleIdentifier() || identifier == "com.apple.finder" { return false }
        let target = item.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
        return !target.path.hasPrefix("/System/Library/") && !target.path.hasPrefix("/usr/")
            && (url == item.bundleURL || url.standardizedFileURL.resolvingSymlinksInPath() == target)
    }

    func isAvailable(for app: some PaletteRunningApplication) -> Bool {
        self != .hide || app.activationPolicy == .regular
    }

    @discardableResult
    func perform(
        on item: LauncherApplicationResult, app: some PaletteRunningApplication, environment: CommandPaletteEnvironment
    ) -> Restart? {
        let failure = environment.presentCommandFailure
        guard Self.eligible(app, for: item, environment: environment), isAvailable(for: app) else {
            failure("The application is no longer available for this action.")
            return nil
        }
        switch self {
        case .hide:
            if !app.hide() { failure("Could not hide \(item.displayName).") }
        case .quit:
            if !app.terminate() { failure("Could not quit \(item.displayName).") }
        case .restart:
            let restart = Restart(target: app) { [open = environment.openApplication] in
                guard app.isTerminated else {
                    failure("\(item.displayName) did not quit, so it was not restarted.")
                    return
                }
                open(item.bundleURL) { if let message = $0 { failure(message) } }
            }
            guard app.terminate() else {
                restart.cancel()
                failure("Could not quit \(item.displayName).")
                return nil
            }
            restart.waitForExit(alreadyExited: app.isTerminated)
            return restart
        case .forceQuit:
            let name = app.localizedName.flatMap { $0.isEmpty ? nil : $0 }
                ?? item.bundleURL.deletingPathExtension().lastPathComponent
            guard environment.confirmForceQuit(name) else { return nil }
            guard Self.eligible(app, for: item, environment: environment), isAvailable(for: app) else {
                failure("The application is no longer available for this action.")
                return nil
            }
            if !app.forceTerminate() { failure("Could not force quit \(name).") }
        }
        return nil
    }

    @MainActor
    final class Restart {
        private static let timeout: TimeInterval = 30
        private var stopObserving: (() -> Void)?
        private var deadline: Timer?
        private let completion: () -> Void

        init(target: some PaletteRunningApplication, completion: @escaping () -> Void) {
            self.completion = completion
            stopObserving = target.observeTermination { [weak self] in self?.finish() }
        }

        func waitForExit(alreadyExited: Bool) {
            if alreadyExited {
                cancel()
                completion()
                return
            }
            let timer = Timer(
                timeInterval: Self.timeout,
                target: self,
                selector: #selector(finish),
                userInfo: nil,
                repeats: false
            )
            deadline = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        @objc func finish() {
            guard deadline != nil else { return }
            cancel()
            completion()
        }

        func cancel() {
            stopObserving?()
            stopObserving = nil
            deadline?.invalidate()
            deadline = nil
        }
    }
}
