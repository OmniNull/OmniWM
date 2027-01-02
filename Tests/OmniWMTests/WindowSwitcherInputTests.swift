// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import CoreGraphics
@testable import OmniWM
import XCTest

final class WindowSwitcherInputTests: XCTestCase {
    @MainActor
    func testTapResetCancelsOnlyTheActiveSwitcherGeneration() {
        let center = HotkeyCenter()
        var actions: [WindowSwitcherAction] = []
        var generations: [UInt64] = []
        center.onWindowSwitcherAction = { action, generation in
            actions.append(action)
            generations.append(generation)
        }

        center.resetTransientInputState()
        XCTAssertTrue(actions.isEmpty)

        center.windowSwitcherInput.beginExternalSession(holding: .maskCommand)
        let activeGeneration = center.windowSwitcherInput.generation
        center.resetTransientInputState()
        center.resetTransientInputState()

        XCTAssertFalse(center.windowSwitcherInput.isActive)
        XCTAssertEqual(actions, [.cancel])
        XCTAssertEqual(generations, [activeGeneration])
    }

    @MainActor
    private func shortcutCenter() -> HotkeyCenter {
        var enabled = false
        let center = HotkeyCenter(tapOverride: HotkeyTapOperations(
            create: { _, _, _ in CFMachPortCreate(kCFAllocatorDefault, nil, nil, nil) },
            isEnabled: { _ in enabled },
            setEnabled: { _, value in enabled = value }
        ))
        center.carbonRegistrations.syntheticRegistrationCounts = .init()
        center.windowSwitcherEnabled = true
        return center
    }

