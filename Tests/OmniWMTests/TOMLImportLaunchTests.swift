// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class TOMLImportLaunchTests: XCTestCase {
    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? {
            message
        }
    }

    private let configDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("TOMLImportLaunchTests-\(UUID().uuidString)", isDirectory: true)

    private var shellDirectory: URL {
        ShellWidgetHost.shellDirectory(in: configDirectory)
    }

    private var settingsTOML: URL {
        configDirectory.appendingPathComponent("settings.toml")
    }

    private var settingsLuau: URL {
        configDirectory.appendingPathComponent(SettingsFilePersistence.fileName)
    }

    private var shellTOML: URL {
        shellDirectory.appendingPathComponent("shell.toml")
    }

    private var shellLuau: URL {
        shellDirectory.appendingPathComponent("shell.luau")
    }

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: shellDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: configDirectory)
    }

    func testWithoutTOMLFilesNothingRunsOrChanges() throws {
        let outcome = TOMLImportLaunch.run(
            configDirectory: configDirectory,
            settings: { _ in throw Failure(message: "settings converter ran") },
            shell: { _ in throw Failure(message: "shell converter ran") }
        )

        XCTAssertEqual(outcome, TOMLImportOutcome())
        XCTAssertFalse(FileManager.default.fileExists(atPath: settingsLuau.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: shellLuau.path))
    }

    func testConvertsEachFileOnceKeepsTheOriginalsAndNamesTheReport() throws {
        let settingsInput = Data("settings input".utf8)
        let shellInput = Data("shell input".utf8)
        try settingsInput.write(to: settingsTOML)
        try shellInput.write(to: shellTOML)
        let settingsSource = Data("return { settings = true }\n".utf8)
        let shellSource = Data("return { shell = true }\n".utf8)
        let settingsReport = TOMLImportReport(changed: ["changed entry"], retired: ["retired entry"])
        let shellReport = TOMLImportReport(unknown: ["unknown entry"], unresolved: ["unresolved entry"])
        var inputs: [Data] = []

        let outcome = TOMLImportLaunch.run(
            configDirectory: configDirectory,
            settings: { inputs.append($0)
                return (settingsSource, settingsReport)
            },
            shell: { inputs.append($0)
                return (shellSource, shellReport)
            }
        )

        XCTAssertEqual(inputs, [settingsInput, shellInput])
        XCTAssertNil(outcome.settingsFailure)
        XCTAssertEqual(try Data(contentsOf: settingsLuau), settingsSource)
        XCTAssertEqual(try Data(contentsOf: shellLuau), shellSource)
        XCTAssertEqual(try Data(contentsOf: settingsTOML), settingsInput)
        XCTAssertEqual(try Data(contentsOf: shellTOML), shellInput)
        let notice = try XCTUnwrap(outcome.notice)
        XCTAssertEqual(notice.file, settingsLuau)
        XCTAssertFalse(notice.shellFailed)
        let entries = settingsReport.changed + settingsReport.retired + shellReport.unknown + shellReport.unresolved
        for entry in entries + ["settings.toml", "shell/shell.toml"] {
            XCTAssertTrue(notice.message.contains(entry), entry)
        }

        let again = TOMLImportLaunch.run(
            configDirectory: configDirectory,
            settings: { _ in throw Failure(message: "settings converter ran again") },
            shell: { _ in throw Failure(message: "shell converter ran again") }
        )
        XCTAssertEqual(again, TOMLImportOutcome())
    }

    func testAnExistingOrDanglingLuauEntryWins() throws {
        try Data("settings input".utf8).write(to: settingsTOML)
        try Data("shell input".utf8).write(to: shellTOML)
        try FileManager.default.createSymbolicLink(
            at: settingsLuau,
            withDestinationURL: configDirectory.appendingPathComponent("missing.luau")
        )
        let existingShell = Data("return {}\n".utf8)
        try existingShell.write(to: shellLuau)

        let outcome = TOMLImportLaunch.run(
            configDirectory: configDirectory,
            settings: { _ in throw Failure(message: "settings converter ran") },
            shell: { _ in throw Failure(message: "shell converter ran") }
        )

        XCTAssertEqual(outcome, TOMLImportOutcome())
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: settingsLuau.path))
        XCTAssertEqual(try Data(contentsOf: shellLuau), existingShell)
    }

    func testALuauFileCreatedDuringConversionWins() throws {
        try Data("settings input".utf8).write(to: settingsTOML)
        let concurrent = Data("return { concurrent = true }\n".utf8)

        let outcome = TOMLImportLaunch.run(
            configDirectory: configDirectory,
            settings: { [settingsLuau] _ in
                try concurrent.write(to: settingsLuau)
                return (Data("return { converted = true }\n".utf8), TOMLImportReport())
            },
            shell: { _ in throw Failure(message: "shell converter ran") }
        )

        XCTAssertEqual(outcome, TOMLImportOutcome())
        XCTAssertEqual(try Data(contentsOf: settingsLuau), concurrent)
    }

    func testFailuresKeepTheTOMLFilesAndCreateNoLuauFiles() throws {
        let settingsInput = Data("settings input".utf8)
        let shellInput = Data("shell input".utf8)
        try settingsInput.write(to: settingsTOML)
        try shellInput.write(to: shellTOML)
        let settingsReason = "settings reason."
        let shellReason = "shell reason."

        let outcome = TOMLImportLaunch.run(
            configDirectory: configDirectory,
            settings: { _ in throw Failure(message: settingsReason) },
            shell: { _ in throw Failure(message: shellReason) }
        )

        XCTAssertEqual(outcome.settingsFailure, settingsReason)
        let notice = try XCTUnwrap(outcome.notice)
        XCTAssertEqual(notice.file, shellTOML)
        XCTAssertTrue(notice.shellFailed)
        XCTAssertTrue(notice.message.contains(shellReason))
        XCTAssertFalse(notice.message.contains(settingsReason))
        XCTAssertFalse(FileManager.default.fileExists(atPath: settingsLuau.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: shellLuau.path))
        XCTAssertEqual(try Data(contentsOf: settingsTOML), settingsInput)
        XCTAssertEqual(try Data(contentsOf: shellTOML), shellInput)
    }

    func testAShellFailureOpensShellTOMLEvenWhenSettingsConverted() throws {
        try Data("settings input".utf8).write(to: settingsTOML)
        try Data("shell input".utf8).write(to: shellTOML)
        let shellReason = "shell reason."

        let notice = try XCTUnwrap(TOMLImportLaunch.run(
            configDirectory: configDirectory,
            settings: { _ in (Data("return {}\n".utf8), TOMLImportReport()) },
            shell: { _ in throw Failure(message: shellReason) }
        ).notice)
        let issue = DiagnosticsIssue(kind: .tomlImported(notice), configFileURL: notice.file)

        XCTAssertEqual(notice.file, shellTOML)
        XCTAssertTrue(notice.shellFailed)
        XCTAssertTrue(notice.message.contains("settings.toml"))
        XCTAssertTrue(notice.message.contains(shellReason))
        XCTAssertEqual(issue.localizedTitle, String(localized: "shell.toml couldn't be converted"))
        XCTAssertTrue(issue.localizedRemediation.contains(shellTOML.path))
    }

    func testReleasedFilesConvertAndLoadWithoutProblems() throws {
        let resources = try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures")
        try Data(contentsOf: resources.appendingPathComponent("Settings/v0.8.0-defaults.toml")).write(to: settingsTOML)
        let style = "nocturne"
        let styleTOML = try String(
            contentsOf: resources.appendingPathComponent("TOMLImport/\(style)-shell.toml"), encoding: .utf8
        )
        let reviewed = try ShellLuauDocument
            .load(at: resources.appendingPathComponent("TOMLImport/\(style)-shell.luau"))
        try FileManager.default.removeItem(at: shellDirectory)
        try ShellStyleFixture.prepare(into: shellDirectory)
        try Data(Self.userShellTOML(profile: style, style: styleTOML).utf8).write(to: shellTOML)

        let outcome = TOMLImportLaunch.run(configDirectory: configDirectory, monitorProvider: { [] })

        XCTAssertNil(outcome.settingsFailure)
        XCTAssertEqual(outcome.notice?.file, settingsLuau)
        let persistence = SettingsFilePersistence(
            directory: configDirectory, startWatching: false, deferSaves: false, monitorProvider: { [] }
        )
        let loaded = persistence.loadOutcome()
        XCTAssertNil(loaded.notice)
        XCTAssertNotNil(loaded.export)
        guard case let .record(personal) = try ShellLuauDocument.load(at: shellLuau).value,
              case let .record(profiles)? = personal[ShellConfig.profilesKey]
        else {
            return XCTFail("Expected the converted profiles")
        }
        XCTAssertEqual(profiles[style], reviewed.value)
        var problems: [String] = []
        let config = try XCTUnwrap(ShellConfig.load(shellDirectory: shellDirectory, problems: &problems))
        XCTAssertEqual(problems, [])
        XCTAssertEqual(config.profile, style)
    }

    func testFailedSettingsImportUsesDefaultsAndWritesNothing() throws {
        let reason = "settings reason."
        let persistence = SettingsFilePersistence(
            directory: configDirectory, startWatching: false, deferSaves: false, monitorProvider: { [] },
            tomlImportFailure: reason
        )

        var saveNotices: [SettingsConfigNotice?] = []
        persistence.setSaveNoticeHandler { saveNotices.append($0) }

        let outcome = persistence.loadOutcome()
        persistence.handlePossibleSettingsFileChange()
        var changed = try XCTUnwrap(outcome.export)
        changed.hotkeysEnabled.toggle()

        XCTAssertEqual(outcome.export, SettingsExport.defaults())
        XCTAssertEqual(outcome.notice, .tomlImportFailed(reason: reason))
        XCTAssertEqual(saveNotices, [])
        XCTAssertThrowsError(try persistence.createSettingsFileIfMissing())
        XCTAssertThrowsError(try persistence.saveImmediately(changed, staged: true))
        XCTAssertThrowsError(try persistence.saveImmediately(changed))
        XCTAssertEqual(saveNotices, [.tomlImportFailed(reason: reason)])
        XCTAssertFalse(FileManager.default.fileExists(atPath: settingsLuau.path))
    }

    func testImportNoticesOpenTheirFilesDirectly() throws {
        let reason = "settings reason."
        let notice = TOMLImportNotice(message: "converted", file: shellLuau)

        let scriptError = "init.luau error text"
        let scriptURL = configDirectory.appendingPathComponent(ConfigScriptController.fileName)

        let issues = SettingsConfigDiagnostics.issues(
            directoryURL: configDirectory, notice: .tomlImportFailed(reason: reason), tomlImport: notice,
            scriptLoadError: scriptError
        )

        XCTAssertEqual(issues.map(\.kind), [
            .tomlImported(notice), .settingsTOMLImportFailed(reason: reason), .configScriptFailed(message: scriptError)
        ])
        XCTAssertEqual(issues.map(\.configFileURL), [shellLuau, settingsTOML, scriptURL])
        XCTAssertEqual(issues.map(\.severity), [.warning, .critical, .warning])
        XCTAssertTrue(issues.allSatisfy(\.opensConfigFileDirectly))
        XCTAssertEqual(issues[0].localizedMessage, notice.message)
        XCTAssertEqual(issues[0].localizedTitle, String(localized: "TOML settings converted to Luau"))
        XCTAssertTrue(issues[1].localizedMessage.contains(reason))
    }

    func testTheNoticeOpensSettingsTOMLWithoutCreatingSettingsLuau() throws {
        var opened: [URL] = []
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: configDirectory, startWatching: false, deferSaves: false, monitorProvider: { [] },
                tomlImportFailure: "settings reason."
            ),
            runtimeState: RuntimeStateStore(
                directory: configDirectory.appendingPathComponent("state"),
                deferSaves: false
            ),
            autosaveEnabled: false
        )
        let notices = SettingsConfigNoticeController(
            settings: settings,
            ownedWindowRegistry: OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator()),
            openFile: { opened.append($0)
                return true
            }
        )
        defer { notices.close() }

        notices.refresh()
        notices.openIssueFile()

        XCTAssertEqual(opened, [settingsTOML])
        XCTAssertNil(notices.fileStatus)
        XCTAssertFalse(FileManager.default.fileExists(atPath: settingsLuau.path))
    }

    func testDismissingTheMigrationNoticeAcknowledgesIt() throws {
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: configDirectory, startWatching: false, deferSaves: false, monitorProvider: { [] }
            ),
            runtimeState: RuntimeStateStore(
                directory: configDirectory.appendingPathComponent("state"),
                deferSaves: false
            ),
            autosaveEnabled: false
        )
        let notice = TOMLImportNotice(message: "converted", file: settingsLuau)
        let notices = SettingsConfigNoticeController(
            settings: settings,
            ownedWindowRegistry: OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator())
        )
        defer { notices.close() }
        let scriptError = "init.luau error text"
        settings.tomlImportNotice = notice
        settings.configScriptLoadError = scriptError
        notices.refresh()
        XCTAssertEqual(notices.issue?.kind, .tomlImported(notice))

        notices.dismiss()
        XCTAssertNil(settings.tomlImportNotice)
        XCTAssertEqual(notices.issue?.kind, .configScriptFailed(message: scriptError))

        notices.dismiss()
        notices.refresh()
        XCTAssertEqual(notices.issue?.kind, .configScriptFailed(message: scriptError))
        settings.configScriptLoadError = nil
        notices.refresh()
        XCTAssertNil(notices.issue)
        settings.configScriptLoadError = scriptError
        notices.refresh()
        XCTAssertEqual(notices.issue?.kind, .configScriptFailed(message: scriptError))
    }

    func testARejectedLuauFileKeepsTheImportBlockAfterItIsRemoved() throws {
        let reason = "settings reason."
        let persistence = SettingsFilePersistence(
            directory: configDirectory, startWatching: false, deferSaves: false, monitorProvider: { [] },
            tomlImportFailure: reason
        )
        XCTAssertEqual(persistence.loadOutcome().notice, .tomlImportFailed(reason: reason))

        try Data("return { gaps = ( }\n".utf8).write(to: settingsLuau)
        persistence.handlePossibleSettingsFileChange()
        try FileManager.default.removeItem(at: settingsLuau)
        persistence.handlePossibleSettingsFileChange()

        XCTAssertTrue(persistence.settingsWritesBlocked)
        XCTAssertThrowsError(try persistence.createSettingsFileIfMissing())
        XCTAssertFalse(FileManager.default.fileExists(atPath: settingsLuau.path))
    }

    func testALuauFileSuppliedAfterAFailedImportEndsTheBlock() throws {
        let persistence = SettingsFilePersistence(
            directory: configDirectory, startWatching: false, deferSaves: false, monitorProvider: { [] },
            tomlImportFailure: "settings reason."
        )
        var saveNotices: [SettingsConfigNotice?] = []
        persistence.setSaveNoticeHandler { saveNotices.append($0) }
        XCTAssertEqual(persistence.loadOutcome().notice, .tomlImportFailed(reason: "settings reason."))

        try SettingsLuauDocument.initialSource(.defaults()).write(to: settingsLuau)
        persistence.handlePossibleSettingsFileChange()
        var invalid = SettingsExport.defaults()
        invalid.overview.mouseButton = OverviewInputSettingsValidation.mouseButtons.upperBound + 1

        XCTAssertFalse(persistence.settingsWritesBlocked)
        XCTAssertThrowsError(try persistence.saveImmediately(invalid))
        XCTAssertEqual(
            saveNotices,
            [.invalidRejected(reason: OverviewInputSettingsError.unsupportedButton.localizedDescription)]
        )
    }

    private static func userShellTOML(profile: String, style: String) -> String {
        let prefix = TOMLImport.path(profile, in: ShellConfig.profilesKey)
        let body = style.replacingOccurrences(of: #"(?m)^(\[\[?)"#, with: "$1\(prefix).", options: .regularExpression)
        return "profile = \"\(profile)\"\n[\(prefix)]\n" + body
    }
}
