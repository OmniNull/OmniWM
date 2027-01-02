// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Carbon
@testable import OmniWM
import XCTest

private struct ObservationLine: Decodable {
    let observation: WindowClassificationObservation
}

@MainActor
final class PersonalTextInReportsTests: XCTestCase {
    private let secret = "Contract with Anna"
    private let mail = "anna.example@mail.example.org"
    private let token = WindowToken(pid: 881_300, windowId: 881_301)
    private let (regexRule, textRule, otherRule, brokenRule) = (UUID(), UUID(), UUID(), UUID())
    private var titleRules: [String: String] {
        [
            regexRule.uuidString: "matched", textRule.uuidString: "matched",
            otherRule.uuidString: "not_matched", brokenRule.uuidString: "invalid_pattern"
        ]
    }

    private var title: String {
        "\(secret) – \(mail)"
    }

    private var file: String {
        NSHomeDirectory() + "/Clients/" + secret
    }

    func testNoReportFileHoldsPersonalText() async throws {
        let directory = TestTemporaryDirectory.make(prefix: "OmniWMPersonalText")
        let (settings, persistence) = makeSettings()
        let controller = try makeController(settings: settings, diagnosticsDirectory: directory)
        defer { LogErrorTap.shared.reset() }
        Log.shell.error("Could not open “\(title)” in \(NSHomeDirectory()) for \(mail)")
        Log.shell.scriptError("Widget notes", "init.luau:12: \(title)")
        Log.shell.scriptError("Widget notes", "\(secret) notes.luau:7: failed")
        let rejected = [
            "return { launcher = { shell = 'open \"\(secret)\"' } }", "return { ['\(secret)'] = 1 }",
            "error('\(secret)')"
        ]
        for source in rejected {
            try Data(source.utf8).write(to: settings.settingsFileURL, options: .atomic)
            persistence.handlePossibleSettingsFileChange()
            XCTAssertTrue(String(describing: settings.configNotice).contains(secret), source)
        }

        let (waits, waiting) = AsyncStream.makeStream(of: Void.self)
        let (flushes, flush) = AsyncStream.makeStream(of: Void.self)
        let coordinator = RuntimeTraceCaptureCoordinator(diagnosticsDirectory: directory, captureSleeper: { _ in
            waiting.yield()
            for await _ in flushes { return }
            throw CancellationError()
        })
        var waited = waits.makeAsyncIterator()
        guard case .started = await coordinator.toggle(
            desiredState: .active, reportProvider: { controller.diagnosticsReportText() },
            automaticEvidenceProvider: { [mail] in "saved \(NSHomeDirectory()) for \(mail)" }
        ) else { return XCTFail("Expected the recording to start") }
        await waited.next()
        recordClassification(in: controller)
        DiagnosticsEventRecorder.shared.recordVerbose(name: "saved \(NSHomeDirectory()) for \(mail)")
        flush.yield()
        await waited.next()
        let partial = try XCTUnwrap(reports(in: directory).first)
        guard case let .stopped(trace) = await coordinator.toggle(desiredState: .inactive, reportProvider: { "" })
        else { return XCTFail("Expected the recording to stop") }
        let final = try String(contentsOf: trace.url, encoding: .utf8)
        let crash = directory.appendingPathComponent("omniwm-crash-1.log")
        let reason = "Lost \(NSHomeDirectory()) of \(mail)"
        writeCrashReport(reason: reason, coordinate: "Test", report: nil, to: crash)
        let earlyCrash = try String(contentsOf: crash, encoding: .utf8)
        writeCrashReport(
            reason: reason, coordinate: "Test", report: RuntimeDiagnosticsReport.build(controller, traceLimit: 1),
            to: crash
        )
        let fullCrash = try String(contentsOf: crash, encoding: .utf8)
        let diagnostics = try String(contentsOf: controller.writeDiagnosticsReport(), encoding: .utf8)

        let titleLine = "titleRules=" + titleRules.sorted { $0.key < $1.key }.map { "\($0):\($1)" }
            .joined(separator: ",")
        for (name, text) in [
            ("partial trace", partial), ("trace", final), ("diagnostics", diagnostics), ("crash", fullCrash)
        ] {
            for personal in [secret, mail, NSHomeDirectory()] {
                XCTAssertFalse(text.contains(personal), "\(name) holds \(personal)")
            }
            XCTAssertTrue(text.contains("cachedTitle=\"\(PrivateText.hidden(title))\" \(titleLine)\n"), name)
            XCTAssertTrue(text.contains("attributeFetchSucceeded=true\n\(titleLine)\n"), name)
            XCTAssertTrue(text.contains("\ntitle=\(PrivateText.hidden(title))\n"), name)
            XCTAssertTrue(text.contains("workspaceName=\(PrivateText.hidden(secret))"), name)
            XCTAssertTrue(text.contains("Widget notes: init.luau:12: hidden("), name)
            XCTAssertTrue(text.contains("Widget notes: *.luau:7: hidden("), name)
            XCTAssertTrue(text.contains("Invalid settings left untouched — "), name)
            let rejections = text.split(separator: "\n")
                .filter { $0.contains("/settings.luau: settings.luau:1: hidden(") }
            XCTAssertEqual(Set(rejections).count, rejected.count, name)
            XCTAssertTrue(text.contains("titleRegex = \"\(PrivateText.hidden(title))\""), name)
            XCTAssertTrue(text.contains("bundleId = \"com.example.app\""), name)
        }
        XCTAssertTrue(earlyCrash.contains("reason=Lost ~ of hidden(mail address)"))
        XCTAssertTrue(final.contains("== Automatic AX Evidence ==\nsaved ~ for hidden(mail address)"))
        for (name, text) in [("partial trace", partial), ("trace", final)] {
            let lines = text.split(separator: "\n")
            XCTAssertTrue(lines.contains { $0.contains("ev=saved ~ for hidden(mail address)") }, name)
            let observation = try XCTUnwrap(lines.first { $0.contains("\"classification_observed\"") }, name)
            XCTAssertEqual(
                observation.components(separatedBy: PrivateText.hidden(title)).count - 1, 2,
                "The Accessibility title and the window server's title must stay comparable"
            )
            let record = try JSONDecoder().decode(ObservationLine.self, from: Data(observation.utf8))
            XCTAssertEqual(record.observation.titleRules, titleRules, name)
        }
    }

