// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
@testable import OmniWM
import Synchronization
import XCTest

@MainActor
final class ShellProviderLaunchGateTests: XCTestCase {
    func testTheHoldObservesTheChildExitWithoutWaitingForTheDescendantsPipe() async throws {
        let fixture = try Fixture(parent: FileManager.default.temporaryDirectory, descendant: true)
        let ready = expectation(description: "The provider forked a descendant")
        let descendants = Mutex<[pid_t]>([])
        let provider = fixture.provider { _, line in
            guard let pid = pid_t(line.text) else { return }
            descendants.withLock { $0.append(pid) }
            ready.fulfill()
        }
        addTeardownBlock {
            for pid in descendants.withLock({ $0 }) { _ = Darwin.kill(pid, SIGTERM) }
            await provider.close()
            try FileManager.default.removeItem(at: fixture.package)
        }
        await provider.reconcile(fixture.configuration)
        await fulfillment(of: [ready], timeout: failureBound)
        let pid = try XCTUnwrap(descendants.withLock { $0.first })
        let directChild = await provider.activeProcessIdentifier
        XCTAssertNotNil(directChild)

        let hold = try ShellProviderLaunchGate.beginHold(at: fixture.package)
        XCTAssertFalse(ShellProviderLaunchGate.allows(fixture.generation))
        let retired = expectation(description: "The hold observed the direct provider's exit")
        Task {
            await hold.retire()
            retired.fulfill()
        }
        await fulfillment(of: [retired], timeout: failureBound)
        let retiredProcess = await provider.activeProcessIdentifier
        XCTAssertNil(retiredProcess)
        XCTAssertEqual(Darwin.kill(pid, 0), 0)

        await hold.finish(committed: true)
        XCTAssertFalse(ShellProviderLaunchGate.allows(fixture.generation))
        await provider.reconcile(fixture.configuration)
        let staleProcess = await provider.activeProcessIdentifier
        XCTAssertNil(staleProcess)
        XCTAssertNotEqual(ShellProviderLaunchGate.generation(for: fixture.package), fixture.generation)
    }

    func testRollbackAdmitsAProviderThatFirstRegisteredDuringTheHold() async throws {
        let fixture = try Fixture(parent: FileManager.default.temporaryDirectory, descendant: false)
        let ready = expectation(description: "The restored generation started its approved provider")
        let provider = fixture.provider { _, line in
            if line.text == Fixture.ready { ready.fulfill() }
        }
        addTeardownBlock {
            await provider.close()
            try FileManager.default.removeItem(at: fixture.package)
        }
        let hold = try ShellProviderLaunchGate.beginHold(at: fixture.package)
        await hold.retire()
        await provider.reconcile(fixture.configuration)
        let heldProcess = await provider.activeProcessIdentifier
        XCTAssertNil(heldProcess)

        await hold.finish(committed: false)
        await fulfillment(of: [ready], timeout: failureBound)
        let restoredProcess = await provider.activeProcessIdentifier
        XCTAssertNotNil(restoredProcess)
        XCTAssertEqual(ShellProviderLaunchGate.generation(for: fixture.package), fixture.generation)
    }
}

extension ShellProvider {
    fileprivate var activeProcessIdentifier: pid_t? {
        process?.processIdentifier
    }
}

private struct Fixture: Sendable {
    let package: URL
    let generation: ShellProviderLaunchGate.Generation
    let configuration: ShellProviderConfiguration
    static let ready = "ready"
    private static let forkArgument = "fork"

    init(parent: URL, descendant: Bool) throws {
        package = parent.appendingPathComponent("OmniWMProviderGate-\(UUID().uuidString)", isDirectory: true)
        let widget = "widget"
        let folder = package.appendingPathComponent(widget, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let program = "provider.pl"
        let url = folder.appendingPathComponent(program)
        try Self.source.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        let command = descendant ? [program, Self.forkArgument] : [program]
        let base = try ShellProviderConfiguration.fixture(widget: widget, folder: folder, command: command)
        generation = ShellProviderLaunchGate.generation(for: package)
        configuration = ShellProviderConfiguration(
            widget: base.widget, instance: base.instance, folder: base.folder, options: base.options,
            sha256: base.sha256, approvalKey: base.approvalKey, launchGeneration: generation
        )
    }

    func provider(
        diagnostic: @escaping @Sendable (ShellProviderIdentity, ShellProviderDiagnostics.Line) -> Void
    ) -> ShellProvider {
        let permissions = ShellNetworkPermissions()
        if let digest = configuration.sha256 {
            var saved = ShellPermissionDecisions()
            saved.setProgram(.allowed, for: ShellProviderApproval(key: configuration.approvalKey, sha256: digest))
            permissions.update(decisions: saved)
        }
        return ShellProvider(
            owner: ShellServiceOwner(generation: 1, owner: 1, epoch: 1),
            inbox: ShellProviderInbox(), permissions: permissions, diagnostics: diagnostic
        )
    }

    private static let source = """
    #!/usr/bin/perl
    use strict;
    use warnings;
    use POSIX ();
    select STDERR; $| = 1;
    if (@ARGV && $ARGV[0] eq '\(forkArgument)') {
        my $pid = fork();
        die 'fork failed' unless defined($pid);
        if ($pid == 0) {
            close(STDIN);
            POSIX::setsid() >= 0 or die 'setsid failed';
            print STDERR "$$\\n";
            POSIX::pause();
            exit(0);
        }
    } else {
        print STDERR "\(ready)\\n";
    }
    1 while <STDIN>;
    """
}
