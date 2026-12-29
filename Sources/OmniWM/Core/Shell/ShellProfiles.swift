// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

enum ShellProfiles {
    private static let reserved: Set<String> = ["widgets", "themes", "shaders", "lib", "fonts", "strings"]

    static func names(in shellDirectory: URL) -> [String] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: shellDirectory.resolvingSymlinksInPath(),
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        let profiles = entries
            .filter { entry in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDirectory)
                    && isDirectory.boolValue
            }
            .map(\.lastPathComponent)
            .filter { !reserved.contains($0) && $0 != ShellDefaults.profile }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return [ShellDefaults.profile] + profiles
    }

    static func isStyleName(_ name: String) -> Bool {
        ShellConfig.isName(name) && !reserved.contains(name) && name != ShellDefaults.profile
    }

    static func problem(selecting name: String, in shellDirectory: URL) -> String? {
        let folder = shellDirectory.appendingPathComponent(name)
        guard ShellConfig.isName(name), FileManager.default.fileExists(atPath: folder.path) else {
            return "shell.luau: no profile folder named \(name)"
        }
        return ShellStyleManifest.problem(in: folder).map { "\(name)/\($0)" }
    }

    static func select(_ name: String, in shellDirectory: URL) throws -> Bool {
        guard names(in: shellDirectory).contains(name) else { throw CocoaError(.fileNoSuchFile) }
        _ = try ShellStyleManifest.load(in: shellDirectory.appendingPathComponent(name))
        if name == ShellDefaults.profile, try personalValues(in: shellDirectory)["profile"] == nil { return false }
        return try setNodes([(["profile"], .string(name))], in: shellDirectory)
    }

    static func key(_ key: String, of profile: String) -> [String] {
        [ShellConfig.profilesKey, profile, key]
    }

    static func themes(of config: ShellConfig) -> [String] {
        let layers = config.directories + [ShellDefaults.bundled].compactMap(\.self)
        let names = layers.flatMap(paletteFiles).map { $0.deletingPathExtension().lastPathComponent }
        let builtIn = ["native", ShellWallpaperPalette.themeName]
        return builtIn + Set(names).subtracting(builtIn)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func paletteFiles(in layer: URL) -> [URL] {
        let entries = try? FileManager.default.contentsOfDirectory(
            at: layer.appendingPathComponent(ShellStyleInstaller.themesFolder, isDirectory: true),
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        return (entries ?? []).filter { $0.pathExtension == "luau" }
    }

    static func selectTheme(
        _ name: String, scheme: ShellWallpaperScheme? = nil, profile: String? = nil, in shellDirectory: URL
    ) throws -> Bool {
        let config = try config(profile: profile, in: shellDirectory)
        guard themes(of: config).contains(name) else { throw CocoaError(.fileNoSuchFile) }
        var changes: [([String], SettingsLuauValue?)] = []
        if name != config.themeName {
            changes.append((key("theme", of: config.profile), name == config.styleThemeName ? nil : .string(name)))
        }
        if let scheme, scheme != config.wallpaperScheme {
            changes.append((key("scheme", of: config.profile), .string(scheme.rawValue)))
        }
        guard !changes.isEmpty else { return false }
        return try setNodes(changes, in: shellDirectory)
    }

    static func setAdaptivePalette(_ enabled: Bool, profile: String?, in shellDirectory: URL) throws -> Bool {
        let config = try config(profile: profile, in: shellDirectory)
        guard enabled != config.usesAdaptivePalette else { return false }
        return try setNodes(
            [(key("adaptivePalette", of: config.profile), enabled ? .boolean(true) : nil)],
            in: shellDirectory
        )
    }

    static func selectScheme(
        _ scheme: ShellWallpaperScheme, profile: String? = nil, in shellDirectory: URL
    ) throws -> Bool {
        let config = try config(profile: profile, in: shellDirectory)
        guard scheme != config.wallpaperScheme else { return false }
        return try setNodes(
            [(key("scheme", of: config.profile), .string(scheme.rawValue))],
            in: shellDirectory
        )
    }

    static func config(profile: String?, in shellDirectory: URL) throws -> ShellConfig {
        guard let profile else { return ShellConfig.resolve(shellDirectory: shellDirectory) }
        var problems: [String] = []
        guard let config = ShellConfig.load(profile: profile, shellDirectory: shellDirectory, problems: &problems),
              config.profile == profile
        else { throw ShellBarLayout.Unreadable(problem: problems.last ?? profile) }
        return config
    }

    static func selected(in shellDirectory: URL) throws -> String? {
        guard case let .string(name)? = try personalValues(in: shellDirectory)["profile"] else { return nil }
        return name
    }

    static func preparePaletteRemoval(_ name: String, in shellDirectory: URL) throws -> ShellLuauConfirmation? {
        let personal = try personalDocument(in: shellDirectory)
        let profiles: [String: SettingsLuauValue] = if case let .record(values)? = personal?
            .value[ShellConfig.profilesKey]
        {
            values
        } else {
            [:]
        }
        let target = ShellStyleInstaller.paletteFile(name, in: shellDirectory)
        var candidates = Set(names(in: shellDirectory)).union(profiles.keys)
        if case let .string(selected)? = personal?.value["profile"], ShellConfig.isName(selected) {
            candidates.insert(selected)
        }
        let changes = candidates.sorted().compactMap { profile -> ([String], SettingsLuauValue?)? in
            let override = profiles[profile]?["theme"]
            if let override {
                guard case let .string(value) = override,
                      selectsPalette(value, removing: name, target: target, in: shellDirectory)
                else { return nil }
            }
            if let inherited = inheritedTheme(of: profile, in: shellDirectory),
               selectsPalette(inherited, removing: name, target: target, in: shellDirectory)
            {
                return (key("theme", of: profile), .string("native"))
            }
            return override == nil ? nil : (key("theme", of: profile), nil)
        }
        guard !changes.isEmpty else { return nil }
        return try ShellLuauDocument.prepareWrite(changes, in: shellDirectory, basedOn: personal)
    }

    private static func selectsPalette(_ value: String, removing name: String, target: URL, in directory: URL) -> Bool {
        guard ShellConfig.isName(value) else { return false }
        return value == name || ShellStyleInstaller.isSameItem(
            ShellStyleInstaller.paletteFile(value, in: directory),
            target
        )
    }

    private static func inheritedTheme(of profile: String, in directory: URL) -> String? {
        guard ShellConfig.isName(profile) else { return nil }
        var inputs = ShellConfig.SourceFiles()
        var problems: [String] = []
        return ShellConfig.load(directory, profile: profile, personal: [:], problems: &problems, inputs: &inputs)?
            .styleThemeName
    }

    static func setCalendar(_ id: String, hidden: Bool, in directory: URL) throws -> Bool {
        let key = ShellConfig.hiddenCalendarsKey
        var ids = try ShellConfig.hiddenCalendars(in: personalValues(in: directory)[key])
        guard ids.contains(id) != hidden else { return false }
        if hidden { ids.insert(id) } else { ids.remove(id) }
        let value: SettingsLuauValue? = ids.isEmpty ? nil : .list(ids.sorted().map(SettingsLuauValue.string))
        return try setNodes([([key], value)], in: directory)
    }

    static func sharedWeather(in shellDirectory: URL) throws -> ShellWeatherLocation? {
        guard let weather = try personalValues(in: shellDirectory)["weather"] else { return nil }
        var config = ShellConfig()
        var problems: [String] = []
        ShellConfig.applyServices(["weather": weather], to: &config, &problems)
        return config.weather
    }

    static func widgetLayers(
        _ widget: String, profile: String, in shellDirectory: URL
    ) throws -> (personal: [String: SettingsLuauValue], inherited: ShellConfig?) {
        var personal: [String: SettingsLuauValue] = [:]
        if case let .record(root) = try personalValues(in: shellDirectory),
           case let .record(profiles)? = root[ShellConfig.profilesKey],
           case let .record(settings)? = profiles[profile],
           case let .record(widgets)? = settings["widgets"],
           case let .record(table)? = widgets[widget]
        {
            personal = table
        }
        var inputs = ShellConfig.SourceFiles()
        var problems: [String] = []
        let inherited = ShellConfig.load(
            shellDirectory, profile: profile, personal: [:], problems: &problems, inputs: &inputs
        )
        return (personal, inherited)
    }

    private static func personalValues(in shellDirectory: URL) throws -> SettingsLuauValue {
        try personalDocument(in: shellDirectory)?.value ?? .record([:])
    }

    private static func personalDocument(in shellDirectory: URL) throws -> ShellLuauDocument? {
        let url = shellDirectory.appendingPathComponent("shell.luau")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try ShellLuauDocument.load(at: url)
    }

    static func setNodes(_ entries: [([String], SettingsLuauValue?)], in shellDirectory: URL) throws -> Bool {
        try ShellLuauDocument.write(entries, in: shellDirectory)
    }

    static func resetMonitor(
        _ row: MonitorBarSettings,
        key: String?,
        profile: String,
        in directory: URL
    ) throws -> Bool {
        var inputs = ShellConfig.SourceFiles()
        var problems: [String] = []
        var inherited: [SettingsLuauValue] = []
        for layer in ShellConfig.directories(for: profile, in: directory).dropFirst() {
            guard let values = ShellConfig.layer(in: layer, packageRoot: layer, files: &inputs, &problems)
            else { throw ShellBarLayout.Unreadable(problem: problems.last ?? profile) }
            if let value = values["monitorBarOverrides"] {
                inherited = value.shellArray ?? []
                break
            }
        }
        let document = try personalDocument(in: directory)
        let personal = document?.value[ShellConfig.profilesKey]?[profile]?["monitorBarOverrides"]
        var rows: [SettingsLuauValue]
        switch personal {
        case let .list(values): rows = values
        case nil: rows = inherited
        default: return false
        }
        let output = OutputId(override: row)
        let matches = rows.indices.filter { index in
            guard let current = try? rows[index].decode(MonitorBarSettings.self) else { return false }
            return current.id == row.id && OutputId(override: current) == output
        }
        guard matches.count == 1, let index = matches.first,
              case var .record(fields) = rows[index] else { return false }
        if let key {
            guard fields.removeValue(forKey: key) != nil else { return false }
            rows[index] = .record(fields)
        }
        if key == nil || fields.keys
            .allSatisfy({ ["id", "monitorName", "monitorDisplayUUID", "monitorDisplayId"].contains($0) })
        {
            rows.remove(at: index)
        }
        let node: SettingsLuauValue? = rows.isEmpty && inherited.isEmpty ? nil : .list(rows)
        return try ShellLuauDocument.write(
            [(Self.key("monitorBarOverrides", of: profile), node)],
            in: directory,
            basedOn: document
        )
    }
}

extension ShellProfiles {
    private static func isManaged(_ profile: URL) -> Bool {
        FileManager.default.fileExists(atPath: profile.appendingPathComponent(".manifest.json").path)
    }

    static func eject(_ item: String, config: ShellConfig, shellDirectory: URL) throws -> URL? {
        let profile = shellDirectory.appendingPathComponent(config.profile, isDirectory: true)
        let path: String
        let source: URL
        if item.hasPrefix("lib/") {
            let parts = item.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count > 1, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  !item.contains("\\"), let file = config.file(item) ?? ShellDefaults.bundledFile(item)
            else { throw CocoaError(.fileNoSuchFile) }
            path = item
            source = file
        } else {
            guard ShellComponentCatalog.validName(item),
                  let entry = config.file("widgets/\(item)/component.luau")
                  ?? config.widget(item) ?? ShellConfig.bundledWidget(item)
            else { throw CocoaError(.fileNoSuchFile) }
            path = "widgets/\(item)"
            source = entry.deletingLastPathComponent()
        }
        let own = shellDirectory.appendingPathComponent(path)
        let target = (isManaged(profile) ? shellDirectory : profile)
            .appendingPathComponent(path, isDirectory: !item.hasPrefix("lib/"))
        guard source.standardizedFileURL.path != own.standardizedFileURL.path,
              !FileManager.default.fileExists(atPath: target.path)
        else { return nil }
        try SettingsFileAccess.ensureDirectoryExists(at: target.deletingLastPathComponent())
        try FileManager.default.copyItem(at: source, to: target)
        return target
    }

    static func create(_ widget: String, in shellDirectory: URL) throws -> Bool {
        var problems: [String] = []
        guard let config = ShellConfig.load(shellDirectory: shellDirectory, problems: &problems) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard ShellStyleInstaller.widgetFolder(widget, in: shellDirectory) == nil else { return false }
        let profile = shellDirectory.appendingPathComponent(config.profile, isDirectory: true)
        let receipt = profile.appendingPathComponent(ShellStyleInstaller.receiptName)
        let replaceable = config.profile == ShellDefaults.profile || isManaged(profile)
            || FileManager.default.fileExists(atPath: receipt.path)
        let folder = (replaceable ? shellDirectory : profile)
            .appendingPathComponent("widgets/\(widget)", isDirectory: true)
        try SettingsFileAccess.ensureDirectoryExists(at: folder)
        try SettingsFileAccess.writeAtomically(
            Data(starter(widget).utf8),
            at: folder.appendingPathComponent("init.luau")
        )
        return true
    }

    private static func starter(_ widget: String) -> String {
        """
        --!strict
        function render(ctx: Context)
            return ui.row{ gap = 6, pad = 2, radius = 4, hover = "foreground/0.12", onClick = ui.popout,
                ui.symbol{ name = "sparkles" },
                ui.text{ text = "\(widget)" } }
        end

        function popout(ctx: Context)
            return ui.column{ gap = 6, pad = 12,
                ui.text{ text = "\(widget)", style = "bold" },
                ui.text{ text = ctx.data.date .. " " .. ctx.data.clock, color = "secondaryForeground" } }
        end

        function trigger(ctx: Context, event: TriggerEvent)
            omniwm.log("trigger", event.name, event.value)
        end

        """
    }

    @MainActor
    static func openFolder(_ shellDirectory: URL) {
        do {
            try SettingsFileAccess.ensureDirectoryExists(at: shellDirectory)
            NSWorkspace.shared.open(shellDirectory)
        } catch {
            Log.shell.error("Failed to open \(shellDirectory.path): \(error.localizedDescription)")
        }
    }
}