    func testEveryFreeTextSettingIsHiddenOrKnownToBeHarmless() throws {
        let harmless = Set("""
        appRules.appNameSubstring appRules.assignToWorkspace appRules.axRole appRules.axSubrole appRules.bundleId
        appRules.id appRules.passThrough clipboard.ignoredTypes dwindle.singleWindowFit general.hotkeySetLetters
        general.hyperKeyModifiers general.systemHyperTrigger hiddenBar.hiddenBundleIDs hiddenBar.nativeMenuBundleIDs
        hotkeys.binding hotkeys.id hotkeys.modeKey launcher.entries.id monitorBarOverrides.id
        monitorBarOverrides.monitorDisplayUUID monitorBarOverrides.monitorName monitorBorderOverrides.id
        monitorBorderOverrides.monitorDisplayUUID monitorBorderOverrides.monitorName monitorDwindleOverrides.id
        monitorDwindleOverrides.monitorDisplayUUID monitorDwindleOverrides.monitorName
        monitorDwindleOverrides.singleWindowFit monitorGapOverrides.id monitorGapOverrides.monitorDisplayUUID
        monitorGapOverrides.monitorName monitorNiriOverrides.id monitorNiriOverrides.monitorDisplayUUID
        monitorNiriOverrides.monitorName monitorNiriOverrides.singleWindowFit
        monitorOrientationOverrides.monitorDisplayUUID monitorOrientationOverrides.monitorName
        monitors.ranking.displayUUID monitors.ranking.name monitors.unmanaged.displayUUID monitors.unmanaged.name
        niri.singleWindowFit routing.arrangements.id routing.arrangements.monitors.monitorDisplayUUID
        routing.arrangements.monitors.monitorName shellPermissions.links.name shellPermissions.programs.name
        shellPermissions.programs.sha256 shellPermissions.programs.version shellPermissions.widgets.name
        statusMenu.hiddenControls statusMenu.hiddenMenuItems statusMenu.tiles workspaceBar.excludedBundleIDs
        workspaces.id workspaces.monitorAssignment.output.displayUUID workspaces.monitorAssignment.output.name
        workspaces.name
        """.split(whereSeparator: \.isWhitespace).map(String.init))
        let hidden = Set(SettingsLuauValue.personalFields.map { $0.joined(separator: ".") })
        XCTAssertEqual(try freeTextSettings().sorted(), hidden.union(harmless).sorted())
        XCTAssertTrue(hidden.isDisjoint(with: harmless))

        let tree = try SettingsLuauValue.fields(of: makeSettings().store.toExport())
        let filled = paths(holding: secret, in: tree)
        for field in SettingsLuauValue.personalFields {
            XCTAssertTrue(filled.contains { $0.starts(with: field) }, "No example for \(field)")
        }
        XCTAssertEqual(paths(holding: secret, in: tree.hidingPersonalText()), [])
        guard case let .list(rules)? = tree.hidingPersonalText()["appRules"] else { return XCTFail("Expected rules") }
        XCTAssertEqual(
            rules.compactMap { $0["assignToWorkspace"] },
            [.string(PrivateText.hidden(secret)), .string("2")]
        )
    }

