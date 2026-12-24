// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Darwin
import Foundation
import Security

@MainActor
struct ApplicationUninstaller {
    enum CleanupPolicy: Equatable {
        case verified, unverified, shared, incomplete

        var allowsCleanup: Bool {
            self == .verified || self == .unverified
        }
    }

    typealias Confirmation = @MainActor (URL, [URL], CleanupPolicy) -> Set<URL>?

    @MainActor
    struct Environment {
        let applicationDirectories: [URL]
        let library: URL
        let isRunning: (URL, String) -> Bool
        let registeredApplications: (String) -> [URL]
        let hasVerifiedSignature: @MainActor (URL, String) async -> Bool
        let trash: (URL) throws -> Void
        let didComplete: (URL, Int) -> Void

        static var live: Self {
            let manager = FileManager.default
            return Self(
                applicationDirectories: [
                    URL(fileURLWithPath: "/Applications"),
                    manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
                ],
                library: manager.homeDirectoryForCurrentUser.appendingPathComponent("Library"),
                isRunning: { url, identifier in
                    NSWorkspace.shared.runningApplications.contains {
                        $0.bundleIdentifier == identifier || $0.bundleURL?.standardizedFileURL.path == url.path
                    }
                },
                registeredApplications: { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: $0) },
                hasVerifiedSignature: { await ApplicationUninstaller.verifyPublisher($0, identifier: $1) },
                trash: { url in _ = try manager.trashItem(at: url, resultingItemURL: nil) },
                didComplete: { url, count in ApplicationUninstallToast.shared.show(app: url, relatedCount: count) }
            )
        }
    }

    private struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
        let mode: mode_t
        let changeSeconds: Int
        let changeNanoseconds: Int
    }

    private struct Snapshot: Equatable {
        let url: URL
        let ancestors: [Identity]
        let identity: Identity
    }

    private struct Application {
        let snapshot: Snapshot
        let plist: Snapshot
        let plistData: Data
        let identifier: String
    }

    enum Failure: LocalizedError {
        case ineligible
        case changed
        case invalidSelection
        case trashApplication(String)
        case trashRelated(String, String)

        var errorDescription: String? {
            switch self {
            case .ineligible: "This application cannot be uninstalled. It may be running or protected, or its bundle may be invalid."
            case .changed: "The application or selected files changed. Nothing further was moved to Trash."
            case .invalidSelection: "The selected files were not offered for removal. Nothing was moved to Trash."
            case let .trashApplication(reason): "Could not move the application to Trash: \(reason)"
            case let .trashRelated(path, reason):
                "The application was moved to Trash, but could not move \(path): \(reason). Remaining files were not moved."
            }
        }
    }

    static func isEligible(_ item: LauncherApplicationResult) -> Bool {
        application(item, environment: .live) != nil
    }

    static func uninstall(_ item: LauncherApplicationResult, confirm: Confirmation) async throws {
        try await uninstall(item, environment: .live, confirm: confirm)
    }

    static func isEligible(_ item: LauncherApplicationResult, environment: Environment) -> Bool {
        application(item, environment: environment) != nil
    }

    static func uninstall(
        _ item: LauncherApplicationResult,
        environment: Environment,
        confirm: Confirmation
    ) async throws {
        guard let app = application(item, environment: environment) else { throw Failure.ineligible }
        let matches = relatedItems(identifier: app.identifier, library: environment.library)
        let policy = matches.isEmpty ? .unverified : await cleanupPolicy(for: app, environment: environment)
        let related = policy.allowsCleanup ? matches : []
        guard let selection = confirm(app.snapshot.url, related.map(\.url), policy) else { return }
        let selected = related.filter { selection.contains($0.url) }
        guard selected.count == selection.count else { throw Failure.invalidSelection }
        if !selected.isEmpty, await cleanupPolicy(for: app, environment: environment) != policy {
            throw Failure.changed
        }
        guard let current = application(item, environment: environment),
              current.snapshot == app.snapshot, current.plist == app.plist, current.plistData == app.plistData,
              selected.allSatisfy({ snapshot($0.url) == $0 }) else { throw Failure.changed }
        do {
            try environment.trash(app.snapshot.url)
        } catch {
            throw Failure.trashApplication(error.localizedDescription)
        }
        for entry in selected {
            guard snapshot(entry.url) == entry else {
                throw Failure.trashRelated(entry.url.path, "The item changed after confirmation.")
            }
            do {
                try environment.trash(entry.url)
            } catch {
                throw Failure.trashRelated(entry.url.path, error.localizedDescription)
            }
        }
        environment.didComplete(app.snapshot.url, selected.count)
    }

    private static func cleanupPolicy(for app: Application, environment: Environment) async -> CleanupPolicy {
        let registered = environment.registeredApplications(app.identifier)
        let scan = await scanInstallations(in: environment.applicationDirectories, registered: registered, for: app)
        switch scan {
        case .shared: return .shared
        case .incomplete: return .incomplete
        case .unique:
            guard !registered.isEmpty,
                  await environment.hasVerifiedSignature(app.snapshot.url, app.identifier) else { return .unverified }
            return .verified
        }
    }
}

