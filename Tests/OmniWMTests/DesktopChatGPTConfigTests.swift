// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class DesktopChatGPTConfigTests: XCTestCase {
    private var selection: DesktopThemeSelection {
        DesktopThemeSelection(name: "Gavino", palette: AppThemeFixtures.palette, dark: true)
    }

    func testEditsPreservePersonalPreferencesAndChoosePerVariantCodeThemes() throws {
        var desktop = ChatGPTDesktopTheme.StoredDesktop()
        desktop.appearanceLightCodeThemeId = "personal-code"
        desktop.appearanceDarkChromeTheme = [
            "fonts": .table(["ui": .string("Inter")]), "opaqueWindows": .boolean(true), "contrast": .integer(72),
            "semanticColors": .table(["custom": .string("#ffee00")])
        ]
        let plan = try DesktopChatGPTConfig.plan(selection, stored: .init(desktop: desktop), expectedManagedDigest: nil)
        let edits = Dictionary(uniqueKeysWithValues: plan.edits.map { ($0.keyPath, $0.value) })
        XCTAssertEqual(edits["desktop.appearanceDarkCodeThemeId"], .string("nord"))
        XCTAssertEqual(edits["desktop.appearanceDarkChromeTheme.surface"], .string("#2e3440"))
        XCTAssertEqual(edits["desktop.appearanceTheme"], .string("system"))
        XCTAssertNil(edits["desktop.appearanceLightCodeThemeId"])
        for key in ["fonts", "contrast", "opaqueWindows", "semanticColors", "semanticColors.custom"] {
            XCTAssertNil(edits["desktop.appearanceDarkChromeTheme." + key])
        }
        XCTAssertTrue(edits.keys.allSatisfy { $0.hasPrefix("desktop.appearance") })
    }

    func testLegacyReceiptAdoptsSystemAndProtectsUserSelectedModeOrColors() throws {
        var desktop = ChatGPTDesktopTheme.StoredDesktop()
        desktop.appearanceTheme = "system"
        let stored = ChatGPTDesktopTheme.Stored(desktop: desktop)
        let previous = ChatGPTDesktopTheme.managedDigest(stored)
        let migrated = try DesktopChatGPTConfig.plan(selection, stored: stored, expectedManagedDigest: previous)
        XCTAssertTrue(migrated.digest.hasPrefix("v2:"))
        for changed in ["mode", "color"] {
            var edited = desktop
            if changed == "mode" { edited.appearanceTheme = "light" }
            else { edited.appearanceDarkChromeTheme = ["accent": .string("#123456")] }
            XCTAssertThrowsError(try DesktopChatGPTConfig.plan(
                selection, stored: .init(desktop: edited), expectedManagedDigest: previous
            )) { XCTAssertEqual($0 as? DesktopChatGPTConfig.Failure, .conflict) }
        }
    }

    func testFirstOptInDoesNotOverwriteConcurrentAppearanceEditWhenRetrying() async throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let script = #"""
        #!/bin/sh
        read -r request
        echo '{"id":1,"result":{}}'
        read -r initialized
        read -r request
        snapshot() {
          printf '{"id":%s,"result":{"layers":[{"name":{"type":"user","file":"%s/config.toml"},"version":"%s","config":{"desktop":{"appearanceTheme":"%s"}}}]}}\n' "$1" "$CODEX_HOME" "$2" "$3"
        }
        snapshot 2 v1 system
        read -r request
        echo '{"id":3,"error":{"data":{"config_write_error_code":"configVersionConflict"}}}'
        read -r request
        snapshot 4 v2 dark
        """#
        let bundle = try fixtureServer(script, in: sandbox)
        let receipts = DesktopChatGPTReceipts(directory: sandbox.store.directory, home: sandbox.home)
        do {
            _ = try await DesktopChatGPTConfig.apply(
                selection,
                home: sandbox.home,
                chatGPTBundle: bundle,
                expectedManagedDigest: nil, receipts: receipts
            )
            XCTFail("A concurrent appearance change must be preserved")
        } catch {
            XCTAssertEqual(error as? DesktopChatGPTConfig.Failure, .conflict)
        }
        let saved = try XCTUnwrap(receipts.load())
        XCTAssertNil(saved.committed)
        XCTAssertNotNil(saved.pending)
    }

    private func savedThemeFixture() throws -> (digest: String, lines: [String]) {
        let seed = try DesktopChatGPTConfig.plan(selection, stored: .init(desktop: nil), expectedManagedDigest: nil)
        // The fixture writes only primitive values and empty inline tables; JSON literals are valid TOML here.
        let lines = try seed.edits.map { edit in
            try "\(edit.keyPath) = " + String(decoding: JSONEncoder().encode(edit.value), as: UTF8.self)
        }
        return (seed.digest, lines)
    }

    func testInterruptedCommitRecoversOnlyMatchingAppearance() async throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let receipts = DesktopChatGPTReceipts(directory: sandbox.store.directory, home: sandbox.home)
        let file = sandbox.path("config.toml")
        let absentBundle = sandbox.root.appendingPathComponent("Absent.app")
        let seed = try savedThemeFixture()
        let matched = seed.lines.joined(separator: "\n")
        let edited = matched.replacingOccurrences(
            of: "appearanceDarkChromeTheme.surface = \"#2e3440\"",
            with: "appearanceDarkChromeTheme.surface = \"#123456\""
        )
        XCTAssertNotEqual(edited, matched)
        let interrupted = DesktopChatGPTReceipts.Pending(before: "v2:previous", after: seed.digest)

        for prior in [nil, "v2:previous"] {
            let previousSave = prior.map { _ in Date(timeIntervalSince1970: 100) }
            try receipts.save(.init(committed: prior, savedAt: previousSave, pending: interrupted))
            try edited.write(to: file, atomically: true, encoding: .utf8)
            let stored = try XCTUnwrap(ChatGPTDesktopTheme.appearance(in: sandbox.home))
            let pending = try XCTUnwrap(receipts.load()?.pending)
            XCTAssertThrowsError(try DesktopChatGPTConfig.plan(
                selection, stored: stored, expectedManagedDigest: prior, pending: pending
            )) { XCTAssertEqual($0 as? DesktopChatGPTConfig.Failure, .conflict) }
            try matched.write(to: file, atomically: true, encoding: .utf8)
            let recovered = try await DesktopChatGPTConfig.apply(
                selection, home: sandbox.home, chatGPTBundle: absentBundle,
                expectedManagedDigest: prior, receipts: receipts
            )
            XCTAssertEqual(recovered.managedDigest, seed.digest)
            XCTAssertFalse(recovered.changed)
            let recoveredSave = try XCTUnwrap(recovered.savedAt)
            XCTAssertGreaterThan(recoveredSave, Date(timeIntervalSince1970: 100))
            XCTAssertEqual(try receipts.load(), .init(committed: seed.digest, savedAt: recoveredSave))
            let unchanged = try await DesktopChatGPTConfig.apply(
                selection, home: sandbox.home, chatGPTBundle: absentBundle,
                expectedManagedDigest: prior, receipts: receipts
            )
            XCTAssertEqual(unchanged.savedAt, recoveredSave)
        }
    }

    func testImportTextReflectsTheSavedSlotAndRejectsStaleSelections() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let fixture = try savedThemeFixture()
        let settings = fixture.lines.joined(separator: "\n")
            .replacingOccurrences(
                of: "appearanceDarkChromeTheme.fonts = {}",
                with: "appearanceDarkChromeTheme.fonts = { ui = 'Inter' }"
            )
            .replacingOccurrences(
                of: "appearanceDarkChromeTheme.contrast = 60",
                with: "appearanceDarkChromeTheme.contrast = 71"
            )
        try sandbox.write(settings, to: "config.toml")
        for dark in [false, true] {
            let text = try ChatGPTDesktopTheme.importText(
                for: selection,
                dark: dark,
                in: sandbox.home,
                expectedManagedDigest: fixture.digest
            )
            XCTAssertTrue(text.hasPrefix(ChatGPTDesktopTheme.sharePrefix))
            let data = Data(text.dropFirst(ChatGPTDesktopTheme.sharePrefix.count).utf8)
            let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(payload["variant"] as? String, dark ? "dark" : "light")
            XCTAssertEqual(payload["codeThemeId"] as? String, dark ? "nord" : "codex")
            let theme = try XCTUnwrap(payload["theme"] as? [String: Any])
            XCTAssertEqual(theme["contrast"] as? Int, dark ? 71 : 45)
            XCTAssertEqual(theme["surface"] as? String, dark ? "#2e3440" : AppThemeFixtures.light[.background]?.hex)
            let fonts = try XCTUnwrap(theme["fonts"] as? [String: Any])
            XCTAssertTrue(fonts["code"] is NSNull)
            if dark { XCTAssertEqual(fonts["ui"] as? String, "Inter") } else { XCTAssertTrue(fonts["ui"] is NSNull) }
        }
        let other = DesktopThemeSelection(name: "Everforest", palette: selection.palette, dark: false)
        for (requested, digest) in [(selection, "stale"), (other, fixture.digest)] {
            XCTAssertThrowsError(try ChatGPTDesktopTheme.importText(
                for: requested,
                dark: false,
                in: sandbox.home,
                expectedManagedDigest: digest
            )) {
                XCTAssertEqual($0 as? DesktopChatGPTConfig.Failure, .conflict)
            }
        }
        XCTAssertEqual(sandbox.read("config.toml"), settings)
    }

    func testOnlyACompleteValidatedDiskMatchCanSkipTheServer() async throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let file = sandbox.path("config.toml")
        let bundle = sandbox.root.appendingPathComponent("Absent.app")
        let seed = try savedThemeFixture()
        let lines = seed.lines
        let contents = lines.joined(separator: "\n")
        try contents.write(to: file, atomically: true, encoding: .utf8)
        let legacy = try ChatGPTDesktopTheme.managedDigest(ChatGPTDesktopTheme.appearance(in: sandbox.home))
        for digest in [legacy, seed.digest] {
            let same = try await DesktopChatGPTConfig.apply(
                selection, home: sandbox.home, chatGPTBundle: bundle, expectedManagedDigest: digest
            )
            XCTAssertFalse(same.changed)
            XCTAssertEqual(same.managedDigest, seed.digest)
        }
        let partial = lines.filter { !$0.hasPrefix("desktop.appearanceLightChromeTheme.fonts = ") }
            .joined(separator: "\n")
        XCTAssertNotEqual(partial, contents)
        for (source, receipt) in [(contents, "stale receipt"), (partial, seed.digest)] {
            try source.write(to: file, atomically: true, encoding: .utf8)
            do {
                _ = try await DesktopChatGPTConfig.apply(
                    selection, home: sandbox.home, chatGPTBundle: bundle, expectedManagedDigest: receipt
                )
                XCTFail("An incomplete or unowned match must be checked by the versioned service.")
            } catch {
                XCTAssertEqual(error as? DesktopChatGPTConfig.Failure, .unavailable)
            }
        }
    }

    func testCancellationWhileInitializingOrReadingDoesNotWaitForTheServerTimeout() async throws {
        for stage in ["initialize", "read"] {
            let sandbox = try AppThemeSandbox()
            defer { sandbox.remove() }
            try "[desktop\n".write(to: sandbox.path("config.toml"), atomically: true, encoding: .utf8)
            let script = """
            #!/bin/sh
            read -r initialize
            if [ "\(stage)" = read ]; then
                echo '{"id":1,"result":{}}'
                read -r initialized
                read -r request
            fi
            : > "$CODEX_HOME/waiting"
            read -r next
            """
            let bundle = try fixtureServer(script, in: sandbox)
            let task = Task { [selection] in
                try await DesktopChatGPTConfig.apply(
                    selection, home: sandbox.home, chatGPTBundle: bundle, expectedManagedDigest: nil
                )
            }
            defer { task.cancel() }
            try await waitForRequest(in: sandbox)
            let cancelledAt = ContinuousClock.now
            task.cancel()
            do {
                _ = try await task.value
                XCTFail("Cancelled \(stage) should not complete.")
            } catch {
                XCTAssertTrue(error is CancellationError, "\(stage): \(error)")
            }
            XCTAssertLessThan(cancelledAt.duration(to: .now), .seconds(3), stage)
        }
    }

    func testCancellationAfterWriteDispatchStillReturnsTheCommittedReceipt() async throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let bundle = try fixtureServer(#"""
        #!/bin/sh
        read -r initialize
        echo '{"id":1,"result":{}}'
        read -r initialized
        read -r request
        printf '{"id":2,"result":{"layers":[{"name":{"type":"user","file":"%s/config.toml"},"version":"v1","config":{}}]}}\n' "$CODEX_HOME"
        read -r write
        : > "$CODEX_HOME/waiting"
        while [ ! -f "$CODEX_HOME/ack" ]; do sleep 0.02; done
        echo '{"id":3,"result":{"status":"ok"}}'
        """#, in: sandbox)
        let task = Task { [selection] in
            try await DesktopChatGPTConfig.apply(
                selection, home: sandbox.home, chatGPTBundle: bundle, expectedManagedDigest: nil
            )
        }
        defer { task.cancel() }
        try await waitForRequest(in: sandbox)
        task.cancel()
        try Data().write(to: sandbox.path("ack"))
        let result = try await task.value
        let plan = try DesktopChatGPTConfig.plan(selection, stored: .init(desktop: nil), expectedManagedDigest: nil)
        XCTAssertTrue(result.changed)
        XCTAssertEqual(result.managedDigest, plan.digest)
    }

    private func fixtureServer(_ script: String, in sandbox: AppThemeSandbox) throws -> URL {
        let bundle = sandbox.root.appendingPathComponent("Fake.app")
        let server = bundle.appendingPathComponent("Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        try FileManager.default.createDirectory(
            at: server.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try script.write(to: server, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: server.path)
        return bundle
    }

    private func waitForRequest(in sandbox: AppThemeSandbox) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !FileManager.default.fileExists(atPath: sandbox.path("waiting").path) {
            guard ContinuousClock.now < deadline else {
                throw NSError(domain: "ConfigServerFixture", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "The server did not receive the request."
                ])
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    #if OMNIWM_LIVE_CHECKS
        func testBundledServerWritesOnlyAppearanceAndRepeatsWithoutEditing() async throws {
            let path = ProcessInfo.processInfo.environment["OMNIWM_TEST_CHATGPT_BUNDLE"] ?? "/Applications/ChatGPT.app"
            let bundle = URL(fileURLWithPath: path, isDirectory: true)
            let server = bundle.appendingPathComponent("Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
            guard FileManager.default.isExecutableFile(atPath: server.path) else {
                throw MissingTestPrerequisite("The bundled ChatGPT app-server is required.")
            }
            let sandbox = try AppThemeSandbox()
            defer { sandbox.remove() }
            let file = sandbox.home.appendingPathComponent("config.toml")
            let keep = "unrelated = 'unchanged' # keep spelling and comment"
            let font = "fonts = { ui = 'Inter' } # custom font"
            try """
            # keep header
            [desktop] # keep section
            \(keep)
            appearanceTheme = "light" # keep inline

            [desktop.appearanceDarkChromeTheme]
            \(font)

            [other]
            number = 12 # keep trailing section
            """.write(to: file, atomically: true, encoding: .utf8)
            let result = try await DesktopChatGPTConfig.apply(
                selection,
                home: sandbox.home,
                chatGPTBundle: bundle,
                expectedManagedDigest: nil
            )
            XCTAssertTrue(result.changed)
            let written = try String(contentsOf: file, encoding: .utf8)
            for token in [
                "# keep header",
                "[desktop] # keep section",
                keep,
                font,
                "# keep inline",
                "number = 12 # keep trailing section"
            ] {
                XCTAssertTrue(written.contains(token))
            }
            let absentBundle = sandbox.root.appendingPathComponent("Absent.app")
            let same = try await DesktopChatGPTConfig.apply(
                selection, home: sandbox.home, chatGPTBundle: absentBundle, expectedManagedDigest: result.managedDigest
            )
            XCTAssertFalse(same.changed)
            XCTAssertEqual(same.managedDigest, result.managedDigest)
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), written)
        }
    #endif
}