    func testWindowEvidenceKeepsTheRoleAndHidesTitleAndIdentifier() {
        let long = String(repeating: title, count: RuntimeTraceLimits.diagnosticStringBytes)
        let attributes = AutomaticAXAttributes(
            names: [kAXRoleAttribute, kAXTitleAttribute, kAXIdentifierAttribute],
            personal: [kAXTitleAttribute, kAXIdentifierAttribute]
        )
        var failures: [String] = []
        let values = AutomaticAXSnapshotRead.describedAttributes(
            [kAXWindowRole, long, secret] as CFArray, result: .success, attributes: attributes,
            deadline: .infinity, failures: &failures
        )

        XCTAssertEqual(failures, [])
        XCTAssertEqual(values, [
            kAXRoleAttribute: kAXWindowRole,
            kAXTitleAttribute: PrivateText.hidden(long),
            kAXIdentifierAttribute: PrivateText.hidden(secret)
        ])
    }

    func testTypedLettersNeverReachTheTrace() {
        let left = KeyBinding(
            keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(cmdKey), sidedModifiers: SidedModifiers(left: UInt32(cmdKey))
        )
        let center = HotkeyCenter()
        center.sideSpecificDispatch = [.init(binding: left, command: .openSettings)]
        InputTrace.shared.beginCapture()
        defer {
            InputTrace.shared.endCapture()
            InputTrace.shared.releaseStorage()
        }
        let typing: [CGEventFlags] = [[], .maskShift, .maskAlternate, [.maskShift, .maskAlternate]]
        for flags in typing {
            for key in [kVK_ANSI_H, kVK_ANSI_Q] {
                XCTAssertFalse(center.dispatchCommandKeyDown(keyCode: UInt32(key), rawFlags: flags.rawValue))
            }
        }
        XCTAssertEqual(InputTrace.shared.dump(), "none")

        let wrongSide = CGEventFlags.maskCommand.rawValue | UInt64(NX_DEVICERCMDKEYMASK)
        XCTAssertFalse(center.dispatchCommandKeyDown(keyCode: UInt32(kVK_ANSI_H), rawFlags: wrongSide))
        XCTAssertTrue(InputTrace.shared.dump().contains("closest=\(HotkeyCommand.openSettings.displayName)"))
    }

    func testShortcutNamesLeaveOutProgramsAndNotices() {
        XCTAssertEqual(HotkeyCommand.runProgram(["open", file]).displayName, "Run Program")
        XCTAssertEqual(HotkeyCommand.showNotice(title).displayName, "Show Notice")
    }

    func testMailAddressesAreHiddenInEveryForm() {
        let cut = mail.prefix { $0 != "@" } + "@ma"
        for address in [mail, String(cut), "ÄNNE+news@example.org", "anna!#$%&'*+/?^_`~-@example.org"] {
            XCTAssertEqual(
                PrivateText.cleaned("from <\(address)>, to=\(address)"),
                "from <hidden(mail address)>, to=hidden(mail address)"
            )
        }
        XCTAssertEqual(PrivateText.cleaned("at 12 @ noon\n"), "at 12 @ noon\n")
    }

