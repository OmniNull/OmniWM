// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class InputTapRecoveryTests: XCTestCase {
    private final class Tap {
        var attempts = 0
        var enablementChecks = 0
        var available = false
        var enabled = false

        var operations: HotkeyTapOperations {
            HotkeyTapOperations(
                create: { _, _, _ in
                    self.attempts += 1
                    return self.available ? CFMachPortCreate(kCFAllocatorDefault, nil, nil, nil) : nil
                },
                isEnabled: { _ in
                    self.enablementChecks += 1
                    return self.enabled
                },
                setEnabled: { _, enabled in self.enabled = enabled }
            )
        }
    }

    func testWindowSwitcherRecoversAfterTransientCreationFailure() async throws {
        let tap = Tap()
        let center = HotkeyCenter(tapOverride: tap.operations)
        center.tapRecovery.sleep = { _ in tap.available = true }
        center.configureWindowSwitcher(.init(enabled: true))
        center.start()
        defer { center.stop() }

        XCTAssertFalse(center.isWindowSwitcherAvailable)
        let task = try XCTUnwrap(center.tapRecovery.retryTask)
        await task.value
        XCTAssertTrue(center.isWindowSwitcherAvailable)
        XCTAssertTrue(tap.enabled)
        XCTAssertEqual(tap.enablementChecks, 1)
        XCTAssertFalse(center.tapRecovery.needsAttention)
        center.tapRecovery.retryNow()
        XCTAssertEqual(tap.attempts, 2)
    }

    func testRepeatedFailuresShareOneBoundedRetryScheduleAndAllowManualRecovery() async throws {
        let tap = Tap()
        let center = HotkeyCenter(tapOverride: tap.operations)
        let recovery = center.tapRecovery
        var delays: [Duration] = []
        var warnings: [Bool] = []
        recovery.sleep = { delays.append($0) }
        recovery.onChange = { [weak recovery] in warnings.append(recovery?.needsAttention == true) }
        center.configureWindowSwitcher(.init(enabled: true))
        center.start()
        defer { center.stop() }
        let task = try XCTUnwrap(recovery.retryTask)
        center.refreshCommandHotkeyRegistrations()
        XCTAssertFalse(recovery.needsAttention)
        await task.value

        XCTAssertEqual(delays, InputTapRecovery.backoff)
        XCTAssertEqual(tap.attempts, InputTapRecovery.backoff.count + 2)
        XCTAssertEqual(recovery.failureCount, tap.attempts)
        XCTAssertNotNil(recovery.lastFailure)
        XCTAssertNil(recovery.retryTask)
        XCTAssertEqual(warnings, [true])

        tap.available = true
        recovery.retryNow()
        XCTAssertTrue(center.isWindowSwitcherAvailable)
        XCTAssertEqual(warnings, [true, false])
        XCTAssertNil(recovery.lastFailure)
        XCTAssertEqual(recovery.failureCount, 0)
    }

    func testFailedManualRetryPublishesAllShortcutFailuresAfterRebuilding() async throws {
        let tap = Tap()
        let center = HotkeyCenter(tapOverride: tap.operations)
        let sided = try XCTUnwrap(KeySymbolMapper.fromHumanReadable("Left Option+B"))
        let leader = try XCTUnwrap(KeySymbolMapper.fromHumanReadable("Control+Option+Shift+P"))
        center.updateBindings([
            HotkeyBinding(id: "focus.left", command: .focus(.left), binding: sided),
            HotkeyBinding(id: "prefix", command: .keyboardMode(.beginPrefix), binding: leader),
            HotkeyBinding(
                id: "focus.right", command: .focus(.right), trigger: .unassigned,
                modeKey: KeySymbolMapper.fromHumanReadable("L")
            )
        ], systemHyperTrigger: .none)
        var snapshots: [[HotkeyCommand: HotkeyRegistrationFailureReason]] = []
        center.tapRecovery.sleep = { _ in }
        center.tapRecovery.onChange = { [weak center] in
            if let center { snapshots.append(center.registrationFailures) }
        }
        center.start()
        defer { center.stop() }
        let task = try XCTUnwrap(center.tapRecovery.retryTask)
        await task.value
        let expected: [HotkeyCommand: HotkeyRegistrationFailureReason] = [
            .focus(.left): .eventTapUnavailable, .keyboardMode(.beginPrefix): .eventTapUnavailable
        ]
        XCTAssertEqual(snapshots, [expected])
        center.tapRecovery.retryNow()
        XCTAssertEqual(center.registrationFailures, expected)
        XCTAssertEqual(snapshots, [expected, expected])
    }

    func testRecoveredTapRetainsFailedCapsLockRestoreForLaterCleanup() async throws {
        let tap = Tap()
        let escapeKey: UInt64 = 0x700000029
        let original = HIDKeyboardModifierMapping(source: CapsLockHyperMapping.capsLockSource, destination: escapeKey)
        var stored = CapsLockHyperMapping.propertyValue(for: [original])
        var acceptsWrites = true
        let remapper = CapsLockHyperRemapper(
            readUserKeyMapping: { stored },
            writeUserKeyMapping: { value in
                guard acceptsWrites else { return false }
                stored = value
                return true
            }
        )
        let center = HotkeyCenter(capsLockHyperRemapper: remapper, tapOverride: tap.operations)
        center.tapRecovery.sleep = { _ in tap.available = true }
        center.updateBindings([], systemHyperTrigger: .key(UInt32(kVK_CapsLock)))
        center.start()
        let task = try XCTUnwrap(center.tapRecovery.retryTask)
        await task.value
        XCTAssertEqual(CapsLockHyperMapping.mappings(fromPropertyValue: stored), [CapsLockHyperMapping.omniMapping])
        acceptsWrites = false
        center.stop()
        XCTAssertTrue(center.capsLockHyperRemapActive)
        acceptsWrites = true
        center.stop()
        XCTAssertFalse(center.capsLockHyperRemapActive)
        XCTAssertEqual(CapsLockHyperMapping.mappings(fromPropertyValue: stored), [original])
    }

    func testCapsLockTapPolicyUpdatesWithoutChangingTriggerOrRegistrations() {
        let tap = Tap()
        tap.available = true
        let original = HIDKeyboardModifierMapping(
            source: CapsLockHyperMapping.capsLockSource,
            destination: 0x700000029
        )
        var stored = CapsLockHyperMapping.propertyValue(for: [original])
        var writes = 0
        let remapper = CapsLockHyperRemapper(
            readUserKeyMapping: { stored },
            writeUserKeyMapping: { value in
                writes += 1
                stored = value
                return true
            }
        )
        let center = HotkeyCenter(capsLockHyperRemapper: remapper, tapOverride: tap.operations)
        let trigger = SystemHyperTrigger.key(UInt32(kVK_CapsLock))
        let key = CapsLockHyperMapping.f18KeyCode
        center.updateBindings([], systemHyperTrigger: trigger)
        center.start()
        defer { center.stop() }

        XCTAssertTrue(center.capsLockHyperRemapActive)
        XCTAssertEqual(CapsLockHyperMapping.mappings(fromPropertyValue: stored), [CapsLockHyperMapping.omniMapping])
        XCTAssertEqual(center.hyperTrigger.handleKeyDown(key, timestamp: 1.0), .suppress)
        XCTAssertEqual(center.hyperTrigger.handleKeyUp(key, timestamp: 1.1), .toggleCapsLock)

        center.updateBindings(
            [], systemHyperTrigger: trigger, capsLockTapEnabled: false, preservingRegistrations: true
        )
        XCTAssertEqual(center.hyperTrigger.handleKeyDown(key, timestamp: 2.0), .suppress)
        XCTAssertTrue(center.hyperTrigger.isActive)
        XCTAssertEqual(center.hyperTrigger.handleKeyUp(key, timestamp: 2.1), .suppress)
        XCTAssertFalse(center.hyperTrigger.isActive)

        XCTAssertEqual(center.hyperTrigger.handleKeyDown(key, timestamp: 3.0), .suppress)
        XCTAssertEqual(center.hyperTrigger.handleKeyDown(UInt32(kVK_ANSI_A), timestamp: 3.01), .inject)
        XCTAssertEqual(center.hyperTrigger.handleKeyUp(UInt32(kVK_ANSI_A), timestamp: 3.02), .inject)
        XCTAssertEqual(center.hyperTrigger.handleKeyUp(key, timestamp: 3.03), .suppress)
        XCTAssertEqual(writes, 1)
        center.stop()
        XCTAssertFalse(center.capsLockHyperRemapActive)
        XCTAssertEqual(CapsLockHyperMapping.mappings(fromPropertyValue: stored), [original])
        XCTAssertEqual(writes, 2)
    }

    func testFailedTapCreationNeverWritesCapsLockMappings() async throws {
        let tap = Tap()
        var writes = 0
        let remapper = CapsLockHyperRemapper(
            readUserKeyMapping: { nil },
            writeUserKeyMapping: { _ in
                writes += 1
                return true
            }
        )
        let center = HotkeyCenter(capsLockHyperRemapper: remapper, tapOverride: tap.operations)
        center.tapRecovery.sleep = { _ in }
        center.updateBindings([], systemHyperTrigger: .key(UInt32(kVK_CapsLock)))
        center.start()
        let task = try XCTUnwrap(center.tapRecovery.retryTask)
        await task.value
        XCTAssertEqual(tap.attempts, InputTapRecovery.backoff.count + 1)
        XCTAssertEqual(writes, 0)
        XCTAssertFalse(center.capsLockHyperRemapActive)
        tap.available = true
        center.tapRecovery.retryNow()
        XCTAssertTrue(center.capsLockHyperRemapActive)
        XCTAssertEqual(writes, 1)
        center.stop()
        XCTAssertEqual(writes, 2)
    }
}

