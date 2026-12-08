// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

@MainActor
protocol AppUpdateCoordinating: AnyObject {
    func checkForUpdatesManually()
}

protocol GitHubReleaseFetching: Sendable {
    func fetchLatestRelease(forCanary: Bool) async throws -> GitHubRelease?
}

@MainActor
protocol UpdateWindowControlling: AnyObject {
    var onWindowClosedWithoutAction: (() -> Void)? { get set }
    func show(configuration: UpdatePopupConfiguration)
    func close(markingActionHandled: Bool)
}

struct UpdatePopupConfiguration {
    let releaseTitle: String
    let currentVersion: String
    let latestVersion: String
    let publishedDateText: String?
    let releaseNotes: String
    let openReleasePage: () -> Void
    let homebrewUpdateCommand: String
    let copyCommand: () -> Void
    let skipThisVersion: () -> Void
    let notNow: () -> Void
    var installUpdate: (() -> Void)?
}

struct ReleaseVersion: Comparable, Equatable {
    let components: [Int]
    let normalizedString: String

    init?(_ rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let withoutPrefix: String
        if let first = trimmed.first, first == "v" || first == "V" {
            withoutPrefix = String(trimmed.dropFirst())
        } else {
            withoutPrefix = trimmed
        }

        guard !withoutPrefix.contains("-"), !withoutPrefix.contains("+") else {
            return nil
        }

        let rawComponents = withoutPrefix.split(separator: ".")
        guard !rawComponents.isEmpty else { return nil }

        var parsed: [Int] = []
        parsed.reserveCapacity(rawComponents.count)

        for component in rawComponents {
            guard !component.isEmpty,
                  component.allSatisfy(\.isNumber),
                  let value = Int(component)
            else {
                return nil
            }
            parsed.append(value)
        }

        while parsed.count > 1, parsed.last == 0 {
            parsed.removeLast()
        }

        components = parsed
        normalizedString = parsed.map(String.init).joined(separator: ".")
    }

    static func < (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0 ..< count {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right {
                return left < right
            }
        }
        return false
    }
}

struct GitHubRelease: Equatable {
    let tagName: String
    let name: String?
    let body: String
    let releasePageURL: URL
    let publishedAt: Date?
    var isPrerelease = false
    var isDraft = false
    var archive: ReleaseArchive?

    var version: ReleaseVersion? {
        ReleaseVersion(tagName)
    }

    var releaseTitle: String {
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedName, !trimmedName.isEmpty {
            return trimmedName
        }
        return tagName
    }

    static func isCanaryTag(_ tag: String) -> Bool {
        tag.range(of: #"^canary-\d{8}-\d{4}(?:-\d+-\d+)?$"#, options: .regularExpression) != nil
    }

    var isPublishedCanary: Bool {
        !isDraft && isPrerelease && publishedAt != nil && Self.isCanaryTag(tagName)
    }

    var skipKey: String {
        version?.normalizedString ?? tagName
    }

    var homebrewUpdateCommand: String {
        Self.isCanaryTag(tagName) ? "brew upgrade --cask omniwm@canary" : "brew upgrade omniwm"
    }

    func matches(installedVersion: String) -> Bool {
        if Self.isCanaryTag(tagName) {
            return installedVersion == tagName
        }
        return version != nil && ReleaseVersion(installedVersion) == version
    }

    func isNewer(than currentVersion: String) -> Bool {
        if isPublishedCanary {
            return Self.isCanaryTag(currentVersion)
                && tagName.compare(currentVersion, options: .numeric) == .orderedDescending
        }
        guard !isDraft, !isPrerelease,
              let version, let installedVersion = ReleaseVersion(currentVersion)
        else { return false }
        return version > installedVersion
    }
}

@MainActor
final class UpdateCoordinator: AppUpdateCoordinating {
    private enum AutomaticCheckSource {
        case automatic
        case manual
    }

    static let releasesPageURL = URL(string: "https://github.com/OmniNull/OmniWM/releases")!

    private let settings: SettingsStore
    private let runtimeState: RuntimeStateStore
    private let releaseService: any GitHubReleaseFetching
    private let currentVersionProvider: () -> String?
    private let nowProvider: () -> Date
    private let windowController: any UpdateWindowControlling
    private let infoAlertPresenter: (String, String) -> Void
    private let openURL: (URL) -> Void
    private let copyCommandToPasteboard: (String) -> Void
    private let installer: any AppUpdateInstalling

