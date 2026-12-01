// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import TOML

enum SettingsTOMLImport {
    private struct Failure: LocalizedError {
        let message: String

        var errorDescription: String? {
            message
        }
    }

    @MainActor
    static func convert(
        _ data: Data, monitorProvider: () -> [Monitor]
    ) throws -> (source: Data, report: TOMLImportReport) {
        do {
            return try convertSettings(data, monitorProvider: monitorProvider)
        } catch let error as TOMLDecodingError {
            throw Failure(message: error.description)
        } catch let error as DecodingError {
            throw Failure(message: SettingsLuauError.diagnosticDescription(for: error, root: "settings.toml"))
        }
    }

    @MainActor
    private static func convertSettings(
        _ data: Data, monitorProvider: () -> [Monitor]
    ) throws -> (source: Data, report: TOMLImportReport) {
        var settings = try TOMLImport.table(data)
        var report = TOMLImportReport()
        let version = try schemaVersion(settings["schemaVersion"])
        let hotkeyOrigins = try SettingsTOMLMigration.migrate(&settings, from: version, report: &report)
        settings.removeValue(forKey: "schemaVersion")
        noteReshapes(in: settings, report: &report)
        retireSettings(in: &settings, report: &report)

        let export = try decodeProjected(
            .table(settings), hotkeyOrigins: hotkeyOrigins, migratedRouting: version <= 2, report: &report
        )
        let source = try SettingsLuauDocument.initialSource(export)
        let document = try SettingsLuauDocument(source)
        try SettingsFilePersistence.validate(document.export, monitorProvider: monitorProvider)
        return (source, report)
    }

    private static func decodeProjected(
        _ root: TOMLNode, hotkeyOrigins: [Int?]?, migratedRouting: Bool, report: inout TOMLImportReport
    ) throws -> SettingsExport {
        guard let projected = TOMLImport.luauValue(root, at: "", report: &report) else {
            throw Failure(message: "settings.toml must contain a settings table.")
        }
        if migratedRouting {
            report.unknown = report.unknown.map(originalRoutingPath)
        }
        let path = { (keys: [any CodingKey]) in
            let location = sourcePath(keys, in: root, hotkeyOrigins: hotkeyOrigins)
            return migratedRouting ? originalRoutingPath(location) : location
        }
        var unknown: [String] = []
        do {
            let export = try SettingsLuauDocument.decodeExport(projected) { codingPath in
                unknown.append("\(path(codingPath)) is unknown and was left in the original file.")
            }
            report.unknown.append(contentsOf: unknown)
            return export
        } catch let error as DecodingError {
            throw Failure(message: SettingsLuauError.diagnosticDescription(
                for: error, root: "settings.toml", displayPath: path
            ))
        }
    }

    private static func schemaVersion(_ node: TOMLNode?) throws -> Int {
        guard let node else { return 0 }
        guard case let .integer(version) = node, version >= 0 else {
            throw Failure(message: "schemaVersion must be a nonnegative integer.")
        }
        let supported = SettingsTOMLMigration.currentSchemaVersion
        guard version <= supported else {
            throw Failure(
                message: "schemaVersion \(version) is newer than the latest supported version (\(supported))."
            )
        }
        return Int(version)
    }

    private static func noteReshapes(in settings: [String: TOMLNode], report: inout TOMLImportReport) {
        if case let .table(niri) = settings["niri"] {
            switch niri["defaultContainerPrimarySpan"] {
            case .integer,
                 .float:
                report.changed.append("niri.defaultContainerPrimarySpan is now a custom span.")
            default:
                break
            }
        }
        if case let .table(gestures) = settings["gestures"] {
            switch gestures["windowGestureSensitivity"] {
            case .integer,
                 .float:
                report.changed.append("gestures.windowGestureSensitivity now sets window resize speed.")
            default:
                break
            }
        }
    }

