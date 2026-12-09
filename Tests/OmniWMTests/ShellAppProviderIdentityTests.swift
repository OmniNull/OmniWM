// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ShellAppProviderIdentityTests: XCTestCase {
    func testSnapshotUsesItsOwnReceiptAndTheLivePackageLaunchGeneration() throws {
        let app = ShellAppAuthoringFixture()
        defer { try? app.remove() }
        let program = "app-provider"
        let manifest = app.manifest.replacingOccurrences(
            of: "return {", with: """
            return {
                capabilities = { provider = true },
                provider = { command = { "\(program)" } },
            """
        )
        try app.write(manifest: manifest)
        let origin = ShellStyleInstaller.Origin(repository: 351, kind: "app", path: "apps/\(app.id)")
        let original = ShellStyleInstaller.Receipt(
            source: "catalog:example/\(app.id)", version: "1.0.0", files: [:], catalog: app.id, origin: origin,
            payload: "first-app-payload"
        )
        let receiptURL = app.folder.appendingPathComponent(ShellStyleInstaller.receiptName)
        try JSONEncoder().encode(original).write(to: receiptURL)
        let snapshot = try ShellAppSnapshot(of: app.folder, apps: app.directory)
        let updated = ShellStyleInstaller.Receipt(
            source: original.source, version: "2.0.0", files: [:], catalog: original.catalog, origin: original.origin,
            payload: "second-app-payload"
        )
        try JSONEncoder().encode(updated).write(to: receiptURL, options: .atomic)

        let oldDefinition = try ShellAppDefinition.load(id: app.id, folder: snapshot.folder, home: app.folder)
        let oldSource = try oldDefinition.source()
        let component = try XCTUnwrap(oldSource.componentDescriptors.first)
        let principal = ShellWidgetPrincipal(
            role: .component, name: app.id, source: "origin:\(origin.repository)/\(origin.kind)/\(origin.path)"
        )
        XCTAssertEqual(component.providerApprovalKey, .init(
            subject: .saved(principal), command: [program], version: original.version, payload: original.payload
        ))
        XCTAssertEqual(component.providerLaunchGeneration, ShellProviderLaunchGate.generation(for: app.folder))
    }
}