    private var automaticChecksStarted = false
    private var installTask: Task<Void, Never>?
    private var knownAvailableRelease: GitHubRelease?

    init(
        settings: SettingsStore,
        runtimeState: RuntimeStateStore = RuntimeStateStore(),
        releaseService: any GitHubReleaseFetching = GitHubReleaseService(
            userAgent: "OmniWM/" + (Bundle.main.appVersion ?? "unknown")
        ),
        currentVersionProvider: @escaping () -> String? = {
            Bundle.main.canaryReleaseTag ?? Bundle.main.appVersion
        },
        nowProvider: @escaping () -> Date = Date.init,
        windowController: any UpdateWindowControlling = UpdateWindowController.shared,
        infoAlertPresenter: @escaping (String, String) -> Void = { title, message in
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = title
            alert.informativeText = message
            alert.addButton(withTitle: String(localized: "OK"))
            NSApplication.shared.activate(ignoringOtherApps: true)
            _ = alert.runModal()
        },
        openURL: @escaping (URL) -> Void = { url in
            NSWorkspace.shared.open(url)
        },
        copyCommandToPasteboard: @escaping (String) -> Void = { command in
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(command, forType: .string)
        },
        installer: any AppUpdateInstalling = AppSelfUpdater()
    ) {
        self.settings = settings
        self.runtimeState = runtimeState
        self.releaseService = releaseService
        self.currentVersionProvider = currentVersionProvider
        self.nowProvider = nowProvider
        self.windowController = windowController
        self.infoAlertPresenter = infoAlertPresenter
        self.openURL = openURL
        self.copyCommandToPasteboard = copyCommandToPasteboard
        self.installer = installer
    }

    @discardableResult
    func startAutomaticChecks(
        alongside check: @escaping @MainActor (RuntimeStateStore) async -> Void
    ) -> Task<Void, Never>? {
        guard !automaticChecksStarted else { return nil }
        automaticChecksStarted = true
        let runtimeState = runtimeState

        return Task { @MainActor [weak self] in
            async let other: Void = check(runtimeState)
            await self?.performCheck(source: .automatic)
            await other
        }
    }

    func checkForUpdatesManually() {
        if let knownRelease = currentKnownAvailableRelease() {
            showUpdatePopup(for: knownRelease, source: .manual)
            return
        }

        Task { @MainActor [weak self] in
            await self?.performCheck(source: .manual)
        }
    }

    private func performCheck(source: AutomaticCheckSource) async {
        if source == .automatic {
            guard settings.updateChecksEnabled, shouldPerformAutomaticCheck() else { return }
        }

        guard let currentVersion = currentVersionProvider(),
              GitHubRelease.isCanaryTag(currentVersion) || ReleaseVersion(currentVersion) != nil
        else {
            if source == .manual {
                infoAlertPresenter(
                    String(localized: "Could Not Check for Updates"),
                    String(localized: "OmniWM could not determine its current version.")
                )
            }
            return
        }

        let checkStartedAt = nowProvider()
        do {
            let release = try await releaseService.fetchLatestRelease(
                forCanary: GitHubRelease.isCanaryTag(currentVersion)
            )
            if source == .automatic {
                runtimeState.updaterLastCheckedAt = checkStartedAt
            }
            handleFetchedRelease(release, currentVersion: currentVersion, source: source)
        } catch {
            if source == .automatic {
                runtimeState.updaterLastCheckedAt = checkStartedAt
                return
            }

            infoAlertPresenter(
                String(localized: "Could Not Check for Updates"),
                error.localizedDescription
            )
        }
    }

    private func handleFetchedRelease(
        _ release: GitHubRelease?,
        currentVersion: String,
        source: AutomaticCheckSource
    ) {
        guard let release, release.isNewer(than: currentVersion) else {
            knownAvailableRelease = nil
            if source == .manual {
                infoAlertPresenter(
                    String(localized: "You're Up to Date"),
                    String(
                        localized: "OmniWM \(currentVersion) is already the latest available release."
                    )
                )
            }
            return
        }

        knownAvailableRelease = release

        if source == .automatic,
           skippedReleaseTag == release.skipKey
        {
            return
        }

        showUpdatePopup(for: release, source: source)
    }

