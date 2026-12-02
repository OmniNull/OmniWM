// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum ShellTOMLImport {
    static func convert(_ data: Data, shellDirectory: URL) throws -> (source: Data, report: TOMLImportReport) {
        var report = TOMLImportReport()
        let value = try TOMLImport.luauValue(.table(TOMLImport.table(data)), at: "", report: &report)
        let source = Data("return \(value?.literal() ?? "{}")\n".utf8)
        guard case let .record(personal) = try ShellLuauDocument(source).value else {
            throw SettingsLuauError(message: "shell.toml did not convert to a table of settings.")
        }
        report.unresolved = problems(loading: personal, in: shellDirectory) + tomlPackages(in: shellDirectory)
        return (source, report)
    }

    private static func problems(loading personal: [String: SettingsLuauValue], in shellDirectory: URL) -> [String] {
        let selected = if case let .string(name)? = personal["profile"] { name } else { ShellDefaults.profile }
        var profiles = [selected]
        if case let .record(entries)? = personal[ShellConfig.profilesKey] {
            profiles += entries.keys.sorted().filter { $0 != selected }
        }
        var reported: [String] = []
        for profile in profiles {
            var found: [String] = []
            var inputs = ShellConfig.SourceFiles()
            if let config = ShellConfig.load(
                shellDirectory,
                profile: profile == selected ? nil : profile,
                personal: personal,
                problems: &found,
                inputs: &inputs
            ) {
                found += config.widgetReferences.filter { config.resolvedWidget($0) == nil }
                    .map { "shell.luau names a widget \($0) that is not in any widgets folder" }
            }
            for problem in found where !reported.contains(problem) {
                let entry = profile == selected ? problem : "Profile \(profile): \(problem)"
                if !reported.contains(entry) { reported.append(entry) }
            }
        }
        return reported
    }

    private static func tomlPackages(in shellDirectory: URL) -> [String] {
        var found: [String] = []
        for name in ShellProfiles.names(in: shellDirectory).dropFirst() {
            let folder = shellDirectory.appendingPathComponent(name, isDirectory: true)
            if exists(folder.appendingPathComponent("style.toml")),
               !exists(folder.appendingPathComponent(ShellStyleManifest.fileName))
            {
                found.append(
                    "Style \(name) still has only TOML files. Update it in Settings > Styles & Widgets if it is an official style, or convert it to Luau."
                )
            }
        }
        for theme in tomlFiles(in: shellDirectory.appendingPathComponent("themes", isDirectory: true)) {
            let name = theme.deletingPathExtension().lastPathComponent
            guard name != ShellWallpaperPalette.themeName else { continue }
            found
                .append(
                    "Theme \(name) is still themes/\(theme.lastPathComponent). Convert it to themes/\(name).luau to use it."
                )
        }
        for widget in entries(in: shellDirectory.appendingPathComponent("widgets", isDirectory: true)) {
            let files = tomlFiles(in: widget).map(\.lastPathComponent)
            guard !files.isEmpty else { continue }
            found.append(
                "Widget \(widget.lastPathComponent) still has \(files.joined(separator: ", ")), which OmniWM no longer reads."
            )
        }
        return found
    }

    private static func tomlFiles(in folder: URL) -> [URL] {
        entries(in: folder).filter { file in
            guard file.pathExtension == "toml" else { return false }
            let luau = file.lastPathComponent == "component.toml"
                ? folder.appendingPathComponent(ShellComponentCatalog.manifestName)
                : file.deletingPathExtension().appendingPathExtension("luau")
            return !exists(luau)
        }
    }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private static func entries(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
