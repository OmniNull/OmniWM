// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class AppThemeRecoveryTests: XCTestCase {
    func testRollbackReportsTheOriginalConflictAndBothRecoveryCopies() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let created = sandbox.path(".config/recovery/created")
        let existing = sandbox.path(".config/recovery/existing")
        let conflict = sandbox.path(".config/recovery/conflict")
        try sandbox.write("existing before", to: ".config/recovery/existing")
        try sandbox.write("conflict before", to: ".config/recovery/conflict")
        let after = "theme output"
        let displaced = "a concurrent save"
        let latest = "a newer save"
        var engine = sandbox.engine(AppThemeFakeEnvironment())
        engine.replacementCheckpoint = { url, checkpoint in
            do {
                switch (url.lastPathComponent, checkpoint) {
                case ("conflict", .beforeRename):
                    try displaced.write(to: url, atomically: true, encoding: .utf8)
                case (_, .beforeRename) where (try? String(contentsOf: url, encoding: .utf8)) == after:
                    try displaced.write(to: url, atomically: true, encoding: .utf8)
                case ("created", .beforeRecovery),
                     ("existing", .beforeRecovery):
                    try latest.write(to: url, atomically: true, encoding: .utf8)
                default:
                    break
                }
            } catch { XCTFail("Could not arrange the concurrent save: \(error)") }
        }
        let target = AppThemeTarget(
            id: "recovery", name: "Recovery",
            outputs: [created, existing, conflict].map { AppThemeOutput(path: $0.path, template: .text(after)) },
            reload: nil
        )
        var job = AppThemeJob(palette: AppThemeFixtures.palette, dark: true, targets: [target])
        job.takeOver = [
            existing.path: AppThemeFileWriter.digest("existing before"),
            conflict.path: AppThemeFileWriter.digest("conflict before")
        ]
        let report = engine.run(job)
        let result = try XCTUnwrap(report.results[target.id])
        XCTAssertEqual(result.outcome, .conflict)
        XCTAssertEqual(result.conflictPaths, [engine.policy.display(conflict)])
        XCTAssertTrue(result.message.contains("Review and replace it"))
        XCTAssertEqual(report.reviewAgain, [target.id])
        for file in [created, existing] {
            let copy = try XCTUnwrap(AppThemeSeen.leftovers(beside: file).first { $0.contains(file.lastPathComponent) })
            let path = file.deletingLastPathComponent().appendingPathComponent(copy)
            XCTAssertTrue(result.message.contains(path.path))
            XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), displaced)
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), latest)
        }
        XCTAssertEqual(try String(contentsOf: conflict, encoding: .utf8), displaced)
    }
}