extension InputTapRecoveryTests {
    func testUnlockAfterExhaustionRechecksOnceWithoutRenewingCreationAttempts() async throws {
        let recovery = InputTapRecovery()
        var attempts = 0
        var checks = 0
        var state = InputTapRecovery.Availability.ready
        recovery.sessionAvailability = { state }
        recovery.sleep = { _ in }
        recovery.failed { attempts += 1 }
        let initial = try XCTUnwrap(recovery.retryTask)
        await initial.value
        XCTAssertEqual(attempts, InputTapRecovery.backoff.count)
        XCTAssertTrue(recovery.needsAttention)

        state = .transitioning
        recovery.sleep = { _ in
            checks += 1
            if checks == 2 { state = .ready }
        }
        recovery.retryNow()
        recovery.retryNow()
        XCTAssertEqual(attempts, InputTapRecovery.backoff.count)
        XCTAssertTrue(recovery.needsAttention)
        await recovery.retryTask?.value
        XCTAssertEqual(checks, 2)
        XCTAssertEqual(attempts, InputTapRecovery.backoff.count + 1)
        XCTAssertTrue(recovery.needsAttention)
        XCTAssertNil(recovery.retryTask)

        state = .transitioning
        recovery.retryNow()
        let pending = try XCTUnwrap(recovery.retryTask)
        state = .ready
        recovery.retryNow()
        await pending.value
        XCTAssertEqual(attempts, InputTapRecovery.backoff.count + 2)
        XCTAssertNil(recovery.retryTask)
    }