extension ApplicationUninstaller {
    private enum InstallationScan {
        case unique, shared, incomplete
    }

    @concurrent
    private nonisolated static func scanInstallations(
        in directories: [URL], registered: [URL], for app: Application
    ) async -> InstallationScan {
        let url = app.snapshot.url
        func isTarget(_ candidate: URL) -> Bool {
            if candidate.path == url.path { return true }
            var info = stat()
            return stat(candidate.path, &info) == 0 && info.st_dev == app.snapshot.identity.device
                && info.st_ino == app.snapshot.identity.inode
        }
        guard registered.allSatisfy({ isTarget($0) }) else { return .shared }

        // Launch Services may not know about a newly copied app yet.
        for directory in directories {
            let result = scanDirectory(directory, identifier: app.identifier, isTarget: isTarget)
            if result != .unique { return result }
        }
        return .unique
    }

    private nonisolated static func scanDirectory(
        _ directory: URL, identifier: String, isTarget: (URL) -> Bool
    ) -> InstallationScan {
        var info = stat()
        if lstat(directory.path, &info) != 0 {
            // The user may never have created ~/Applications.
            return errno == ENOENT ? .unique : .incomplete
        }
        guard info.st_mode & S_IFMT == S_IFDIR else { return .incomplete }
        var complete = true
        guard let entries = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [], options: [.skipsPackageDescendants],
            errorHandler: { _, _ in
                complete = false
                return false
            }
        ) else { return .incomplete }
        for case let candidate as URL in entries where candidate.pathExtension.lowercased() == "app" {
            entries.skipDescendants()
            guard !isTarget(candidate) else { continue }
            guard let other = bundleIdentifier(at: candidate) else { return .incomplete }
            if other.caseInsensitiveCompare(identifier) == .orderedSame { return .shared }
        }
        return complete ? .unique : .incomplete
    }

    private nonisolated static func bundleIdentifier(at candidate: URL) -> String? {
        let plist = candidate.appendingPathComponent("Contents/Info.plist", isDirectory: false)
        guard let data = readPlist(plist),
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let values = object as? [String: Any],
              let identifier = values["CFBundleIdentifier"] as? String, !identifier.isEmpty else { return nil }
        return identifier
    }

    private nonisolated static func readPlist(_ url: URL) -> Data? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        // A path can change between the metadata check and open. Never follow links or wait on a FIFO.
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= 4 * 1024 * 1024 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        guard let data = try? file.read(upToCount: Int(info.st_size)), data.count == info.st_size else { return nil }
        return data
    }

    @concurrent
    private nonisolated static func verifyPublisher(_ url: URL, identifier: String) async -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        // Require Apple-distributed App Store code, not a third-party developer signature.
        // A Developer ID signature and self-asserted entitlement do not establish bundle ownership.
        let rule = """
        anchor apple and identifier "\(identifier)" \
        and certificate leaf[field.1.2.840.113635.100.6.1.9] exists
        """
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), requirement)
              == errSecSuccess else { return false }

        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) ==
            errSecSuccess,
            let values = info as? [String: Any],
            let entitlements = values[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else { return false }
        return publisherIsAuthorized(
            distributionAttested: true,
            team: values[kSecCodeInfoTeamIdentifier as String] as? String,
            applicationIdentifier: entitlements["com.apple.application-identifier"] as? String,
            identifier: identifier
        )
    }

    nonisolated static func publisherIsAuthorized(
        distributionAttested: Bool,
        team: String?,
        applicationIdentifier: String?,
        identifier: String
    ) -> Bool {
        guard distributionAttested, let team, !team.isEmpty else { return false }
        return applicationIdentifier == "\(team).\(identifier)"
    }

    private static func application(_ item: LauncherApplicationResult, environment: Environment) -> Application? {
        let url = item.bundleURL
        guard url.isFileURL, url.path == url.standardized.path, url.pathExtension.lowercased() == "app",
              environment.applicationDirectories.contains(where: { url.deletingLastPathComponent().path == $0.path }),
              let identifier = item.bundleIdentifier, validIdentifier(identifier),
              identifier != Bundle.main.bundleIdentifier, url.path != Bundle.main.bundleURL.standardizedFileURL.path,
              let app = snapshot(url), isDirectory(app.identity),
              let plist = snapshot(url.appendingPathComponent("Contents/Info.plist")), isRegular(plist.identity),
              let data = readPlist(plist.url),
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let values = object as? [String: Any],
              values["CFBundleIdentifier"] as? String == identifier,
              values["CFBundlePackageType"] as? String == "APPL",
              !environment.isRunning(url, identifier) else { return nil }
        return Application(snapshot: app, plist: plist, plistData: data, identifier: identifier)
    }

    private static func validIdentifier(_ identifier: String) -> Bool {
        let lower = identifier.lowercased()
        guard lower != "com.apple", !lower.hasPrefix("com.apple."), lower != "com.barut.omniwm",
              !lower.hasPrefix("com.barut.omniwm.") else { return false }
        let parts = identifier.split(separator: ".", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return parts.count > 1 && parts.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }
    }

    private static func relatedItems(identifier: String, library: URL) -> [Snapshot] {
        let paths = [
            "Preferences/\(identifier).plist", "Caches/\(identifier)",
            "Application Support/\(identifier)", "Saved Application State/\(identifier).savedState",
            "WebKit/\(identifier)", "HTTPStorages/\(identifier)", "Containers/\(identifier)"
        ]
        return paths.compactMap { path in
            let directory = !path.hasPrefix("Preferences/")
            guard let entry = snapshot(library.appendingPathComponent(path, isDirectory: directory)),
                  directory ? isDirectory(entry.identity) : isRegular(entry.identity) else { return nil }
            return entry
        }
    }

    private static func snapshot(_ url: URL) -> Snapshot? {
        guard url.isFileURL, url.path == url.standardized.path else { return nil }
        let components = url.pathComponents
        var path = ""
        var identities: [Identity] = []
        for (index, component) in components.enumerated().dropFirst() {
            path += "/" + component
            var info = stat()
            guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) != S_IFLNK else { return nil }
            // Unrelated changes in a parent folder must not invalidate the user's selection.
            let leaf = index == components.count - 1
            identities.append(Identity(
                device: info.st_dev, inode: info.st_ino, mode: info.st_mode,
                changeSeconds: leaf ? info.st_ctimespec.tv_sec : 0,
                changeNanoseconds: leaf ? info.st_ctimespec.tv_nsec : 0
            ))
        }
        guard let leaf = identities.popLast() else { return nil }
        return Snapshot(url: url, ancestors: identities, identity: leaf)
    }

    private static func isDirectory(_ identity: Identity) -> Bool {
        identity.mode & S_IFMT == S_IFDIR
    }

    private static func isRegular(_ identity: Identity) -> Bool {
        identity.mode & S_IFMT == S_IFREG
    }
}

