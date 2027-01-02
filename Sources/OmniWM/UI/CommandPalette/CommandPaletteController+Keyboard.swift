// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon

@MainActor
extension CommandPaletteController {
    static let processNotification: UInt = 21
    static let keyboardLoss: Int16 = 0x4000
    static let localEvents: NSEvent.EventTypeMask = [
        .keyDown, .flagsChanged, NSEvent.EventTypeMask(rawValue: 1 << UInt64(processNotification))
    ]

    func consumesLocalEvent(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyDown:
            return handlesLocalKey(event) && handleKeyDown(event)
        case .flagsChanged:
            syncLauncherPaths(event.modifierFlags)
            return false
        default:
            return event.type.rawValue == Self.processNotification && event.subtype.rawValue == Self.keyboardLoss
                && event.timestamp < keyboardTakenAt
        }
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard sessionModesEnabled else { return true }
        let modifiers = event.modifierFlags.intersection([.shift, .command, .control, .option])
        var action = shortcuts.paletteAction(
            keyCode: event.keyCode, modifiers: modifiers, mode: isUnifiedSearch ? nil : selectedMode
        )
        if case .topHit? = action, unifiedQuery.isEmpty {
            action = shortcuts.paletteAction(keyCode: event.keyCode, modifiers: modifiers, mode: selectedMode)
        }
        if action != nil || Self.isEditingKey(event.keyCode),
           let inputClient = presentation.panel?.firstResponder as? NSTextInputClient,
           inputClient.hasMarkedText()
        {
            return false
        }
        if event.isARepeat,
           action == .applicationActions || (modifiers.isEmpty && event.keyCode == UInt16(kVK_Escape))
        {
            return true
        }
        if applicationActions != nil {
            return handleApplicationActionKey(event, action: action, modifiers: modifiers)
        }
        if event.isARepeat, modifiers.isEmpty, event.keyCode == UInt16(kVK_Delete), searchText.isEmpty { return true }
        if !isUnifiedSearch, handleLauncherScopeKey(event, modifiers: modifiers) { return true }
        if let action, handlePaletteShortcut(action) { return true }
        guard modifiers.isEmpty else { return false }
        if !isUnifiedSearch, handleLauncherEditingKey(event.keyCode) { return true }
        return handleBareKey(event.keyCode)
    }

    private static func isEditingKey(_ keyCode: UInt16) -> Bool {
        switch Int(keyCode) {
        case kVK_Return,
             kVK_ANSI_KeypadEnter,
             kVK_Tab,
             kVK_Space,
             kVK_Delete,
             kVK_Escape,
             kVK_LeftArrow,
             kVK_RightArrow,
             kVK_DownArrow,
             kVK_UpArrow:
            true
        default: false
        }
    }

    private func handleApplicationActionKey(
        _ event: NSEvent, action: PaletteShortcut?, modifiers: NSEvent.ModifierFlags
    ) -> Bool {
        if action == .applicationActions || (modifiers.isEmpty && event.keyCode == UInt16(kVK_Escape)) {
            toggleApplicationActions()
        } else if action == .nextResult || (modifiers.isEmpty && event.keyCode == UInt16(kVK_DownArrow)) {
            guard let count = applicationActions?.filtered.count, count > 1 else { return true }
            applicationActions?.move(by: 1)
            selectionScrollRequest &+= 1
        } else if action == .previousResult || (modifiers.isEmpty && event.keyCode == UInt16(kVK_UpArrow)) {
            guard let count = applicationActions?.filtered.count, count > 1 else { return true }
            applicationActions?.move(by: -1)
            selectionScrollRequest &+= 1
        } else if modifiers.isEmpty,
                  event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter)
        {
            performApplicationAction()
        } else {
            return action != nil
        }
        return true
    }

    private func handlePaletteShortcut(_ action: PaletteShortcut) -> Bool {
        switch action {
        case .applicationActions:
            toggleApplicationActions()
        case .nextResult,
             .previousResult:
            moveKeySelection(by: action == .nextResult ? 1 : -1)
        case .nextGroup,
             .previousGroup:
            guard isUnifiedSearch else { return navigateMode(for: action) }
            jumpUnifiedSection(by: action == .nextGroup ? 1 : -1)
        case .mode:
            return navigateMode(for: action)
        case let .topHit(index):
            openUnifiedTopHit(at: index)
        case .setMark,
             .removeMark:
            return handleMarkShortcut(action)
        case .togglePreview,
             .quickLook:
            return handleLauncherPreviewShortcut(action)
        case .reveal:
            selectCurrent(trigger: .reveal)
        case .alternate:
            selectCurrent(trigger: .alternate, fromKeyboard: true)
        }
        return true
    }

    private func navigateMode(for action: PaletteShortcut) -> Bool {
        guard let target = CommandPalettePresentation.modeNavigationTarget(
            for: action, currentMode: selectedMode,
            isMenuModeAvailable: isMenuModeAvailable, enabledModes: enabledModes
        ) else { return false }
        if !isUnifiedSearch {
            selectedMode = target
        } else if unifiedQuery.isEmpty {
            leaveUnifiedSearch(to: target)
        }
        return true
    }

    private func moveKeySelection(by step: Int) {
        if !isUnifiedSearch, isLauncherMode {
            moveLauncherSelectionVertically(by: step)
        } else {
            moveSelection(by: step)
        }
    }

    private func handleBareKey(_ keyCode: UInt16) -> Bool {
        switch Int(keyCode) {
        case kVK_Escape:
            dismiss(reason: .cancel)
        case kVK_Delete where searchText.isEmpty && offersUnifiedSearch && !isUnifiedSearch:
            returnToUnifiedSearch()
        case kVK_UpArrow:
            moveKeySelection(by: -1)
        case kVK_DownArrow:
            moveKeySelection(by: 1)
        case kVK_Return,
             kVK_ANSI_KeypadEnter:
            selectCurrent(trigger: .primary, fromKeyboard: true)
        default:
            return false
        }
        return true
    }

    private func handleMarkShortcut(_ action: PaletteShortcut) -> Bool {
        if isUnifiedSearch {
            guard case .window? = selectedItemID else { return false }
        }
        guard isExpanded else {
            expandResults()
            actionFeedbackText = "Select a window row before changing its marks."
            return true
        }
        if action == .setMark {
            setMarkOnSelectedWindow()
        } else {
            removeMarkFromSelectedWindow()
        }
        return true
    }

    func refreshPaletteShortcutsIfVisible() {
        guard isVisible, let wmController else { return }
        if updatePaletteShortcuts(for: wmController) { publishShellData() }
    }

    func claimPaletteInput(_ wmController: WMController) {
        wmController.focusPolicyEngine.beginLease(owner: .commandPalette, reason: "command_palette", duration: nil)
        updatePaletteShortcuts(for: wmController)
    }

    @discardableResult
    func updatePaletteShortcuts(for wmController: WMController) -> Bool {
        let next = environment.presentationShortcuts(wmController)
        wmController.hotkeys.setPaletteShortcutChords(next.paletteChords)
        guard shortcuts != next else { return false }
        shortcuts = next
        shellHeaderCache = nil
        return true
    }
}
