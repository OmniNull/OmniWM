// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class DesktopThemeMacAppearanceTests: XCTestCase {
    func testIconStylesMatchTheSystemsReadback() async throws {
        try XCTSkipUnless((26 ... 27).contains(ProcessInfo.processInfo.operatingSystemVersion.majorVersion))
        let probe = """
        ObjC.import("AppKit")
        const cls = $.NSClassFromString("SLSIconAppearanceConfiguration")
        Number(cls.fetchCurrentIconAppearanceConfiguration.iconAppearanceTheme)
        """
        let styles: [(String, DesktopThemeMacAppearance.IconStyle)] = [
            ("RegularAutomatic", .regularAutomatic), ("TintedAutomatic", .tintedAutomatic)
        ]
        for (token, style) in styles {
            // NSArgumentDomain is local to the probe process and leaves the user's icon style alone.
            let result = try await LauncherProcess.run(
                executable: "/usr/bin/osascript",
                arguments: ["-l", "JavaScript", "-e", probe, "--", "-AppleIconAppearanceTheme", token],
                environment: ProcessInfo.processInfo.environment, deadline: 5
            )
            let output = String(decoding: result.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertEqual(result.status, 0, output)
            XCTAssertEqual(UInt32(output), style.rawValue, token)
        }
    }
}