    func testProblemsKeepTheirPlaceAndHideTheRest() {
        for quotes in [("“", "”"), ("„", "“"), ("«", "»"), ("「", "」")] {
            XCTAssertEqual(
                PrivateText.problem("The file \(quotes.0)\(secret) \"Anna\"\(quotes.1) couldn’t be opened."),
                "The file \(quotes.0)\(PrivateText.hidden("\(secret) \"Anna\""))\(quotes.1) couldn’t be opened."
            )
        }
        XCTAssertEqual(PrivateText.problem("Unknown name “\(secret)"), "Unknown name “\(PrivateText.hidden(secret))")
        let nested = "open \"\(secret)\" now"
        XCTAssertEqual(
            PrivateText.problem("No widget named \(nested.debugDescription) yet"),
            "No widget named \"\(PrivateText.hidden("open \\\"\(secret)\\\" now"))\" yet"
        )
        XCTAssertEqual(
            PrivateText.problem("Rejected ~/settings.luau: settings.luau:12: \(secret)"),
            "Rejected ~/settings.luau: settings.luau:12: \(PrivateText.hidden(secret))"
        )
        let thrown = "\(secret) notes.luau:7: failed"
        XCTAssertEqual(
            PrivateText.problem("shell.luau: settings.luau:\(thrown)"),
            "shell.luau: \(PrivateText.hidden("settings.luau:\(thrown)"))"
        )
        XCTAssertEqual(PrivateText.scriptMessage(secret), PrivateText.hidden(secret))
        XCTAssertEqual(PrivateText.scriptMessage(thrown), "*.luau:7: \(PrivateText.hidden(thrown))")
    }

    private func makeController(settings: SettingsStore, diagnosticsDirectory: URL) throws -> WMController {
        let controller = WMController(settings: settings, diagnosticsDirectory: diagnosticsDirectory)
        controller.windowRuleEngine.rebuild(rules: settings.effectiveAppRules)
        let manager = controller.workspaceManager
        let workspace = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        XCTAssertEqual(manager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(token.pid), windowId: token.windowId),
            pid: token.pid, windowId: token.windowId, to: workspace
        ), token)
        manager.setManagedReplacementMetadata(
            ManagedReplacementMetadata(
                bundleId: "com.example.app", workspaceId: workspace, mode: .tiling, role: kAXWindowRole,
                subrole: kAXStandardWindowSubrole, title: title, windowLevel: nil, parentWindowId: nil, frame: nil
            ),
            for: token
        )
        XCTAssertTrue(manager.setManagedFocus(token, in: workspace))
        let evaluation = evaluation
        controller.windowDispositionEvaluationForTests = { [token] in $0 == token ? evaluation : nil }
        return controller
    }

    private var evaluation: WMController.WindowDecisionEvaluation {
        var server = WindowServerInfo(id: UInt32(token.windowId), pid: token.pid, level: 0, frame: .zero)
        server.title = title
        return WMController.WindowDecisionEvaluation(
            token: token,
            facts: WindowRuleFacts(
                appName: "Example",
                ax: AXWindowFacts(
                    role: kAXWindowRole, subrole: kAXStandardWindowSubrole, title: title, hasCloseButton: true,
                    hasFullscreenButton: true, fullscreenButtonEnabled: true, hasZoomButton: true,
                    hasMinimizeButton: true, appPolicy: .regular, bundleId: "com.example.app",
                    attributeFetchSucceeded: true
                ),
                sizeConstraints: nil, windowServer: server
            ),
            decision: WindowDecision(
                disposition: .managed, source: .heuristic, layoutDecisionKind: .fallbackLayout, workspaceName: secret,
                ruleEffects: .none, admissionHints: .none, ruleProvenance: .none, heuristicReasons: [],
                deferredReason: nil
            ),
            appFullscreen: false, manualOverride: nil, admissionGeometry: nil
        )
    }

    private func recordClassification(in controller: WMController) {
        let observation = WindowClassificationObservation(
            token: token, bundleId: nil, rulesRevision: 1, evaluation: evaluation,
            titleRules: controller.windowRuleEngine.titleComparisons(
                bundleId: "com.example.app", appName: "Example", title: title
            )
        )
        WindowAdmissionTrace.shared.record(.init(
            action: .classificationObserved, pid: token.pid, windowId: token.windowId, observation: observation,
            classificationRulesSnapshot: .init(revision: 1, rules: [
                AppRule(
                    bundleId: "com.example.app", titleSubstring: title, titleRegex: title, assignToWorkspace: secret
                )
            ])
        ))
    }

    private func makeSettings() -> (store: SettingsStore, persistence: SettingsFilePersistence) {
        let root = TestTemporaryDirectory.make(prefix: "OmniWMPersonalSettings")
        let persistence = SettingsFilePersistence(
            directory: root.appendingPathComponent("config", isDirectory: true), startWatching: false, deferSaves: false
        )
        let settings = SettingsStore(
            persistence: persistence,
            runtimeState: RuntimeStateStore(
                directory: root.appendingPathComponent("state", isDirectory: true), deferSaves: false
            ),
            autosaveEnabled: false
        )
        var export = settings.toExport()
        export.appRules = [
            AppRule(
                id: regexRule, bundleId: "com.example.app", titleRegex: title, layout: .float, assignToWorkspace: secret
            ),
            AppRule(
                id: textRule, bundleId: "com.example.app", titleSubstring: title.uppercased(), layout: .float,
                assignToWorkspace: "2"
            ),
            AppRule(id: otherRule, bundleId: "com.example.app", titleSubstring: title + secret, layout: .float),
            AppRule(id: brokenRule, bundleId: "com.example.app", titleRegex: "(" + secret, layout: .float),
            AppRule(bundleId: "com.example.app", titleSubstring: title),
            AppRule(bundleId: "com.example.other", titleSubstring: title, layout: .float)
        ]
        var entry = LauncherEntry()
        entry.name = title
        entry.path = file
        entry.command = title
        entry.arguments = [title]
        entry.keywords = title
        entry.workingDirectory = file
        entry.shellExecutable = file
        entry.interpreter = file
        export.launcher.entries = [entry]
        export.launcher.appFolders = [file]
        export.launcher.cliFolders = [file]
        export.launcher.shellExecutable = file
        export.appTheming.custom = [AppThemingCustom(
            id: secret, name: title, template: file, darkTemplate: file, output: file
        )]
        export.scratchpads.labels = ["1": title]
        export.workspaceBar.iconOverrides = ["com.example.app": file]
        export.workspaceConfigurations[0].displayName = title
        export.shellPermissions.widgets = [.init(
            role: .component, name: "notes", source: file, allowed: [title], denied: [title]
        )]
        export.shellPermissions.programs = [.init(
            name: "notes", source: file, command: ["open", title], sha256: nil, payload: title
        )]
        export.shellPermissions.links = [.init(role: .component, name: "notes", source: file, allowed: true)]
        settings.applyExport(export)
        return (settings, persistence)
    }

    private func reports(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "log" }
            .map { try String(contentsOf: $0, encoding: .utf8) }
    }

    private func paths(holding text: String, in value: SettingsLuauValue, at path: [String] = []) -> [[String]] {
        switch value {
        case let .record(fields): fields.flatMap { paths(holding: text, in: $1, at: path + [$0]) }
        case let .list(rows): rows.flatMap { paths(holding: text, in: $0, at: path) }
        case let .string(string) where string.contains(text): [path]
        default: []
        }
    }

    private func freeTextSettings() throws -> Set<String> {
        let definitions = try String(
            contentsOf: XCTUnwrap(ConfigAuthoringFiles.definitionsURL),
            encoding: .utf8
        )
        let lines = definitions.components(separatedBy: "\n")
        let start = try XCTUnwrap(lines.firstIndex(of: "export type OmniWMSettings = {"))
        let indent = lines[start + 1].prefix(while: { $0 == " " }).count
        var fields: Set<String> = []
        var path: [String] = []
        for line in lines[(start + 1)...].prefix(while: { $0 != "}" }) {
            guard let field = line.wholeMatch(of: /( +)(\w+): (.*)/) else { continue }
            path = path.prefix(field.1.count / indent - 1) + [String(field.2)]
            if field.3.replacing(/"[^"]*"/, with: "").contains(/\bstring\b/) {
                fields.insert(path.joined(separator: "."))
            }
        }
        return fields
    }
}
