// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ShellRootSettings: Equatable, Sendable {
    static let fileName = "settings.luau"

    let widget: String
    let options: [String: ShellComponentOption]
    let network: [String]
    let purpose: String?
    let folder: URL
    let source: String

    // The schema of the widget OmniWM runs, plus the options of settings-only folders above it. A settings-only
    // folder has `settings.luau` but no widget of its own, so a style can add options to a widget it borrows. The
    // folder holding the effective `init.luau` owns the schema: layers below it are not inherited, and a component
    // folder above it does not replace it. Without any `init.luau`, the first full schema applies.
    static func load(_ widget: String, directories: [URL]) throws -> ShellRootSettings? {
        guard ShellComponentCatalog.validName(widget) else {
            throw ShellComponentCatalog.Failure("Invalid root widget name \(widget)")
        }
        let folders = directories.map { $0.appendingPathComponent("widgets/\(widget)") }
        let source = folders.firstIndex { contains($0, "init.luau") }
        let candidates = source.map { Array(folders[...$0]) } ?? folders
        let declared = candidates.filter { contains($0, fileName) }
        let base = source.map { candidates[$0] }.map { contains($0, fileName) ? $0 : nil }
            ?? declared.first { !isOptionsOnly($0) }
        return try declared.filter(isOptionsOnly)
            .reduce(base.map { try load(widget, folder: $0) }) { settings, folder in
                try adding(load(widget, folder: folder), to: settings)
            }
    }

    private static func contains(_ folder: URL, _ file: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path)
    }

    static func isOptionsOnly(_ folder: URL) -> Bool {
        ["init.luau", "component.luau"].allSatisfy {
            !FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
    }

    // Options already declared keep their meaning, and only the widget's own folder may declare capabilities.
    private static func adding(_ addition: ShellRootSettings, to settings: ShellRootSettings?) throws
        -> ShellRootSettings
    {
        guard addition.network.isEmpty, addition.purpose == nil else {
            throw ShellComponentCatalog.Failure(
                "\(addition.widget)/\(fileName) without init.luau can declare only options"
            )
        }
        guard let settings else { return addition }
        return ShellRootSettings(
            widget: settings.widget,
            options: settings.options.merging(addition.options) { own, _ in own },
            network: settings.network,
            purpose: settings.purpose,
            folder: settings.folder,
            source: settings.source
        )
    }

    static func load(_ widget: String, folder: URL) throws -> ShellRootSettings {
        let data = try SettingsFileAccess.readContents(at: folder.appendingPathComponent(fileName)).data
        guard data.count <= 256 * 1024 else {
            throw ShellComponentCatalog.Failure("\(widget)/\(fileName) is larger than 256 KiB")
        }
        let table = try ShellLiteralMetadata.fields(data, filename: "\(widget)/\(fileName)")
        if let key = table.keys.sorted().first(where: { $0 != "options" && $0 != "capabilities" }) {
            throw ShellComponentCatalog.Failure("\(widget)/\(fileName): unknown key \(key)")
        }
        let capabilities = try ShellComponentCatalog.rootCapabilities(table["capabilities"], place: widget)
        return try ShellRootSettings(
            widget: widget,
            options: ShellComponentCatalog.parseOptions(
                table["options"], place: widget,
                reservedNames: ShellComponentCatalog.reservedOptions.subtracting(["network"])
            ),
            network: capabilities.network,
            purpose: capabilities.purpose,
            folder: folder,
            source: ShellWidgetPrincipal.source(of: folder)
        )
    }

    func values(applying configured: [String: ShellComponentValue]) throws -> [String: ShellComponentValue] {
        var result = options.compactMapValues(\.defaultValue)
        for (key, value) in configured {
            guard let option = options[key], option.accepts(value) else {
                throw ShellComponentCatalog.Failure("Invalid root setting \(key) for \(widget)")
            }
            result[key] = value
        }
        return result
    }
}

extension ShellComponentCatalog {
    struct Entry: Equatable, Sendable {
        let widget: String
        let sources: [URL]
        let descriptor: ShellComponentDescriptor?
        let error: String?
    }

    static func installed(directories: [URL]) throws -> [Entry] {
        var sources: [String: [URL]] = [:]
        for directory in directories {
            for folder in ShellConfig.widgetFolders(in: directory) {
                let name = folder.lastPathComponent
                guard validName(name),
                      FileManager.default.fileExists(atPath: folder.appendingPathComponent(manifestName).path)
                else { continue }
                if sources[name] == nil, sources.count >= rootModuleLimit {
                    throw Failure("Installed component catalog exceeds \(rootModuleLimit) packages")
                }
                if sources[name]?.contains(folder) != true { sources[name, default: []].append(folder) }
            }
        }
        return sources.keys.sorted().map { name in
            do {
                return try Entry(
                    widget: name,
                    sources: sources[name] ?? [],
                    descriptor: load(name, directories: directories),
                    error: nil
                )
            } catch {
                return Entry(
                    widget: name,
                    sources: sources[name] ?? [],
                    descriptor: nil,
                    error: error.localizedDescription
                )
            }
        }
    }

    static let metadataByteLimit = 4 << 20

    static func catalogBytes(_ entries: [Entry]) throws -> [UInt8] {
        var writer = ShellValueWriter()
        writer.array(entries.count)
        for entry in entries {
            writer.map(8)
            writer.key("widget")
            writer.string(entry.widget)
            writer.key("title")
            writer.string(entry.descriptor?.title ?? entry.widget)
            writer.key("icon")
            writer.string(entry.descriptor?.icon ?? "exclamationmark.triangle")
            writer.key("views")
            ShellComponentValue.strings(entry.descriptor?.views ?? []).write(to: &writer)
            writer.key("options")
            writeOptions(entry.descriptor?.options ?? [:], to: &writer)
            writer.key("source")
            writer.string(entry.sources.first?.path ?? "")
            writer.key("overrides")
            ShellComponentValue.strings(entry.sources.dropFirst().map(\.path)).write(to: &writer)
            writer.key("error")
            if let error = entry.error { writer.string(error) } else { writer.null() }
            guard writer.bytes.count <= metadataByteLimit else { throw Failure("Component catalog exceeds 4 MiB") }
        }
        return writer.bytes
    }

    static func settingsBytes(_ options: [String: ShellComponentOption]) throws -> [UInt8] {
        var writer = ShellValueWriter()
        writeOptions(options, to: &writer)
        guard writer.bytes.count <= metadataByteLimit else { throw Failure("Root settings schema exceeds 4 MiB") }
        return writer.bytes
    }

    private static func writeOptions(_ options: [String: ShellComponentOption], to writer: inout ShellValueWriter) {
        writer.map(options.count)
        for key in options.keys.sorted() {
            guard let option = options[key] else { continue }
            writer.key(key)
            writer.map(8)
            writer.key("type")
            writer.string(option.kind.rawValue)
            writer.key("title")
            writer.string(option.title)
            writer.key("default")
            if let value = option.defaultValue { value.write(to: &writer) } else { writer.null() }
            writer.key("min")
            if let value = option.minimum { writer.number(value) } else { writer.null() }
            writer.key("max")
            if let value = option.maximum { writer.number(value) } else { writer.null() }
            writer.key("step")
            if let value = option.step { writer.number(value) } else { writer.null() }
            writer.key("maxLength")
            writer.number(Double(option.maxLength))
            writer.key("choices")
            ShellComponentValue.strings(option.choices).write(to: &writer)
        }
    }
}
