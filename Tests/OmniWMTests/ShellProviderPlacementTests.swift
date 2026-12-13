// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ShellProviderPlacementTests: XCTestCase {
    func testUpdateStopsTheDirectChildBeforeCommitAndTheNewVersionAsks() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let receipt = try await fixture.install(version: fixture.firstVersion)
        let old = try fixture.configuration()
        let requested = expectation(description: "New version asks for program approval")
        let (version, digest) = (fixture.nextVersion, fixture.executableDigest)
        let provider = fixture.supervisor { approval in
            XCTAssertEqual(approval.key.version, version)
            XCTAssertEqual(approval.sha256, digest)
            requested.fulfill()
        }
        addTeardownBlock { await provider.close() }
        fixture.allow(old)
        await provider.reconcile(try fixture.configuration())
        let running = await provider.childPID()
        let pid = try XCTUnwrap(running)
        fixture.coordinator.commitNetworkDecisions = { _ in
            XCTAssertFalse(ShellProviderLaunchGate.permits(old.launchGeneration))
            XCTAssertEqual(Darwin.kill(pid, 0), -1)
            XCTAssertEqual(errno, ESRCH)
            XCTAssertEqual(try ShellStyleInstaller.receipt(in: fixture.target)?.version, fixture.nextVersion)
        }

        _ = try await fixture.install(version: fixture.nextVersion, expected: receipt)
        XCTAssertFalse(ShellProviderLaunchGate.permits(old.launchGeneration))
        XCTAssertEqual(fixture.permissions.decide(fixture.approval(old)), .allowed)
        let current = try fixture.configuration()
        XCTAssertEqual(current.command, old.command)
        XCTAssertEqual(current.approvalKey.payload, old.approvalKey.payload)
        XCTAssertNotEqual(current.approvalKey, old.approvalKey)
        XCTAssertTrue(ShellProviderLaunchGate.permits(current.launchGeneration))
        await provider.reconcile(current)
        await fulfillment(of: [requested], timeout: failureBound)
        XCTAssertEqual(fixture.inbox.binding(for: fixture.owner)?.status, .notApproved)
    }

    func testRejectedPlacementRestartsTheRestoredProgramWithANewIncarnation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let receipt = try await fixture.install(version: fixture.firstVersion)
        let provider = fixture.supervisor()
        addTeardownBlock { await provider.close() }
        fixture.allow(try fixture.configuration())
        let old = try fixture.configuration()
        await provider.reconcile(old)
        let identity = try XCTUnwrap(fixture.inbox.binding(for: fixture.owner)?.identity)
        fixture.coordinator.commitNetworkDecisions = { _ in throw Rejection.settings }

        do {
            _ = try await fixture.install(version: fixture.nextVersion, expected: receipt)
            XCTFail("The failing permission write should undo placement")
        } catch {
            XCTAssertEqual(error as? Rejection, .settings)
        }

        XCTAssertEqual(try ShellStyleInstaller.receipt(in: fixture.target), receipt)
        XCTAssertEqual(try fixture.configuration().approvalKey, old.approvalKey)
        XCTAssertTrue(ShellProviderLaunchGate.permits(old.launchGeneration))
        let restored = try XCTUnwrap(fixture.inbox.binding(for: fixture.owner))
        XCTAssertGreaterThan(restored.identity.incarnation, identity.incarnation)
        XCTAssertEqual(restored.status, .running)
    }

    func testIdenticalReinstallKeepsConsentAndRetiresTheRemovedLaunchGeneration() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let receipt = try await fixture.install(version: fixture.firstVersion)
        let original = try fixture.configuration()
        fixture.allow(original)

        _ = try await fixture.coordinator.removeWidget(fixture.name, expected: receipt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.target.path))
        XCTAssertFalse(ShellProviderLaunchGate.permits(original.launchGeneration))
        _ = try await fixture.install(version: fixture.firstVersion)
        let reinstalled = try fixture.configuration()
        XCTAssertEqual(reinstalled.approvalKey, original.approvalKey)
        XCTAssertEqual(reinstalled.sha256, fixture.executableDigest)
        XCTAssertNotEqual(reinstalled.launchGeneration, original.launchGeneration)
        XCTAssertTrue(ShellProviderLaunchGate.permits(reinstalled.launchGeneration))
    }

    private enum Rejection: Error {
        case settings
    }
}