    @MainActor
    func testConsumedSwitcherKeyCancelsTheCapsLockTapButKeepsHyperHeld() throws {
        let center = shortcutCenter()
        center.start()
        defer { center.stop() }
        center.hyperTrigger.configure(trigger: .key(UInt32(kVK_CapsLock)), capsLockRemapped: true)
        let caps = CapsLockHyperMapping.f18KeyCode
        XCTAssertEqual(center.hyperTrigger.handleKeyDown(caps, timestamp: 1), .suppress)

        let tab = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Tab), keyDown: true))
        tab.flags = .maskCommand
        XCTAssertNil(center.handleHyperTriggerEvent(type: .keyDown, event: tab))
        XCTAssertTrue(center.windowSwitcherInput.isActive)
        XCTAssertTrue(center.hyperTrigger.isActive)
        var pendingTap = center.hyperTrigger
        XCTAssertEqual(pendingTap.handleKeyUp(caps, timestamp: 1.1), .suppress)

        let release = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(caps), keyDown: false))
        XCTAssertNil(center.handleHyperTriggerEvent(type: .keyUp, event: release))
        XCTAssertFalse(center.hyperTrigger.isActive)

        XCTAssertEqual(center.hyperTrigger.handleKeyDown(caps, timestamp: 2), .suppress)
        XCTAssertEqual(center.hyperTrigger.handleKeyUp(caps, timestamp: 2.1), .toggleCapsLock)
    }

    @MainActor
    func testCapsLockPressedInTheOpenSwitcherBelongsToTheSwitcher() throws {
        let center = shortcutCenter()
        center.start()
        defer { center.stop() }
        center.hyperTrigger.configure(trigger: .key(UInt32(kVK_CapsLock)), capsLockRemapped: true)
        func send(_ type: CGEventType, _ key: UInt32) throws -> Unmanaged<CGEvent>? {
            let event = try XCTUnwrap(
                CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: type == .keyDown)
            )
            event.flags = .maskCommand
            return center.handleHyperTriggerEvent(type: type, event: event)
        }
        XCTAssertNil(try send(.keyDown, UInt32(kVK_Tab)))
        XCTAssertTrue(center.windowSwitcherInput.isActive)

        let caps = CapsLockHyperMapping.f18KeyCode
        for type in [CGEventType.keyDown, .keyDown, .keyUp] {
            XCTAssertNil(try send(type, caps))
            XCTAssertFalse(center.hyperTrigger.isActive)
        }
        XCTAssertTrue(center.windowSwitcherInput.isActive)
    }

    @MainActor
    func testRegisteredOptionShiftTabYieldsBeforeTheSwitcherOpens() throws {
        let center = shortcutCenter()
        let command = HotkeyCommand.focus(.left)
        let binding = KeyBinding(keyCode: UInt32(kVK_Tab), modifiers: UInt32(optionKey | shiftKey))
        center.updateBindings(
            [HotkeyBinding(id: "focus.left", command: command, binding: binding)],
            systemHyperTrigger: .none
        )
        center.start()
        defer { center.stop() }

        let reverse = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Tab), keyDown: true))
        reverse.flags = [.maskAlternate, .maskShift]
        XCTAssertTrue(center.carbonRegistrations.registeredCommands.contains(command))
        XCTAssertNotNil(center.handleHyperTriggerEvent(type: .keyDown, event: reverse))
        XCTAssertNotNil(center.handleHyperTriggerEvent(type: .keyUp, event: reverse))
        XCTAssertFalse(center.windowSwitcherInput.isActive)

        let forward = try XCTUnwrap(reverse.copy())
        forward.flags = .maskAlternate
        var actions: [WindowSwitcherAction] = []
        center.onWindowSwitcherAction = { action, _ in actions.append(action) }
        XCTAssertNil(center.handleHyperTriggerEvent(type: .keyDown, event: forward))
        XCTAssertNil(center.handleHyperTriggerEvent(type: .keyUp, event: forward))
        XCTAssertNil(center.handleHyperTriggerEvent(type: .keyDown, event: reverse))
        XCTAssertEqual(actions, [.begin(reverse: false, scope: .allWorkspaces), .cycle(reverse: true)])
    }

    @MainActor
    func testSidedShiftTabBindingOnlyYieldsForTheMatchingSide() throws {
        let center = shortcutCenter()
        let binding = try XCTUnwrap(KeySymbolMapper.fromHumanReadable("Left Option+Shift+Tab"))
        let command = HotkeyCommand.focus(.left)
        center.updateBindings(
            [HotkeyBinding(id: "focus.left", command: command, binding: binding)],
            systemHyperTrigger: .none
        )
        var commands: [HotkeyCommand] = []
        center.onCommand = { commands.append($0.command) }
        center.start()
        defer { center.stop() }

        let reverse = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Tab), keyDown: true))
        let option = try XCTUnwrap(ModifierFlagMask.all.first { $0.carbon == UInt32(optionKey) })
        let modifiers: CGEventFlags = [.maskAlternate, .maskShift]
        reverse.flags = CGEventFlags(rawValue: modifiers.rawValue | option.left)
        XCTAssertFalse(center.handleWindowSwitcherEvent(type: .keyDown, event: reverse, source: .shortcut))
        XCTAssertNil(center.handleHyperTriggerEvent(type: .keyDown, event: reverse))
        let repeated = try XCTUnwrap(reverse.copy())
        repeated.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        XCTAssertNil(center.handleHyperTriggerEvent(type: .keyDown, event: repeated))
        XCTAssertNil(center.handleHyperTriggerEvent(type: .keyUp, event: reverse))
        XCTAssertEqual(commands, [command])
        XCTAssertFalse(center.windowSwitcherInput.isActive)

        reverse.flags = CGEventFlags(rawValue: modifiers.rawValue | option.right)
        XCTAssertTrue(center.handleWindowSwitcherEvent(type: .keyDown, event: reverse, source: .shortcut))
        XCTAssertTrue(center.windowSwitcherInput.isActive)
    }

    func testCancellationSuppressesHeldTabAndAllowsNextPress() {
        var input = WindowSwitcherInput()
        XCTAssertEqual(key(&input, kVK_Tab).action, .begin(reverse: false, scope: .activeWorkspace))
        input.cancel(generation: input.generation)
        XCTAssertNil(key(&input, kVK_Tab, isRepeat: true).action)
        XCTAssertTrue(key(&input, kVK_Tab, type: .keyUp).consumed)
        XCTAssertNil(key(&input, kVK_Command, type: .flagsChanged, flags: []).action)
        XCTAssertEqual(key(&input, kVK_Tab).action, .begin(reverse: false, scope: .activeWorkspace))
    }

    func testCloseDoesNotRepeatOrLeakAndKeepsSwitcherOpen() {
        var input = WindowSwitcherInput()
        _ = key(&input, kVK_Tab)
        XCTAssertEqual(key(&input, kVK_ANSI_W).action, .close)
        XCTAssertNil(key(&input, kVK_ANSI_W, isRepeat: true).action)
        XCTAssertTrue(input.isActive)
        XCTAssertTrue(key(&input, kVK_ANSI_W, type: .keyUp).consumed)
        XCTAssertEqual(key(&input, kVK_DownArrow).action, .moveRow(reverse: false))
        XCTAssertEqual(key(&input, kVK_UpArrow).action, .moveRow(reverse: true))
    }

    func testHoldCycleAndReleaseCommitsOnceWithoutLeakingTabKeyUp() {
        var input = WindowSwitcherInput()
        XCTAssertEqual(key(&input, kVK_Tab).action, .begin(reverse: false, scope: .activeWorkspace))
        XCTAssertTrue(key(&input, kVK_Tab, type: .keyUp).consumed)
        XCTAssertEqual(key(&input, kVK_Tab).action, .cycle(reverse: false))
        XCTAssertEqual(key(&input, kVK_Command, type: .flagsChanged, flags: []).action, .commit)
        XCTAssertTrue(key(&input, kVK_Tab, type: .keyUp, flags: []).consumed)
        XCTAssertNil(key(&input, kVK_Command, type: .flagsChanged, flags: []).action)
        XCTAssertFalse(input.isActive)
    }

    func testShiftReversesAndReleasingShiftDoesNotCommit() {
        var input = WindowSwitcherInput()
        XCTAssertEqual(
            key(&input, kVK_Tab, flags: [.maskCommand, .maskShift]).action,
            .begin(reverse: true, scope: .activeWorkspace)
        )
        XCTAssertNil(key(&input, kVK_Shift, type: .flagsChanged).action)
        XCTAssertTrue(input.isActive)
        XCTAssertEqual(key(&input, kVK_Tab, flags: [.maskCommand, .maskShift]).action, .cycle(reverse: true))
    }

    func testEscapeCancelsAndCommandReleaseDoesNotSelect() {
        var input = WindowSwitcherInput()
        _ = key(&input, kVK_Tab)
        XCTAssertEqual(key(&input, kVK_Escape).action, .cancel)
        XCTAssertNil(key(&input, kVK_Command, type: .flagsChanged, flags: []).action)
        XCTAssertTrue(key(&input, kVK_Escape, type: .keyUp).consumed)
    }

    func testScopeShortcutNeverLeaksCommandSAndDoesNotRepeat() {
        var input = WindowSwitcherInput()
        _ = key(&input, kVK_Tab)
        XCTAssertEqual(key(&input, kVK_ANSI_S).action, .cycleScope)
        let repeated = key(&input, kVK_ANSI_S, isRepeat: true)
        XCTAssertTrue(repeated.consumed)
        XCTAssertNil(repeated.action)
        XCTAssertTrue(key(&input, kVK_ANSI_S, type: .keyUp).consumed)
    }

    func testOtherApplicationShortcutsAreSuppressedOnlyDuringSession() {
        var input = WindowSwitcherInput()
        XCTAssertFalse(key(&input, kVK_ANSI_Q).consumed)
        _ = key(&input, kVK_Tab)
        XCTAssertTrue(key(&input, kVK_ANSI_Q).consumed)
        input.cancel(generation: input.generation)
        XCTAssertTrue(key(&input, kVK_ANSI_Q, type: .keyUp).consumed)
        XCTAssertFalse(key(&input, kVK_ANSI_Q).consumed)
    }

    func testDisabledAndDifferentModifiersPassThrough() {
        var input = WindowSwitcherInput()
        XCTAssertFalse(key(&input, kVK_Tab, canBegin: false).consumed)
        XCTAssertFalse(key(&input, kVK_Tab, flags: []).consumed)
        XCTAssertFalse(key(&input, kVK_Tab, flags: [.maskCommand, .maskAlternate]).consumed)
        XCTAssertFalse(key(&input, kVK_Tab, flags: [.maskCommand, .maskControl]).consumed)
        XCTAssertFalse(key(&input, kVK_Tab, isRepeat: true).consumed)
    }

    func testDelayedDismissCannotCancelNewKeyboardSession() {
        var input = WindowSwitcherInput()
        _ = key(&input, kVK_Tab)
        let previousGeneration = input.generation
        _ = key(&input, kVK_Tab, type: .keyUp)
        _ = key(&input, kVK_Command, type: .flagsChanged, flags: [])
        _ = key(&input, kVK_Tab)
        input.cancel(generation: previousGeneration)
        XCTAssertTrue(input.isActive)
        XCTAssertEqual(key(&input, kVK_Command, type: .flagsChanged, flags: []).action, .commit)
    }

    func testResetAfterTapInterruptionAllowsNewSession() {
        var input = WindowSwitcherInput()
        _ = key(&input, kVK_Tab)
        input.reset()
        XCTAssertNil(key(&input, kVK_Command, type: .flagsChanged, flags: []).action)
        XCTAssertEqual(key(&input, kVK_Tab).action, .begin(reverse: false, scope: .activeWorkspace))
    }

    func testOptionTabOpensAllWorkspacesAndWaitsForOptionRelease() {
        var input = WindowSwitcherInput()
        XCTAssertEqual(
            key(&input, kVK_Tab, flags: [.maskAlternate, .maskShift]).action,
            .begin(reverse: true, scope: .allWorkspaces)
        )
        XCTAssertNil(key(&input, kVK_Shift, type: .flagsChanged, flags: [.maskAlternate]).action)
        XCTAssertNil(key(&input, kVK_Command, type: .flagsChanged, flags: [.maskAlternate, .maskCommand]).action)
        XCTAssertNil(key(&input, kVK_Command, type: .flagsChanged, flags: [.maskAlternate]).action)
        XCTAssertEqual(key(&input, kVK_Tab, flags: [.maskAlternate]).action, .cycle(reverse: false))
        XCTAssertEqual(key(&input, kVK_Option, type: .flagsChanged, flags: []).action, .commit)
        XCTAssertTrue(key(&input, kVK_Tab, type: .keyUp, flags: []).consumed)
    }

    func testSingleShortcutCanUseRememberedScopeAndLeaveOptionTabAlone() {
        var input = WindowSwitcherInput()
        input.shortcuts = WindowSwitcherShortcuts(commandTab: .remembered, optionTab: .disabled)
        XCTAssertFalse(key(&input, kVK_Tab, flags: [.maskAlternate]).consumed)
        XCTAssertEqual(key(&input, kVK_Tab).action, .begin(reverse: false))
        XCTAssertEqual(key(&input, kVK_ANSI_S).action, .cycleScope)
        XCTAssertEqual(key(&input, kVK_Command, type: .flagsChanged, flags: []).action, .commit)
    }

    func testScopeToggleDoesNotChangeFixedShortcutAssignment() {
        var input = WindowSwitcherInput()
        _ = key(&input, kVK_Tab)
        _ = key(&input, kVK_Tab, type: .keyUp)
        XCTAssertEqual(key(&input, kVK_ANSI_S).action, .cycleScope)
        _ = key(&input, kVK_Command, type: .flagsChanged, flags: [])
        XCTAssertEqual(key(&input, kVK_Tab).action, .begin(reverse: false, scope: .activeWorkspace))
    }

    func testOptionOnlyConfigurationLeavesCommandTabToMacOS() {
        var input = WindowSwitcherInput()
        input.shortcuts = WindowSwitcherShortcuts(commandTab: .disabled, optionTab: .activeWorkspace)
        XCTAssertFalse(key(&input, kVK_Tab).consumed)
        XCTAssertEqual(
            key(&input, kVK_Tab, flags: [.maskAlternate]).action,
            .begin(reverse: false, scope: .activeWorkspace)
        )
        XCTAssertEqual(key(&input, kVK_Escape, flags: [.maskAlternate]).action, .cancel)
        XCTAssertNil(key(&input, kVK_Option, type: .flagsChanged, flags: []).action)
    }

    func testShortcutAssignedToVisibleWorkspacesOpensThatScope() {
        var input = WindowSwitcherInput()
        input.shortcuts = WindowSwitcherShortcuts(commandTab: .visibleWorkspaces, optionTab: .allWorkspaces)
        XCTAssertEqual(key(&input, kVK_Tab).action, .begin(reverse: false, scope: .visibleWorkspaces))
    }

    func testBothShortcutsCanBeDisabled() {
        var input = WindowSwitcherInput()
        input.shortcuts = WindowSwitcherShortcuts(commandTab: .disabled, optionTab: .disabled)
        XCTAssertFalse(input.shortcuts.isEnabled)
        XCTAssertFalse(key(&input, kVK_Tab).consumed)
        XCTAssertFalse(key(&input, kVK_Tab, flags: [.maskAlternate]).consumed)
    }

    func testExternalSessionCommitsWhenAnyHeldModifierIsReleasedButNotShift() {
        var input = WindowSwitcherInput()
        let hyper: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        input.beginExternalSession(holding: hyper)
        XCTAssertTrue(input.isActive)
        let withoutShift: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl]
        XCTAssertNil(key(&input, kVK_Shift, type: .flagsChanged, flags: withoutShift, source: .external).action)
        XCTAssertEqual(
            key(&input, kVK_Control, type: .flagsChanged, flags: [.maskCommand, .maskAlternate], source: .external)
                .action,
            .commit
        )
        XCTAssertFalse(input.isActive)
    }

    func testExternalSessionPassesUnknownKeysToTheHotkeyManager() {
        var input = WindowSwitcherInput()
        input.beginExternalSession(holding: [.maskControl])
        let trigger = key(&input, kVK_ANSI_J, flags: [.maskControl], source: .external)
        XCTAssertFalse(trigger.consumed)
        XCTAssertNil(trigger.action)
        XCTAssertFalse(key(&input, kVK_ANSI_J, type: .keyUp, flags: [.maskControl], source: .external).consumed)
        XCTAssertEqual(key(&input, kVK_Tab, flags: [.maskControl], source: .external).action, .cycle(reverse: false))
        XCTAssertEqual(key(&input, kVK_ANSI_S, flags: [.maskControl], source: .external).action, .cycleScope)
        XCTAssertEqual(key(&input, kVK_Escape, flags: [.maskControl], source: .external).action, .cancel)
        XCTAssertTrue(key(&input, kVK_Escape, type: .keyUp, flags: [.maskControl], source: .external).consumed)
    }

    func testKeyboardSessionAfterExternalSessionSwallowsUnknownKeysAgain() {
        var input = WindowSwitcherInput()
        input.beginExternalSession(holding: [.maskAlternate])
        _ = key(&input, kVK_Option, type: .flagsChanged, flags: [], source: .external)
        _ = key(&input, kVK_Tab)
        XCTAssertTrue(key(&input, kVK_ANSI_Q).consumed)
        XCTAssertNil(key(&input, kVK_Option, type: .flagsChanged, flags: [.maskCommand]).action)
        XCTAssertEqual(key(&input, kVK_Command, type: .flagsChanged, flags: []).action, .commit)
    }

    func testSessionKeepsTheKeyboardUntilConsumedKeysAreReleased() {
        var input = WindowSwitcherInput()
        input.beginExternalSession(holding: [.maskControl])
        XCTAssertEqual(key(&input, kVK_Return, flags: [.maskControl], source: .external).action, .commit)
        XCTAssertFalse(input.isActive)
        XCTAssertTrue(input.holdsKeyboard(for: .external))
        XCTAssertFalse(key(&input, kVK_Return, type: .keyUp, flags: [.maskControl]).consumed)
        XCTAssertTrue(key(&input, kVK_Return, type: .keyUp, flags: [.maskControl], source: .external).consumed)
        XCTAssertFalse(input.holdsKeyboard(for: .external))
        XCTAssertFalse(key(&input, kVK_Return, flags: [], source: .external).consumed)
    }

    private func key(
        _ input: inout WindowSwitcherInput,
        _ keyCode: Int,
        type: CGEventType = .keyDown,
        flags: CGEventFlags = [.maskCommand],
        isRepeat: Bool = false,
        canBegin: Bool = true,
        source: WindowSwitcherInput.Source = .shortcut
    ) -> WindowSwitcherInput.Decision {
        input.handle(type: type, keyCode: keyCode, flags: flags, isRepeat: isRepeat, canBegin: canBegin, source: source)
    }
}
