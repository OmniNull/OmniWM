// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ConfigScriptEventFilterDeliveryTests: XCTestCase {
    private typealias Fixture = ConfigScriptCallbackQueueTests.Fixture

    private struct AppSample {
        let kind: ConfigScriptEventKind
        let bundle: String
        let name: String

        init(_ kind: ConfigScriptEventKind, _ bundle: String, _ name: String) {
            self.kind = kind
            self.bundle = bundle
            self.name = name
        }
    }

    func testEdgeFiltersSelectReadsBeforeControllerAndManagerCapture() async throws {
        let fixture = try Fixture(test: self)
        defer { fixture.controller.stopConfigScript() }
        let controller = fixture.controller
        let controllerBundle = "test.filter.controller"
        let managerBundle = "test.filter.manager"
        fixture.apply(try await fixture.load([
            "local wm = omniwm",
            "wm.on('window.move_to_workspace', function(e)",
            "    assert(e.bundleId == '\(controllerBundle)' and e.windows == nil)",
            "end, { filter = { bundleId = '\(controllerBundle)', workspace = {'\(fixture.origin)', '\(fixture.destination)'} } })",
            "wm.on('window.move_to_workspace', function(e)",
            "    assert(e.bundleId == '\(managerBundle)' and e.windows ~= nil)",
            "end, { filter = { bundleId = {'unused.bundle', '\(managerBundle)'}, workspace = '\(fixture.destination)' }, reads = {'windows'} })"
        ]))
        let observer = try XCTUnwrap(fixture.script.eventObservers)
        let queue = try XCTUnwrap(fixture.script.callbackQueue)
        let before = omni_config_vm_entry_count()
        #if DEBUG || OMNIWM_CONFIG_CALLBACK_TRACE
            let captures = ConfigScriptSnapshot.captures
        #endif
        let controllerMiss = workspaceEvent(nil, workspace: fixture.destination, in: fixture)
        let managerMiss = workspaceEvent(managerBundle, workspace: fixture.origin, in: fixture)
        observer.publishNative(.windowMoveToWorkspace, controllerMiss, controller: controller)
        observer.publishNative(.windowMoveToWorkspace, managerMiss, in: controller.workspaceManager)
        XCTAssertFalse(queue.hasPendingWork)
        let controllerHit = workspaceEvent(controllerBundle, workspace: fixture.origin, in: fixture)
        observer.publishNative(.windowMoveToWorkspace, controllerHit, controller: controller)
        #if DEBUG || OMNIWM_CONFIG_CALLBACK_TRACE
            XCTAssertEqual(ConfigScriptSnapshot.captures, captures)
        #endif
        let managerHit = workspaceEvent(managerBundle, workspace: fixture.destination, in: fixture)
        observer.publishNative(.windowMoveToWorkspace, managerHit, in: controller.workspaceManager)
        #if DEBUG || OMNIWM_CONFIG_CALLBACK_TRACE
            XCTAssertEqual(ConfigScriptSnapshot.captures - captures, 1)
        #endif
        await queue.waitUntilParked()
        assertConfigVMEntries(2, since: before)
        XCTAssertNil(fixture.script.diagnostic)
    }

    func testCurrentSampleFilterDoesNotExcludeAnotherListenerFromFollowUp() async throws {
        let fixture = try Fixture(test: self)
        defer { fixture.controller.stopConfigScript() }
        let manager = fixture.controller.workspaceManager
        let monitor = try XCTUnwrap(manager.monitors.first)
        let origin = try XCTUnwrap(manager.workspaceId(named: fixture.origin))
        let destination = try XCTUnwrap(manager.workspaceId(named: fixture.destination))
        let visits = [fixture.destination, fixture.origin]
        fixture.apply(try await fixture.load([
            "local wm, visited = omniwm, {}",
            "wm.on('workspace.active', function(e)",
            "    table.insert(visited, e.name)",
            "    assert(#visited == 1 and e.name == '\(fixture.destination)')",
            "    wm.dispatch(wm.cmd.switchWorkspace('\(fixture.origin)'))",
            "end, { filter = { workspace = '\(fixture.destination)' } })",
            "wm.on('workspace.active', function(e)",
            "    table.insert(visited, e.name)",
            "end, { filter = { workspace = '\(fixture.origin)' } })",
            "wm.command('Verify follow-up', function() assert(table.concat(visited, '|') == '\(visits.joined(separator: "|"))') end)"
        ]))
        let queue = try XCTUnwrap(fixture.script.callbackQueue)
        let before = omni_config_vm_entry_count()
        XCTAssertTrue(manager.setActiveWorkspace(destination, on: monitor.id))
        await queue.waitUntilParked()
        XCTAssertEqual(fixture.controller.activeWorkspace()?.id, origin)
        assertConfigVMEntries(UInt64(visits.count), since: before)
        XCTAssertNil(fixture.script.diagnostic)
        try await check(fixture, queue)
    }

    func testPerWindowFiltersRetainPendingHitOnMissAndReplaceWithNewListener() async throws {
        let fixture = try Fixture(test: self)
        defer { fixture.controller.stopConfigScript() }
        let first = "test.filter.first"
        let next = "test.filter.next"
        let missing = "test.filter.miss"
        let initialTitle = "retained title"
        let batches = [["title:" + initialTitle], ["minimized:" + next]]
        fixture.apply(try await fixture.load([
            "local wm, values = omniwm, {}",
            "wm.on('window.title', function(e) table.insert(values, 'title:' .. e.title) end, { filter = { bundleId = '\(first)' } })",
            "wm.on('window.minimize', function(e) error('superseded minimize') end, { filter = { bundleId = '\(first)' } })",
            "wm.on('window.minimize', function(e)",
            "    assert(e.minimized == false)",
            "    table.insert(values, 'minimized:' .. e.bundleId)",
            "end, { filter = { bundleId = '\(next)' } })",
            "wm.command('Verify per-window filters', function() assert(table.concat(values, '|') == '\(batches.flatMap { $0 }.joined(separator: "|"))') end)"
        ]))
        let observer = try XCTUnwrap(fixture.script.eventObservers)
        let queue = try XCTUnwrap(fixture.script.callbackQueue)
        let session = fixture.controller.scriptSession
        let token = WindowToken(pid: getpid(), windowId: Int(getpid()))
        let before = omni_config_vm_entry_count()
        for (title, bundle) in [(initialTitle, first), ("filtered title", missing)] {
            observer.publishTitle(
                .init(token: token, session: session.identity, epoch: session.epoch, title: title, bundle: bundle),
                controller: fixture.controller
            )
        }
        await queue.waitUntilParked()
        assertConfigVMEntries(UInt64(batches[0].count), since: before)
        XCTAssertNil(fixture.script.diagnostic)
        for (bundle, minimized) in [(first, true), (next, false), (missing, true)] {
            observer.publishNative(.windowMinimize, .init(
                id: .window(token, session.identity, session.epoch),
                bundleId: bundle,
                edge: .minimized(minimized)
            ))
        }
        await queue.waitUntilParked()
        assertConfigVMEntries(UInt64(batches.flatMap { $0 }.count), since: before)
        XCTAssertNil(fixture.script.diagnostic)
        try await check(fixture, queue)
    }

    func testAppReplacementCountsOnlyUnreadAdmittedSamplesOfTheSameKind() async throws {
        let fixture = try Fixture(test: self)
        defer { fixture.controller.stopConfigScript() }
        let activated: ConfigScriptEventKind = .appActivated
        let deactivated: ConfigScriptEventKind = .appDeactivated
        let accepted = "test.filter.app"
        let dropped = "test.filter.other"
        let burst = [
            AppSample(activated, accepted, "first activation"), AppSample(deactivated, accepted, "first deactivation"),
            AppSample(activated, dropped, "ignored activation"), AppSample(activated, accepted, "last activation"),
            AppSample(deactivated, accepted, "last deactivation"), AppSample(
                activated,
                dropped,
                "ignored final activation"
            )
        ]
        let fresh = [AppSample(deactivated, accepted, "after both slots were read")]
        let batches = [burst, fresh]
        let kinds = [activated, deactivated]
        let expected: [String] = batches.flatMap { batch in
            kinds.compactMap { kind in
                let delivered = batch.filter { $0.kind == kind && $0.bundle == accepted }
                return delivered.last.map { "\(kind.rawValue):\($0.name):\(delivered.count - 1)" }
            }
        }
        let declaration = kinds.map { kind in
            "wm.on('\(kind.rawValue)', function(e) table.insert(received, '\(kind.rawValue):' .. e.name .. ':' .. e.missed) end, { filter = { bundleId = '\(accepted)' } })"
        }
        fixture.apply(try await fixture.load(["local wm, received = omniwm, {}"] + declaration + [
            "wm.command('Verify replacements', function() assert(table.concat(received, '|') == '\(expected.joined(separator: "|"))') end)"
        ]))
        let observer = try XCTUnwrap(fixture.script.eventObservers)
        let queue = try XCTUnwrap(fixture.script.callbackQueue)
        let before = omni_config_vm_entry_count()
        for batch in batches {
            for sample in batch {
                observer.publishNative(sample.kind, .init(name: sample.name, bundleId: sample.bundle, edge: .missed))
            }
            await queue.waitUntilParked()
            XCTAssertNil(fixture.script.diagnostic)
        }
        assertConfigVMEntries(UInt64(expected.count), since: before)
        try await check(fixture, queue)
    }

    private func workspaceEvent(_ bundle: String?, workspace: String, in fixture: Fixture) -> ConfigScriptNativeEvent {
        let session = fixture.controller.scriptSession
        let token = WindowToken(pid: getpid(), windowId: Int(getpid()))
        return .init(
            id: .window(token, session.identity, session.epoch),
            bundleId: bundle,
            edge: .workspace(id: nil, name: workspace, previousName: fixture.destination)
        )
    }

    private func check(_ fixture: Fixture, _ queue: ConfigScriptCallbackQueue) async throws {
        let check = try XCTUnwrap(fixture.script.acceptedCommands.first)
        XCTAssertEqual(fixture.press(.configFunction(check.function)), .executed)
        await queue.waitUntilParked()
        XCTAssertNil(fixture.script.diagnostic)
    }
}