extension ShellProviderPlacementTests {
    @MainActor
    private struct Fixture {
        let shell = ShellStyleFixture.temporaryRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let name = "program-probe"
        let firstVersion = "1.0.0"
        let nextVersion = "1.1.0"
        let command = "probe"
        let executable = Data("#!/usr/bin/perl\nwhile (<STDIN>) {}\n".utf8)
        let permissions = ShellNetworkPermissions()
        let inbox = ShellProviderInbox()
        let owner = ShellServiceOwner(generation: 1, owner: 1, epoch: 1)
        let coordinator: ShellConfigurationCoordinator

        var target: URL {
            shell.appendingPathComponent(ShellStyleInstaller.widgetsFolder).appendingPathComponent(name)
        }

        var executableDigest: String {
            ShellStyleInstaller.digest(executable)
        }

        init() throws {
            try FileManager.default.createDirectory(at: shell, withIntermediateDirectories: true)
            coordinator = ShellConfigurationCoordinator(shellDirectory: shell)
        }

        func install(version: String, expected: ShellStyleInstaller.Receipt? = nil) async throws
            -> ShellStyleInstaller.Receipt
        {
            let origin = ShellStyleInstaller.Origin(repository: 87, kind: "widget", path: "widgets/\(name)")
            let listing = ShellStyleInstaller.Catalog(
                id: "fixture:\(name)",
                kind: "widget",
                commit: version,
                origin: origin
            )
            let payload = ShellStylePayload(name: name, source: "github:fixture/\(name)", files: [
                ShellStyleFile(
                    path: ShellComponentCatalog.manifestName,
                    data: Data("""
                    return { title = 'Probe', views = { 'compact' },
                             capabilities = { provider = true }, provider = { command = { '\(command)' } } }
                    """.utf8),
                    executable: false
                ),
                ShellStyleFile(
                    path: ShellComponentCatalog.sourceName,
                    data: Data("return { views = { compact = function() return ui.box{} end } }".utf8),
                    executable: false
                ),
                ShellStyleFile(path: command, data: executable, executable: true)
            ])
            _ = try await coordinator.installWidget(
                payload, version: version, catalog: listing,
                expected: expected.map { .init(receipt: $0, confirmedEdits: false) }
            )
            return try XCTUnwrap(ShellStyleInstaller.receipt(in: target))
        }

        func configuration() throws -> ShellProviderConfiguration {
            let descriptor = try ShellComponentCatalog.load(name, folder: target)
            var preparation = ShellConsentIdentity.Preparation(shellDirectory: shell)
            return try ShellProviderConfiguration(
                instance: ShellComponentInstance(id: name, widget: name),
                descriptor: preparation.bind(descriptor), permissions: permissions
            )
        }

        func supervisor(trustNeeded: @escaping @Sendable (ShellProviderApproval) -> Void = { _ in }) -> ShellProvider {
            ShellProvider(owner: owner, inbox: inbox, permissions: permissions, trustNeeded: trustNeeded)
        }

        func approval(_ configuration: ShellProviderConfiguration) -> ShellProviderApproval {
            ShellProviderApproval(key: configuration.approvalKey, sha256: executableDigest)
        }

        func allow(_ configuration: ShellProviderConfiguration) {
            var decisions = ShellPermissionDecisions()
            decisions.setProgram(.allowed, for: approval(configuration))
            permissions.update(decisions: decisions)
        }

        func remove() {
            try? FileManager.default.removeItem(at: shell)
        }
    }
}

extension ShellProvider {
    fileprivate func childPID() -> pid_t? {
        process?.processIdentifier
    }
}
