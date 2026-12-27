// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class DesktopChatGPTConfigSessionTests: XCTestCase {
    func testDistinctThemesReuseTheHelperAndReconnectIfItsReadFails() async throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let bundle = try installFake(in: sandbox)
        let session = DesktopChatGPTConfigSession()
        func apply(_ name: String) async throws {
            let result = try await DesktopChatGPTConfig.apply(
                theme(name), home: sandbox.home, chatGPTBundle: bundle, expectedManagedDigest: nil, session: session
            )
            XCTAssertTrue(result.changed)
        }
        try await apply("Everforest")
        try await apply("Nord")
        XCTAssertEqual(sandbox.read("launches"), "start\n")
        XCTAssertEqual(sandbox.read("writes"), "v0\nv1\n")

        try sandbox.write("", to: "interrupt-next-read")
        try await apply("Gruvbox")
        XCTAssertEqual(sandbox.read("launches"), "start\nstart\n")
        XCTAssertEqual(sandbox.read("writes"), "v0\nv1\nv2\n")
    }

    func testIdleHelperExitsWithoutAnotherApply() async throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let bundle = try installFake(in: sandbox)
        let session = DesktopChatGPTConfigSession(idleTimeout: .milliseconds(80))
        _ = try await DesktopChatGPTConfig.apply(
            theme("Everforest"), home: sandbox.home, chatGPTBundle: bundle, expectedManagedDigest: nil, session: session
        )
        let deadline = ContinuousClock.now + .seconds(3)
        while sandbox.read("stopped") == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(sandbox.read("stopped"), "stop\n")
        withExtendedLifetime(session) {}
    }

    #if OMNIWM_LIVE_CHECKS
        func testWarmBundledHelperPreservesIndependentEditsAndDetectsColorConflicts() async throws {
            let bundle = URL(
                fileURLWithPath: ProcessInfo.processInfo.environment["OMNIWM_TEST_CHATGPT_BUNDLE"]
                    ?? "/Applications/ChatGPT.app"
            )
            let executable = bundle
                .appendingPathComponent("Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
            guard FileManager.default.isExecutableFile(atPath: executable.path) else {
                throw MissingTestPrerequisite("The bundled ChatGPT app-server is required.")
            }
            let sandbox = try AppThemeSandbox()
            defer { sandbox.remove() }
            try sandbox.write("[desktop]\nappearanceTheme = \"light\"\n", to: "config.toml")
            let session = DesktopChatGPTConfigSession()
            func apply(_ name: String, receipt: String?) async throws -> DesktopChatGPTConfig.Result {
                try await DesktopChatGPTConfig.apply(
                    theme(name), home: sandbox.home, chatGPTBundle: bundle,
                    expectedManagedDigest: receipt, session: session
                )
            }
            let first = try await apply("Everforest", receipt: nil)
            let independent = "\n[test_fixture]\npersonal = 'keep me' # separate editor\n"
            let saved = try XCTUnwrap(sandbox.read("config.toml"))
            try sandbox.write(saved + independent, to: "config.toml")
            let second = try await apply("Nord", receipt: first.managedDigest)
            XCTAssertTrue(second.changed)
            let nord = try XCTUnwrap(sandbox.read("config.toml"))
            XCTAssertTrue(nord.contains(independent))
            let edited = nord.replacingOccurrences(of: "#88c0d0", with: "#be0045", options: .caseInsensitive)
            XCTAssertNotEqual(edited, nord)
            try sandbox.write(edited, to: "config.toml")
            do {
                _ = try await apply("Everforest", receipt: second.managedDigest)
                XCTFail("An external change to Nord’s managed accent must be preserved")
            } catch {
                XCTAssertEqual(error as? DesktopChatGPTConfig.Failure, .conflict)
            }
            XCTAssertEqual(sandbox.read("config.toml"), edited)
        }
    #endif

    private func theme(_ name: String) -> DesktopThemeSelection {
        DesktopThemeSelection(name: name, palette: AppThemeFixtures.palette, dark: true)
    }

    private func installFake(in sandbox: AppThemeSandbox) throws -> URL {
        let bundle = sandbox.root.appendingPathComponent("ChatGPT.app")
        let executable = bundle.appendingPathComponent("Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        try FileManager.default.createDirectory(
            at: executable.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let script = #"""
        #!/bin/sh
        cd "$CODEX_HOME" || exit 1
        echo start >> launches
        trap 'echo stop >> stopped' EXIT
        trap 'exit 0' TERM
        while IFS= read -r request; do
            id=${request#*\"id\":}
            id=${id%%[!0-9]*}
            case "$request" in
                *'"method":"initialize"'*)
                    printf '{"id":%s,"result":{}}\n' "$id" ;;
                *'"method":"config'*'read"'*)
                    if test -f interrupt-next-read; then rm interrupt-next-read; exit 1; fi
                    version=$(wc -l < writes 2>/dev/null) || version=0
                    printf '{"id":%s,"result":{"layers":[{"name":{"type":"user","file":"%s/config.toml"},"version":"v%d","config":{"desktop":{}}}]}}\n' "$id" "$CODEX_HOME" "$version" ;;
                *'"method":"config'*'batchWrite"'*)
                    version=$(wc -l < writes 2>/dev/null) || version=0
                    version=$(printf 'v%d' "$version")
                    case "$request" in
                        *'"expectedVersion":"'"$version"'"'*)
                            echo "$version" >> writes
                            printf '{"id":%s,"result":{"status":"ok"}}\n' "$id" ;;
                        *) exit 1 ;;
                    esac ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return bundle
    }
}