    private static func retireSettings(in settings: inout [String: TOMLNode], report: inout TOMLImportReport) {
        let retiredFields: [(String, [String])] = [
            ("appearance", ["mode"]),
            ("gestures", [
                "mouseMoveModifierKey", "mouseResizeModifierKey", "resizePreviewStyle",
                "adoptNativeResize", "adoptNativeMoveAcrossDisplays"
            ]),
            (
                "niri",
                ["macOSFusion", "macOSFusionModifier", "naturalWindowDrag", "naturalWindowDragModifier", "edgePeek"]
            ),
            ("commandPalette", ["modifier"]),
            ("appTheming", ["herdr"])
        ]
        for (section, keys) in retiredFields {
            guard case var .table(fields) = settings[section] else { continue }
            for key in keys where fields.removeValue(forKey: key) != nil {
                noteRetired(key, in: section, report: &report)
            }
            settings[section] = .table(fields)
        }
        if case var .array(overrides) = settings["monitorNiriOverrides"] {
            for index in overrides.indices {
                guard case var .table(fields) = overrides[index],
                      fields.removeValue(forKey: "edgePeek") != nil else { continue }
                noteRetired("edgePeek", in: "monitorNiriOverrides[\(index)]", report: &report)
                overrides[index] = .table(fields)
            }
            settings["monitorNiriOverrides"] = .array(overrides)
        }
        disableHerdrReloads(in: &settings, report: &report)
    }

    private static func noteRetired(_ key: String, in parent: String, report: inout TOMLImportReport) {
        let path = TOMLImport.path(key, in: parent)
        report.retired.append("\(path) was retired and was left in the original file.")
    }

    private static func disableHerdrReloads(
        in settings: inout [String: TOMLNode], report: inout TOMLImportReport
    ) {
        guard case var .table(theming) = settings["appTheming"],
              case var .array(custom) = theming["custom"] else { return }
        for index in custom.indices {
            guard case var .table(fields) = custom[index], fields["reload"] == .string("herdr") else { continue }
            fields["reload"] = .string(AppThemeCustomReload.none.rawValue)
            report.retired.append("appTheming.custom[\(index)].reload used Herdr, so the reload was disabled.")
            custom[index] = .table(fields)
        }
        theming["custom"] = .array(custom)
        settings["appTheming"] = .table(theming)
    }

    private static func originalRoutingPath(_ path: String) -> String {
        let prefix = "routing.arrangements[0].monitors"
        guard path.hasPrefix(prefix) else { return path }
        return "monitorRoutingOverrides" + path.dropFirst(prefix.count)
    }

    private static func sourcePath(
        _ codingPath: [any CodingKey], in root: TOMLNode, hotkeyOrigins: [Int?]?
    ) -> String {
        var path = ""
        var node: TOMLNode? = root
        for key in codingPath {
            if let index = key.intValue {
                let sourceIndex = arraySourceIndex(index, in: node)
                let originalIndex: Int
                if path == "hotkeys", let hotkeyOrigins, hotkeyOrigins.indices.contains(sourceIndex) {
                    originalIndex = hotkeyOrigins[sourceIndex] ?? sourceIndex
                } else {
                    originalIndex = sourceIndex
                }
                path += "[\(originalIndex)]"
                if case let .array(entries) = node, entries.indices.contains(sourceIndex) {
                    node = entries[sourceIndex]
                } else {
                    node = nil
                }
            } else {
                path = TOMLImport.path(key.stringValue, in: path)
                if case let .table(fields) = node {
                    node = fields[key.stringValue]
                } else {
                    node = nil
                }
            }
        }
        return path
    }

    private static func arraySourceIndex(_ index: Int, in node: TOMLNode?) -> Int {
        guard case let .array(entries) = node else { return index }
        var projectedIndex = 0
        for (originalIndex, entry) in entries.enumerated() {
            switch entry {
            case .offsetDateTime,
                 .localDateTime,
                 .localDate,
                 .localTime:
                continue
            default:
                if projectedIndex == index { return originalIndex }
                projectedIndex += 1
            }
        }
        return index
    }
}