    func testLiveLockRechecksWithoutAnotherUnlockNotification() async throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "InputTapTransition")
        controller.hasStartedServices = true
        defer { controller.hasStartedServices = false }
        for recorded in [false, true] {
            let recovery = controller.hotkeys.tapRecovery
            var locked = true
            var attempts = 0
            var waits = 0
            controller.isLockScreenActive = recorded
            controller.lockScreenObserver.screenLockedProvider = { locked }
            recovery.sleep = { _ in
                waits += 1
                if waits == 2 { locked = false }
            }
            recovery.failed { [weak recovery] in
                XCTAssertFalse(locked)
                attempts += 1
                recovery?.clear()
            }
            let task = try XCTUnwrap(recovery.retryTask)
            await task.value
            if recorded {
                XCTAssertEqual(attempts, 0)
                controller.isLockScreenActive = false
                controller.retryInputTaps()
                await recovery.retryTask?.value
            }
            XCTAssertEqual(attempts, 1)
            XCTAssertNil(recovery.lastFailure)
            recovery.clear()
        }
    }

    func testPersistentLockDisagreementStopsRecheckingAndOffersRetry() async throws {
        let recovery = InputTapRecovery()
        var waits = 0
        var changes = 0
        recovery.sleep = { _ in waits += 1 }
        recovery.onChange = { changes += 1 }
        recovery.sessionAvailability = { .transitioning }
        recovery.failed { [weak recovery] in recovery?.clear() }
        let task = try XCTUnwrap(recovery.retryTask)
        await task.value
        XCTAssertEqual(waits, InputTapRecovery.backoff.count)
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(recovery.needsAttention)
        XCTAssertEqual(recovery.failureCount, 1)
        recovery.sessionAvailability = { .ready }
        recovery.retryNow()
        XCTAssertFalse(recovery.needsAttention)
    }

    func testLockedSessionDefersBothRetriesUntilUnlock() async throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "InputTapLock")
        controller.hasStartedServices = true
        defer { controller.hasStartedServices = false }
        for recovery in [controller.hotkeys.tapRecovery, controller.mouseEventHandler.tapRecovery] {
            var attempts = 0
            var waits = 0
            recovery.sleep = { [weak controller] _ in
                waits += 1
                if waits == 2 { controller?.isLockScreenActive = true }
            }
            recovery.failed { [weak recovery] in
                attempts += 1
                if attempts == 2 { recovery?.clear() }
            }
            let pending = try XCTUnwrap(recovery.retryTask)
            controller.lockScreenObserver.screenLockedProvider = { true }
            XCTAssertFalse(controller.isLockScreenActive)
            await pending.value
            controller.retryInputTaps()
            XCTAssertEqual(attempts, 0)
            XCTAssertFalse(recovery.needsAttention)
            XCTAssertNil(controller.inputTapIssue)
            XCTAssertTrue(controller.isLockScreenActive)
            controller.lockScreenObserver.screenLockedProvider = { false }
            controller.retryInputTaps()
            XCTAssertEqual(attempts, 0)
            controller.isLockScreenActive = false
            controller.retryInputTaps()
            XCTAssertEqual(attempts, 1)
            await recovery.retryTask?.value
            XCTAssertEqual(attempts, 2)
            XCTAssertNil(recovery.lastFailure)
        }
    }

    func testExternalSwitcherDefersRetriesUntilItsLastKeyUp() async throws {
        let tap = Tap()
        let center = HotkeyCenter(tapOverride: tap.operations)
        center.tapRecovery.sleep = { _ in }
        center.configureWindowSwitcher(.init(enabled: true))
        center.start()
        defer { center.stop() }
        let pending = try XCTUnwrap(center.tapRecovery.retryTask)
        let generation = try XCTUnwrap(center.beginExternalWindowSwitcherSession(holding: .maskAlternate) {
            _, _, _, _, _, _ in CFMachPortCreate(kCFAllocatorDefault, nil, nil, nil)
        })
        await pending.value
        XCTAssertFalse(center.tapRecovery.needsAttention)
        XCTAssertEqual(tap.attempts, 1)
        let press = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_W), keyDown: true))
        press.flags = .maskAlternate
        XCTAssertTrue(center.handleWindowSwitcherEvent(type: .keyDown, event: press, source: .external))
        center.cancelWindowSwitcherSession(generation: generation)
        center.tapRecovery.retryNow()
        XCTAssertEqual(tap.attempts, 1)
        XCTAssertNotNil(center.externalWindowSwitcherTap)
        XCTAssertTrue(center.handleWindowSwitcherEvent(type: .keyUp, event: press, source: .external))
        center.releaseExternalWindowSwitcherTapIfIdle()
        XCTAssertNil(center.externalWindowSwitcherTap)
        await center.tapRecovery.retryTask?.value
        XCTAssertEqual(tap.attempts, InputTapRecovery.backoff.count + 1)
        XCTAssertTrue(center.tapRecovery.needsAttention)
        tap.available = true
        center.tapRecovery.retryNow()
        XCTAssertTrue(center.isWindowSwitcherAvailable)
    }

    func testPendingRetryCannotReinstallAnUnneededTap() async throws {
        for stop in [false, true] {
            let tap = Tap()
            let center = HotkeyCenter(tapOverride: tap.operations)
            var changes = 0
            center.tapRecovery.onChange = { changes += 1 }
            center.tapRecovery.sleep = { _ in }
            center.updateBindings([], systemHyperTrigger: .none)
            center.configureWindowSwitcher(.init(enabled: true))
            center.start()
            defer { center.stop() }
            let task = try XCTUnwrap(center.tapRecovery.retryTask)
            tap.available = true
            if stop {
                center.stop()
            } else {
                center.configureWindowSwitcher(.init(enabled: false))
            }
            await task.value
            center.tapRecovery.retryNow()
            XCTAssertEqual(tap.attempts, 1)
            XCTAssertEqual(changes, 1)
            XCTAssertNil(center.hyperTriggerTap)
            XCTAssertFalse(center.tapRecovery.needsAttention)
        }
    }

    func testLastAttemptSuccessPublishesRecoveryOnlyOnce() async throws {
        let recovery = InputTapRecovery()
        var attempts = 0
        var updates = 0
        recovery.sleep = { _ in }
        recovery.onChange = { updates += 1 }
        recovery.failed { [weak recovery] in
            attempts += 1
            if attempts == InputTapRecovery.backoff.count { recovery?.clear() }
        }
        let task = try XCTUnwrap(recovery.retryTask)
        await task.value
        XCTAssertEqual(updates, 1)
        XCTAssertFalse(recovery.needsAttention)
    }

    func testPersistentMouseFailureSurfacesOnceAndClearsAfterManualRetry() async throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "InputTapRecovery")
        controller.lockScreenObserver.screenLockedProvider = { false }
        let recovery = controller.mouseEventHandler.tapRecovery
        controller.hasStartedServices = true
        defer {
            controller.hasStartedServices = false
            recovery.clear()
        }
        var ready = false
        var attempts = 0
        let key = NSApp?.keyWindow
        recovery.sleep = { _ in }
        recovery.failed { [weak recovery] in
            attempts += 1
            if ready { recovery?.clear() }
        }
        XCTAssertNil(controller.inputTapIssue)
        let retry = try XCTUnwrap(recovery.retryTask)
        await retry.value

        let issue = try XCTUnwrap(controller.inputTapIssue)
        XCTAssertTrue(controller.diagnosticsIssues.contains(issue))
        XCTAssertTrue(issue.message.contains("mouse input"))
        let panel = try XCTUnwrap(controller.inputTapNotice.panel)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertTrue(key === NSApp?.keyWindow)
        XCTAssertFalse(controller.ownedWindowRegistry.isCaptureEligible(windowNumber: panel.windowNumber))
        panel.orderOut(nil)
        recovery.failed {}
        XCTAssertFalse(panel.isVisible)
        ready = true
        controller.retryInputTaps()
        XCTAssertEqual(attempts, InputTapRecovery.backoff.count + 1)
        XCTAssertNil(controller.inputTapNotice.panel)
        XCTAssertNil(controller.inputTapIssue)
        XCTAssertFalse(controller.diagnosticsIssues.contains { $0.id == issue.id })
    }

    func testMouseCleanupCancelsPendingRetry() async throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "InputTapCleanup")
        let mouse = controller.mouseEventHandler
        mouse.tapRecovery.sleep = { _ in }
        mouse.tapRecovery.failed { XCTFail("Retried after cleanup") }
        let task = try XCTUnwrap(mouse.tapRecovery.retryTask)
        mouse.cleanup()
        await task.value
        mouse.tapRecovery.retryNow()
        XCTAssertNil(mouse.tapRecovery.lastFailure)
    }

    func testOnlyMissingPermissionsLinkToSystemSettings() {
        for permission: LaunchPermissionKind? in [nil, .accessibility, .inputMonitoring] {
            let failure = InputTapFailure(
                keyboardFailures: 3,
                mouseFailures: 1,
                lastFailure: .now,
                missingPermission: permission
            )
            let issue = DiagnosticsIssue(kind: .inputTapUnavailable(failure))
            XCTAssertTrue(issue.localizedMessage.contains("keyboard or mouse"))
            XCTAssertEqual(issue.systemSettingsURLString, permission?.settingsURL?.absoluteString)
            XCTAssertEqual(issue.remediation.contains("Permissions appear enabled"), permission == nil)
        }
    }
}