@MainActor
private final class ApplicationUninstallToast {
    static let shared = ApplicationUninstallToast()
    private static let surfaceId = "application-uninstall-toast"
    private var panel: NSPanel?
    private var dismissalTask: Task<Void, Never>?

    func show(app: URL, relatedCount: Int) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main else { return }
        dismissalTask?.cancel()
        let panel = panel ?? makePanel()
        self.panel = panel

        let text: String
        if relatedCount == 0 {
            text = "\(app.lastPathComponent) moved to Trash."
        } else {
            let item = relatedCount == 1 ? "item" : "items"
            text = "\(app.lastPathComponent) and \(relatedCount) related \(item) moved to Trash."
        }
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingMiddle
        let width = min(max(label.fittingSize.width + 32, 180), screen.visibleFrame.width - 32)
        let height: CGFloat = 38
        label.frame = NSRect(x: 16, y: 9, width: width - 32, height: 20)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        content.layer?.cornerRadius = 9
        content.addSubview(label)
        panel.contentView = content
        let frame = screen.visibleFrame
        panel.setFrame(
            NSRect(x: frame.midX - width / 2, y: frame.maxY - height - 24, width: width, height: height),
            display: true
        )
        panel.orderFrontRegardless()
        dismissalTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(5))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.panel?.orderOut(nil)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        OwnedWindowRegistry.shared.register(
            panel,
            surfaceId: Self.surfaceId,
            policy: SurfacePolicy(
                kind: .columnModeToast,
                hitTestPolicy: .passthrough,
                capturePolicy: .excluded,
                suppressesManagedFocusRecovery: false
            )
        )
        return panel
    }
}
