// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon

@MainActor
extension CommandPaletteController {
    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard sessionModesEnabled else { return true }
        let relevantModifiers = event.modifierFlags.intersection([.shift, .command, .control, .option])
        let controlNavigation = relevantModifiers == .control ? PaletteShortcuts.controlNavigationStep(
            keyCode: event.keyCode, charactersIgnoringModifiers: event.charactersIgnoringModifiers
        ) : nil
        if controlNavigation != nil || [UInt16(36), 48, 49, 51, 53, 76, 123, 124, 125, 126].contains(event.keyCode),
           let inputClient = presentation.panel?.firstResponder as? NSTextInputClient,
           inputClient.hasMarkedText()
        {
            return false
        }
        if let controlNavigation {
            if !isUnifiedSearch, isLauncherMode {
                moveLauncherSelectionVertically(by: controlNavigation)
            } else {
                moveSelection(by: controlNavigation)
            }
            return true
        }

        if isUnifiedSearch {
            return handleUnifiedKeyDown(event, relevantModifiers: relevantModifiers)
        }
        return handleModeKeyDown(event, relevantModifiers: relevantModifiers)
    }

    private func handleModeKeyDown(_ event: NSEvent, relevantModifiers: NSEvent.ModifierFlags) -> Bool {
        if handleMarkKeyDown(event, relevantModifiers: relevantModifiers) { return true }

        if handleLauncherKeyDown(event, relevantModifiers: relevantModifiers) {
            return true
        }

        if let targetMode = CommandPalettePresentation.modeNavigationTarget(
            currentMode: selectedMode,
            isMenuModeAvailable: isMenuModeAvailable,
            enabledModes: enabledModes,
            keyCode: event.keyCode,
            relevantModifiers: relevantModifiers,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers
        ) {
            selectedMode = targetMode
            return true
        }

        switch event.keyCode {
        case 53:
            dismiss(reason: .cancel)
            return true
        case 126:
            guard !isLauncherMode else { return false }
            moveSelection(by: -1)
            return true
        case 125:
            guard !isLauncherMode else { return false }
            moveSelection(by: 1)
            return true
        default:
            guard let trigger = Self.selectionTrigger(
                forKeyCode: event.keyCode,
                modifierFlags: relevantModifiers
            ) else {
                return false
            }
            selectCurrent(trigger: trigger)
            return true
        }
    }

    private func handleUnifiedKeyDown(_ event: NSEvent, relevantModifiers: NSEvent.ModifierFlags) -> Bool {
        if case .window? = selectedItemID, handleMarkKeyDown(event, relevantModifiers: relevantModifiers) {
            return true
        }
        if handleLauncherRevealKey(event, modifiers: relevantModifiers) { return true }
        if let index = CommandPalettePresentation.topHitIndex(
            keyCode: event.keyCode,
            relevantModifiers: relevantModifiers,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers
        ) {
            openUnifiedTopHit(at: index)
            return true
        }
        if event.keyCode == UInt16(kVK_Tab), relevantModifiers.isEmpty || relevantModifiers == .shift {
            jumpUnifiedSection(by: relevantModifiers == .shift ? -1 : 1)
            return true
        }
        if CommandPalettePresentation.modeNavigationTarget(
            currentMode: selectedMode,
            isMenuModeAvailable: isMenuModeAvailable,
            enabledModes: enabledModes,
            keyCode: event.keyCode,
            relevantModifiers: relevantModifiers,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers
        ) != nil {
            return true
        }

        switch event.keyCode {
        case 53:
            dismiss(reason: .cancel)
            return true
        case 126:
            moveSelection(by: -1)
            return true
        case 125:
            moveSelection(by: 1)
            return true
        default:
            guard let trigger = Self.selectionTrigger(
                forKeyCode: event.keyCode,
                modifierFlags: relevantModifiers
            ) else {
                return false
            }
            selectCurrent(trigger: trigger)
            return true
        }
    }

    private func handleMarkKeyDown(_ event: NSEvent, relevantModifiers: NSEvent.ModifierFlags) -> Bool {
        guard isUnifiedSearch || selectedMode == .windows,
              let markAction = CommandPalettePresentation.markAction(
                  forKeyCode: event.keyCode,
                  relevantModifiers: relevantModifiers
              )
        else { return false }
        guard isExpanded else {
            expandResults()
            actionFeedbackText = String(localized: "Select a window row before changing its marks.")
            return true
        }
        switch markAction {
        case .set:
            setMarkOnSelectedWindow()
        case .remove:
            removeMarkFromSelectedWindow()
        }
        return true
    }

    private static func selectionTrigger(
        forKeyCode keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags
    ) -> CommandPaletteSelectionTrigger? {
        switch keyCode {
        case 36,
             76:
            return modifierFlags == .shift ? .alternate : .primary
        default:
            return nil
        }
    }
}