extension InputTapRecoveryTests {
    func testRetiredTaskCannotConsumeReplacementAttempts() async throws {
        let recovery = InputTapRecovery()
        var replacementStarted = false
        var cancelled: [Bool] = []
        var delays: [Duration] = []
        recovery.sleep = { [weak recovery] _ in
            guard let recovery, !replacementStarted else { return }
            replacementStarted = true
            recovery.clear()
            recovery.sleep = { delays.append($0) }
            recovery.failed { cancelled.append(Task.isCancelled) }
        }
        recovery.failed { XCTFail("Retired callback ran") }
        let first = try XCTUnwrap(recovery.retryTask)
        await first.value
        await recovery.retryTask?.value
        XCTAssertEqual(cancelled, Array(repeating: false, count: InputTapRecovery.backoff.count))
        XCTAssertEqual(delays, InputTapRecovery.backoff)
    }

    func testLocalSwitcherSessionEndsBeforeFailedReinstallationRetries() async throws {
        let tap = Tap()
        tap.available = true
        let center = HotkeyCenter(tapOverride: tap.operations)
        center.configureWindowSwitcher(.init(enabled: true))
        center.tapRecovery.sleep = { _ in tap.available = true }
        center.start()
        defer { center.stop() }
        let key = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Tab), keyDown: true))
        key.flags = .maskCommand
        XCTAssertNil(center.handleHyperTriggerEvent(type: .keyDown, event: key))
        XCTAssertEqual(center.windowSwitcherInput.activeSource, .shortcut)
        tap.available = false
        center.refreshCommandHotkeyRegistrations()
        XCTAssertNil(center.windowSwitcherInput.activeSource)
        XCTAssertNil(center.externalWindowSwitcherTap)
        XCTAssertFalse(center.isWindowSwitcherAvailable)
        let pending = try XCTUnwrap(center.tapRecovery.retryTask)
        await pending.value
        XCTAssertEqual(tap.attempts, 3)
        XCTAssertTrue(center.isWindowSwitcherAvailable)
    }
}
