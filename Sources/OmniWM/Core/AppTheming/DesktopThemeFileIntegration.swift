// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
enum DesktopThemeFileIntegration {
    struct Approval {
        let before: String
        let after: String
    }

    struct WriteApproval {
        let gate: AppThemeEnabledTargets
        let approvals: [String: Approval]
    }

    static func plan(
        _ app: DesktopThemeApp, bundle: URL, selection: DesktopThemeSelection, engine: AppThemeEngine,
        obsidianVault: String?
    ) throws -> (AppThemeTarget, AppThemeEngine)? {
        let scheme = selection.palette.scheme(dark: selection.dark)
        if let path = app.editorSettingsPath {
            return (try DesktopCodeEditorTheme.target(app: app, path: path, scheme: scheme), engine)
        }
        var scopedEngine = engine
        switch app {
        case .iTerm2:
            return (try DesktopTerminalProfile.iTermTarget(scheme: scheme), engine)
        case .zed:
            return try DesktopZedTheme.plan(palette: selection.palette, engine: engine)
        case .lattice:
            guard DesktopLatticeTheme.supportsLiveReload(in: bundle) else {
                throw DesktopLatticeTheme.Failure.unsupportedVersion
            }
            return try DesktopLatticeTheme.plan(palette: selection.palette, engine: engine)
        case .obsidian:
            guard let obsidianVault, obsidianVault.hasPrefix("/"),
                  let directory = DesktopObsidianTheme.configDirectory(in: URL(fileURLWithPath: obsidianVault))
            else {
                return nil
            }
            scopedEngine.policy = engine.policy.restricted(to: directory)
            return (DesktopObsidianTheme.target(configDirectory: directory, palette: selection.palette), scopedEngine)
        case .xcode:
            let home = AppThemeOutputPolicy.resolve(engine.policy.home)
            let directory = home.appendingPathComponent("Library/Developer/Xcode/UserData/FontAndColorThemes")
            scopedEngine.policy = engine.policy.restricted(to: directory)
            let target = try DesktopXcodeTheme.target(
                directory: directory, scheme: scheme, dark: selection.dark,
                modern: DesktopXcodeTheme.supportsWorkspaceThemes(in: bundle)
            )
            return (target, scopedEngine)
        case .chrome:
            return (try DesktopChromeTheme.target(scheme: scheme), engine)
        default: return nil
        }
    }

    static func applyLiveTheme(
        _ app: DesktopThemeApp, selection: DesktopThemeSelection, engine: AppThemeEngine,
        to instance: NSRunningApplication
    ) async throws -> String? {
        let request: DesktopThemeLiveAppearance.Request
        var temporaryDirectory: URL?
        defer {
            if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
        }
        switch app {
        case .xcode:
            let scheme = selection.palette.scheme(dark: selection.dark)
            let file = try DesktopXcodeTheme.liveImport(scheme)
            let directory = AppThemeOutputPolicy.resolve(FileManager.default.temporaryDirectory)
                .appendingPathComponent("omniwm-xcode-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            temporaryDirectory = directory
            let url = directory.appendingPathComponent(file.name + ".xccolortheme")
            try file.data.write(to: url, options: .atomic)
            request = .xcode(name: file.name, source: url)
        case .chrome:
            let manifest = try engine.policy.destination(for: DesktopChromeTheme.directory + "/manifest.json")
            let folder = URL(fileURLWithPath: manifest.deletingLastPathComponent().path, isDirectory: true)
            request = .chrome(folder: folder)
        default: return nil
        }
        try await DesktopThemeLiveAppearance.apply(request, to: instance)
        return app == .chrome
            ? String(localized: "Submitted the theme to open Google Chrome. Check your active profile.")
            : String(localized: "Updated the theme in open \(app.name).")
    }

    static func review(
        _ app: DesktopThemeApp, selection: DesktopThemeSelection, engine: AppThemeEngine,
        context: (vault: String?, paths: [String]),
        apply: @escaping ([String: Approval]) -> Void
    ) throws -> AppThemingReview? {
        guard let bundle = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID),
              let (target, scopedEngine) = try plan(
                  app, bundle: bundle, selection: selection, engine: engine, obsidianVault: context.vault
              ) else { return nil }
        let preview = AppThemePreview(engine: scopedEngine, dark: selection.dark) { selection.palette }
        let changes = try preview.changes(for: target, onlyExisting: true).filter { context.paths.contains($0.display) }
        guard !changes.isEmpty else { return nil }
        let approvals = Dictionary(uniqueKeysWithValues: changes.compactMap { change in
            change.beforeDigest.map { (
                change.url.path,
                Approval(before: $0, after: AppThemeFileWriter.digest(change.after))
            ) }
        })
        let message = switch app {
        case .iTerm2: String(localized: "The existing profile will be backed up before replacement.")
        case .lattice: String(
                localized: "OmniWM will back up the listed files and select its palette in Lattice. Other Lattice settings won’t change."
            )
        case .zed,
             .obsidian,
             .xcode,
             .chrome:
            String(localized: "The existing theme file will be backed up before replacement.")
        default:
            String(localized: "Your \(app.name) settings will be backed up before the color entries are updated.")
        }
        return AppThemingReview(
            title: app == .iTerm2
                ? String(localized: "Replace iTerm2 Profile")
                : String(localized: "Replace \(app.name) Colors"),
            message: message,
            confirmTitle: String(localized: "Back Up and Replace"),
            changes: changes
        ) { apply(approvals) }
    }
}
