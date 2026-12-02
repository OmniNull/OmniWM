// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ConfigScriptWidgetCommandTests: XCTestCase {
    private typealias Fixture = ConfigScriptCallbackQueueTests.Fixture

    private func reject(_ cases: [(call: String, reason: String)]) async throws {
        let loader = ConfigScriptLoader()
        let setup = ["local wm = omniwm", "local callback = function() end"]
        for (call, reason) in cases {
            let source = (setup + [call]).joined(separator: "\n")
            do {
                _ = try await loader.evaluate(Data(source.utf8), hyperMask: HyperKeyModifiers.default.carbonMask)
                XCTFail("Expected a declaration error for \(call)")
            } catch let error as ConfigScriptError {
                XCTAssertEqual(error.line, setup.count + 1, call)
                XCTAssertTrue(error.message.contains(reason), error.message)
            }
        }
    }

    func testOnlyNamedCommandsAcceptTheBooleanWidgetExportOption() async throws {
        try await reject([
            ("wm.command('Button', callback, {fromWidgets = 'yes'})", "fromWidgets expects a boolean"),
            ("wm.command('Button', callback, {fromWidget = true})", "unknown command option"),
            (
                "wm.on('config.reloaded', callback, {fromWidgets = true})",
                "unknown event option; expected reads or filter"
            ),
            (
                "wm.timer({afterSeconds = \(OMNI_CONFIG_TIMER_MINIMUM_SECONDS)}, callback, {fromWidgets = true})",
                "unknown callback option"
            ),
            ("wm.keymap.set('Control+Option+I', callback, {fromWidgets = true})", "unknown keymap.set option")
        ])
    }

    func testExportedDeclarationsRejectBlankBrokenAndMultilineNames() async throws {
        let separators: [Unicode.Scalar] = ["\u{0000}", "\r", "\n", "\u{0085}", "\u{2028}", "\u{2029}"]
        let invalid = ["''", "' \u{3000} '", "string.char(\(UInt8.max))"] + separators.map {
            "'Start' .. utf8.char(\($0.value)) .. 'End'"
        }
        try await reject(invalid.map { name in
            ("wm.command(\(name), callback, {fromWidgets = true})", "nonempty, single-line UTF-8 name")
        })
    }

    func testLookupUsesAcceptedNameIdentityAndRequiresOptIn() async throws {
        let fixture = try Fixture(test: self)
        defer { fixture.controller.stopConfigScript() }
        let exported = "Édit window"
        let privateName = "Palette only"
        let optedOut = "Explicitly private"
        fixture.apply(try await fixture.load([
            "omniwm.command(' \(exported) ', function() end, {fromWidgets = true, reads = {'workspaceWindows'}})",
            "omniwm.command('\(privateName)', function() end)",
            "omniwm.command('\(optedOut)', function() end, {fromWidgets = false})"
        ]))
        let rows = fixture.script.acceptedCommands
        XCTAssertEqual(rows.map(\.name), [exported, privateName, optedOut])
        XCTAssertEqual(rows.filter(\.fromWidgets).map(\.name), [exported])
        XCTAssertEqual(rows.first?.reads, .workspaceWindows)
        let queue = try XCTUnwrap(fixture.script.callbackQueue)
        await queue.waitUntilParked()
        let before = omni_config_vm_entry_count()
        for name in [privateName, optedOut, exported.lowercased(), " \(exported) "] {
            XCTAssertEqual(fixture.controller.enqueueWidgetFlexCommand(name), .notExported, name)
        }
        XCTAssertFalse(queue.hasPendingWork)
        XCTAssertEqual(fixture.controller.enqueueWidgetFlexCommand(
            exported.decomposedStringWithCanonicalMapping
        ), .accepted)
        await queue.waitUntilParked()
        assertConfigVMEntries(1, since: before)
        XCTAssertNil(fixture.script.diagnostic)
    }

    func testUnavailableDisabledAndOverviewRefuseBeforeReads() async throws {
        let fixture = try Fixture(test: self)
        let controller = fixture.controller
        defer { controller.stopConfigScript() }
        let name = "Inspect"
        controller.configScript = nil
        XCTAssertEqual(controller.enqueueWidgetFlexCommand(name), .unavailable)
        controller.configScript = fixture.script
        XCTAssertEqual(controller.enqueueWidgetFlexCommand(name), .unavailable)
        fixture.apply(try await fixture.load([
            "omniwm.command('\(name)', function() end, {fromWidgets = true, reads = {'workspaceWindows'}})"
        ]))
        let queue = try XCTUnwrap(fixture.script.callbackQueue)
        await queue.waitUntilParked()
        let entries = omni_config_vm_entry_count()
        #if DEBUG || OMNIWM_CONFIG_CALLBACK_TRACE
            let captures = ConfigScriptSnapshot.captures
        #endif
        controller.isEnabled = false
        XCTAssertEqual(controller.enqueueWidgetFlexCommand(name), .disabled)
        controller.isEnabled = true
        controller.settings.overview.enabled = true
        controller.motionPolicy.systemReducesMotion = false
        controller.motionPolicy.animationsEnabled = true
        defer { controller.windowActionHandler.releaseOverviewController() }
        XCTAssertTrue(controller.windowActionHandler.beginOverviewGesture())
        XCTAssertTrue(controller.isOverviewOpen())
        XCTAssertEqual(controller.enqueueWidgetFlexCommand(name), .overview)
        XCTAssertTrue(queue.isParked)
        XCTAssertFalse(queue.hasPendingWork)
        #if DEBUG || OMNIWM_CONFIG_CALLBACK_TRACE
            XCTAssertEqual(ConfigScriptSnapshot.captures, captures)
        #endif
        assertConfigVMEntries(0, since: entries)
    }

    func testWidgetAndPaletteShareCapacityWithoutReportingWidgetRefusalToFlex() async throws {
        let fixture = try Fixture(test: self)
        defer { fixture.controller.stopConfigScript() }
        let name = "Inspect"
        fixture.apply(try await fixture.load([
            "omniwm.command('\(name)', function(ctx) assert(ctx.workspaceWindows) end, "
                + "{fromWidgets = true, reads = {'workspaceWindows'}})"
        ]))
        let queue = try XCTUnwrap(fixture.script.callbackQueue)
        let function = try XCTUnwrap(fixture.script.acceptedCommands.first?.function)
        await queue.waitUntilParked()
        let before = omni_config_vm_entry_count()
        let capacity = ConfigScriptCallbackQueue.capacity
        #if DEBUG || OMNIWM_CONFIG_CALLBACK_TRACE
            let captures = ConfigScriptSnapshot.captures
        #endif
        for _ in 0 ..< capacity - 1 {
            XCTAssertEqual(fixture.controller.enqueueConfigFunction(function), .executed)
        }
        XCTAssertEqual(fixture.controller.enqueueWidgetFlexCommand(name), .accepted)
        XCTAssertEqual(fixture.controller.enqueueWidgetFlexCommand(name), .queueFull)
        XCTAssertNil(fixture.script.diagnostic)
        XCTAssertTrue(queue.hasPendingWork)
        #if DEBUG || OMNIWM_CONFIG_CALLBACK_TRACE
            XCTAssertEqual(ConfigScriptSnapshot.captures - captures, capacity)
        #endif
        assertConfigVMEntries(0, since: before)
        await queue.waitUntilParked()
        assertConfigVMEntries(UInt64(capacity), since: before)
        XCTAssertNil(fixture.script.diagnostic)
    }

    func testWidgetRequestCapturesInteractionFocusAndDeclaredReadsAtAdmission() async throws {
        let fixture = try Fixture(test: self)
        let controller = fixture.controller
        defer { controller.stopConfigScript() }
        let manager = controller.workspaceManager
        let workspace = try XCTUnwrap(manager.workspaceId(named: fixture.origin))
        let captured = WindowToken(pid: getpid(), windowId: Int(getpid()))
        let replacement = WindowToken(pid: captured.pid, windowId: captured.windowId + 1)
        let windowID = ConfigScriptWindowID.string(captured, session: controller.scriptSession.identity)
        let name = "Inspect"
        fixture.apply(try await fixture.load([
            "omniwm.command('\(name)', function(ctx)",
            "    assert(ctx.windowId == '\(windowID)' and ctx.workspace == '\(fixture.origin)')",
            "    assert(table.isfrozen(ctx.workspaceWindows) and not ctx.truncated.workspaceWindows)",
            "    assert(#ctx.workspaceWindows == 1 and ctx.workspaceWindows[1].id == '\(windowID)')",
            "    assert(ctx.windows == nil and ctx.monitors == nil)",
            "end, {fromWidgets = true, reads = {'workspaceWindows'}})"
        ]))
        let queue = try XCTUnwrap(fixture.script.callbackQueue)
        await queue.waitUntilParked()
        _ = WindowAdmissionTestSupport.track(captured, in: workspace, controller: controller)
        XCTAssertTrue(manager.setManagedFocus(captured, in: workspace))
        let before = omni_config_vm_entry_count()
        XCTAssertEqual(controller.enqueueWidgetFlexCommand(name), .accepted)
        _ = WindowAdmissionTestSupport.track(replacement, in: workspace, controller: controller)
        XCTAssertTrue(manager.setManagedFocus(replacement, in: workspace))
        await queue.waitUntilParked()
        assertConfigVMEntries(1, since: before)
        XCTAssertNil(fixture.script.diagnostic)
    }

    func testFailedPublicationKeepsTheExportAndSuccessfulPublicationRetiresQueuedWork() async throws {
        let fixture = try Fixture(test: self)
        defer { fixture.controller.stopConfigScript() }
        let first = "Inspect"
        let second = "Inspect replacement"
        let reason = "Replacement command ran"
        let initial = try await fixture.load(["omniwm.command('\(first)', function() end, {fromWidgets = true})"])
        let replacement = try await fixture.load([
            "omniwm.command('\(first)', function() end)",
            "omniwm.command('\(second)', function() error('\(reason)') end, {fromWidgets = true})"
        ])
        fixture.apply(initial)
        let old = try XCTUnwrap(fixture.script.callbackQueue)
        await old.waitUntilParked()
        let controller = fixture.controller
        let beforeFailure = omni_config_vm_entry_count()
        XCTAssertEqual(controller.enqueueWidgetFlexCommand(first), .accepted)
        fixture.apply(.init(versions: [:], result: .failure(.init(line: nil, message: "Malformed edit"))))
        XCTAssertTrue(fixture.script.callbackQueue === old)
        await old.waitUntilParked()
        assertConfigVMEntries(1, since: beforeFailure)

        let beforeSuccess = omni_config_vm_entry_count()
        let worker = try XCTUnwrap(old.worker)
        XCTAssertEqual(controller.enqueueWidgetFlexCommand(first), .accepted)
        fixture.apply(replacement)
        XCTAssertTrue(old.isRetired)
        XCTAssertEqual(controller.enqueueWidgetFlexCommand(first), .notExported)
        XCTAssertEqual(controller.enqueueWidgetFlexCommand(second), .accepted)
        let queue = try XCTUnwrap(fixture.script.callbackQueue)
        await worker.value
        await queue.waitUntilParked()
        assertConfigVMEntries(1, since: beforeSuccess)
        XCTAssertTrue(try XCTUnwrap(fixture.script.diagnostic).contains(reason))

        fixture.apply(.init(versions: [:], result: .success(nil)))
        XCTAssertEqual(controller.enqueueWidgetFlexCommand(second), .unavailable)
        XCTAssertNil(fixture.script.callbackQueue)
    }
}