    private func showUpdatePopup(
        for release: GitHubRelease,
        source: AutomaticCheckSource
    ) {
        let currentVersion = currentVersionProvider() ?? "Unknown"
        let latestVersion = release.version?.normalizedString ?? release.tagName
        let publishedDateText = release.publishedAt.map(Self.formattedDate)
        let releaseNotes = release.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? String(localized: "No release notes were provided for this release.")
            : release.body

        var installUpdate: (() -> Void)?
        if release.archive != nil, installer.canInstall {
            installUpdate = { [weak self] in
                self?.handleInstall(release)
            }
        }

        windowController.onWindowClosedWithoutAction = { [weak self] in
            self?.handleNotNow(for: release, source: source)
        }
        windowController.show(
            configuration: UpdatePopupConfiguration(
                releaseTitle: release.releaseTitle,
                currentVersion: currentVersion,
                latestVersion: latestVersion,
                publishedDateText: publishedDateText,
                releaseNotes: releaseNotes,
                openReleasePage: { [weak self] in
                    self?.handleOpenReleasePage(for: release)
                },
                homebrewUpdateCommand: release.homebrewUpdateCommand,
                copyCommand: { [weak self] in
                    self?.copyCommandToPasteboard(release.homebrewUpdateCommand)
                },
                skipThisVersion: { [weak self] in
                    self?.handleSkipThisVersion(for: release)
                },
                notNow: { [weak self] in
                    self?.handleNotNowAndClose(for: release, source: source)
                },
                installUpdate: installUpdate
            )
        )
    }

    private func handleInstall(_ release: GitHubRelease) {
        if installTask != nil { return }
        installTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { installTask = nil } }
            do {
                if !installer.isInstalled(release) {
                    try await installer.install(release)
                }
                guard !Task.isCancelled else { return }
                windowController.close(markingActionHandled: true)
                try installer.relaunch()
            } catch {
                guard !Task.isCancelled else { return }
                windowController.close(markingActionHandled: true)
                let title = installer.isInstalled(release)
                    ? String(localized: "Could Not Relaunch OmniWM")
                    : String(localized: "Could Not Install Update")
                infoAlertPresenter(title, error.localizedDescription)
            }
        }
    }

    private func cancelInstall() {
        installTask?.cancel()
        installTask = nil
    }

    private func handleOpenReleasePage(for release: GitHubRelease) {
        cancelInstall()
        openURL(validatedReleasePageURL(for: release))
        windowController.close(markingActionHandled: true)
    }

    private func handleSkipThisVersion(for release: GitHubRelease) {
        cancelInstall()
        runtimeState.updaterSkippedReleaseTag = release.skipKey
        windowController.close(markingActionHandled: true)
    }

    private func handleNotNowAndClose(
        for release: GitHubRelease,
        source: AutomaticCheckSource
    ) {
        handleNotNow(for: release, source: source)
        windowController.close(markingActionHandled: true)
    }

    private func handleNotNow(
        for release: GitHubRelease,
        source: AutomaticCheckSource
    ) {
        cancelInstall()
        guard source == .automatic else { return }
        runtimeState.updaterSkippedReleaseTag = release.skipKey
    }

    private func shouldPerformAutomaticCheck() -> Bool {
        guard let lastCheckedAt = runtimeState.updaterLastCheckedAt else {
            return true
        }
        return nowProvider().timeIntervalSince(lastCheckedAt) >= 86_400
    }

    private func currentKnownAvailableRelease() -> GitHubRelease? {
        guard let release = knownAvailableRelease,
              let currentVersion = currentVersionProvider(),
              release.isNewer(than: currentVersion)
        else {
            knownAvailableRelease = nil
            return nil
        }
        return release
    }

    private var skippedReleaseTag: String? {
        runtimeState.updaterSkippedReleaseTag
    }

    private func validatedReleasePageURL(for release: GitHubRelease) -> URL {
        let url = release.releasePageURL
        guard let host = url.host,
              host.caseInsensitiveCompare("github.com") == .orderedSame,
              url.path.hasPrefix("/OmniNull/OmniWM/releases")
        else {
            return Self.releasesPageURL
        }
        return url
    }

    private static func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}

enum UpdateCoordinatorError: LocalizedError {
    case invalidResponse
    case invalidTag
    case badStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidTag:
            return String(localized: "GitHub returned an update tag OmniWM could not parse.")
        case .invalidResponse:
            return String(localized: "GitHub returned an invalid response.")
        case let .badStatus(statusCode):
            return String(localized: "GitHub returned HTTP \(statusCode) while checking for updates.")
        }
    }
}
