// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct TOMLImportNotice: Equatable {
    let message: String
    let file: URL
    var shellFailed = false
}

struct TOMLImportOutcome: Equatable {
    var settingsFailure: String?
    var notice: TOMLImportNotice?
}

@MainActor
enum TOMLImportLaunch {
    nonisolated static let settingsFileName = "settings.toml"

    typealias Converter = (Data) throws -> (source: Data, report: TOMLImportReport)

    private enum FileResult {
        case converted(TOMLImportReport)
        case failed(String)
    }

    static func loadSettings(configDirectory: URL, runtimeState: RuntimeStateStore) -> SettingsStore {
        let outcome = run(configDirectory: configDirectory)
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: configDirectory,
                tomlImportFailure: outcome.settingsFailure
            ),
            runtimeState: runtimeState
        )
        settings.tomlImportNotice = outcome.notice
        return settings
    }

    static func run(
        configDirectory: URL,
        monitorProvider: @escaping () -> [Monitor] = Monitor.current
    ) -> TOMLImportOutcome {
        let shellDirectory = ShellWidgetHost.shellDirectory(in: configDirectory)
        return run(
            configDirectory: configDirectory,
            settings: { try SettingsTOMLImport.convert($0, monitorProvider: monitorProvider) },
            shell: { try ShellTOMLImport.convert($0, shellDirectory: shellDirectory) }
        )
    }

    static func run(configDirectory: URL, settings: Converter, shell: Converter) -> TOMLImportOutcome {
        let shellDirectory = ShellWidgetHost.shellDirectory(in: configDirectory)
        let settingsLuau = configDirectory.appendingPathComponent(SettingsFilePersistence.fileName)
        let shellLuau = shellDirectory.appendingPathComponent("shell.luau")
        let settingsResult = importFile(
            configDirectory.appendingPathComponent(settingsFileName),
            into: settingsLuau,
            settings
        )
        let shellTOML = shellDirectory.appendingPathComponent("shell.toml")
        let shellResult = importFile(shellTOML, into: shellLuau, shell)

        var outcome = TOMLImportOutcome()
        var sections: [String] = []
        var file: URL?
        var shellFailed = false
        switch settingsResult {
        case let .converted(report)?:
            sections.append(summary(of: report, from: "settings.toml", to: SettingsFilePersistence.fileName))
            file = settingsLuau
        case let .failed(reason)?: outcome.settingsFailure = reason
        case nil: break
        }
        switch shellResult {
        case let .converted(report)?:
            sections.append(summary(of: report, from: "shell/shell.toml", to: "shell/shell.luau"))
            file = file ?? shellLuau
        case let .failed(reason)?:
            sections.append(
                "OmniWM couldn't convert shell/shell.toml: \(reason) The file is unchanged, and OmniWM will try again at the next launch."
            )
            file = shellTOML
            shellFailed = true
        case nil: break
        }
        if let file, !sections.isEmpty {
            outcome.notice = TOMLImportNotice(
                message: sections.joined(separator: "\n\n"), file: file, shellFailed: shellFailed
            )
        }
        return outcome
    }

    private static func importFile(_ toml: URL, into luau: URL, _ convert: Converter) -> FileResult? {
        guard (try? SettingsFileAccess.fileFingerprint(at: luau, followingLinks: false)) == nil,
              FileManager.default.fileExists(atPath: toml.path) else { return nil }
        do {
            let contents = try SettingsFileAccess.readContents(at: toml, maximumBytes: ConfigScriptLoader.sourceLimit)
            let converted = try convert(contents.data)
            do {
                try SettingsFileAccess.createAtomically(converted.source, at: luau)
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                return nil
            }
            return .converted(converted.report)
        } catch {
            Log.config.error("Failed to convert \(toml.path): \(error.localizedDescription)")
            return .failed(error.localizedDescription)
        }
    }

    private static func summary(of report: TOMLImportReport, from toml: String, to luau: String) -> String {
        var lines = ["OmniWM converted \(toml) to \(luau). The TOML file is unchanged and is no longer read."]
        for (title, entries) in [
            ("Carried over in a new form:", report.changed),
            ("No longer supported, so left out:", report.retired),
            ("Not recognized, so left out:", report.unknown),
            ("Needs your attention:", report.unresolved)
        ] where !entries.isEmpty {
            lines.append(title)
            lines += entries.map { "• \($0)" }
        }
        return lines.joined(separator: "\n")
    }
}
