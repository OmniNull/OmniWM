// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import Foundation

@MainActor
final class OverviewInputHandler {
    enum KeyAction: Equatable {
        case dismissSelection
        case activateSelection
        case closeSelection
        case history(redo: Bool)
        case navigate(Direction)
        case cycleSelection(forward: Bool)
        case cycleMonitor(forward: Bool)
        case editSearch(SearchEdit)
        case zoom(OverviewZoomStep)
        case move
        case consume
    }

    enum SearchEdit: Equatable {
        case insert(String)
        case selectAll, copy, cut, paste
        case deleteBackward, deleteWordBackward, clear
    }

    struct KeyHandlingResult: Equatable {
        let action: KeyAction
        let shouldConsume: Bool
    }

    private enum KeyCode {
        static let escape = UInt16(kVK_Escape)
        static let returnKey = UInt16(kVK_Return)
        static let keypadEnter = UInt16(kVK_ANSI_KeypadEnter)
        static let leftArrow = UInt16(kVK_LeftArrow)
        static let rightArrow = UInt16(kVK_RightArrow)
        static let downArrow = UInt16(kVK_DownArrow)
        static let upArrow = UInt16(kVK_UpArrow)
        static let delete = UInt16(kVK_Delete)
    }

    var gestureScrollGate = OverviewScrollInput.GestureScrollGate()
    private(set) weak var controller: OverviewController?
    let projection: OverviewViewportProjection
    let windowSession: OverviewWindowSession
    private let overviewSnapshot: OverviewSnapshot
    var shortcuts = PresentationShortcuts.defaults
    var viewBeforeSearch: OverviewViewportProjection.View?
    lazy var searchPasteboard = NSPasteboard.general
    var state: OverviewState {
        controller?.state ?? .closed
    }

    var searchQuery: String {
        get { projection.searchQuery }
        set {
            projection.searchQuery = newValue
            projection.isSearchTextSelected = false
        }
    }

    init(
        projection: OverviewViewportProjection,
        windowSession: OverviewWindowSession,
        snapshot: OverviewSnapshot
    ) {
        self.projection = projection
        self.windowSession = windowSession
        overviewSnapshot = snapshot
    }

    func connect(controller: OverviewController) {
        self.controller = controller
    }

    func updateWindowDisplays(update: OverviewLayoutUpdate = .preserve, on monitorId: Monitor.ID? = nil) {
        windowSession.updateWindowDisplays(state: state, update: update, on: monitorId)
    }

    func handleMagnification(_ event: NSEvent) -> Bool {
        guard let pinch = OverviewPinch(event, pointer: { controller?.wmController?.currentMouseLocation() })
        else { return false }
        return windowSession.magnify(pinch)
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard let controller else { return false }
        guard controller.state.isOpen else { return false }
        guard !windowSession.isTabPickerOpen else { return false }

        let result = Self.keyHandlingResult(
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags,
            characters: event.modifierFlags.contains(.command) ? event.characters : event.charactersIgnoringModifiers,
            isRepeat: event.isARepeat,
            shortcuts: shortcuts
        )
        guard result.shouldConsume else { return false }

        switch controller.state {
        case .closed:
            return false
        case .closing:
            return true
        case .opening:
            switch result.action {
            case .dismissSelection:
                dismissToSelection(animated: true)
            case .activateSelection:
                dismissToSelection(animated: true)
            case .closeSelection,
                 .history,
                 .navigate,
                 .cycleSelection,
                 .cycleMonitor,
                 .editSearch,
                 .zoom,
                 .move,
                 .consume:
                break
            }
            return true
        case .open:
            break
        }

        performAction(result.action, controller: controller)
        return true
    }

    private func performAction(_ action: KeyAction, controller: OverviewController) {
        if controller.move.isActive, performMoveAction(action, move: controller.move) { return }
        switch action {
        case .dismissSelection:
            stepBack()
        case .activateSelection:
            activateSelectedWindow()
        case .closeSelection:
            closeSelectedWindow()
        case let .history(redo):
            controller.stepBack(redo: redo)
        case let .navigate(direction):
            navigateSelection(direction)
        case let .cycleSelection(forward):
            cycleSelection(forward: forward)
        case let .cycleMonitor(forward):
            cycleMonitor(forward: forward, controller: controller)
        case let .editSearch(edit):
            editSearch(edit)
        case let .zoom(step):
            zoom(step)
        case .move:
            controller.move.toggle()
        case .consume:
            break
        }
    }

    private func performMoveAction(_ action: KeyAction, move: OverviewMoveSession) -> Bool {
        switch action {
        case .dismissSelection,
             .history: move.cancel()
        case .activateSelection: move.commit()
        case let .navigate(direction): move.walk(direction)
        case let .editSearch(.insert(text)): move.edit((projection.moving?.query ?? "") + text)
        case .editSearch(.deleteBackward): move.edit(String((projection.moving?.query ?? "").dropLast()))
        case .editSearch(.clear),
             .editSearch(.deleteWordBackward): move.edit("")
        case .cycleMonitor,
             .zoom: return false
        case .closeSelection,
             .consume,
             .cycleSelection,
             .editSearch,
             .move: break
        }
        return true
    }

    static func keyHandlingResult(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags,
        characters: @autoclosure () -> String?,
        isRepeat: Bool = false,
        shortcuts: borrowing PresentationShortcuts = .defaults
    ) -> KeyHandlingResult {
        if let shortcut = shortcuts.overviewAction(keyCode: keyCode, modifiers: modifierFlags) {
            let action: KeyAction = switch shortcut {
            case .nextDisplay: isRepeat ? .consume : .cycleMonitor(forward: true)
            case .previousDisplay: isRepeat ? .consume : .cycleMonitor(forward: false)
            case .nextSelection: .cycleSelection(forward: true)
            case .previousSelection: .cycleSelection(forward: false)
            case .closeSelection: isRepeat ? .consume : .closeSelection
            }
            return .init(action: action, shouldConsume: true)
        }

        let relevantModifiers = modifierFlags.intersection([.shift, .command, .control, .option])
        if keyCode == shortcuts.overviewUndoKey, relevantModifiers.subtracting(.shift) == .command {
            let action: KeyAction = isRepeat ? .consume : .history(redo: relevantModifiers.contains(.shift))
            return .init(action: action, shouldConsume: true)
        }
        switch keyCode {
        case KeyCode.escape:
            guard !isRepeat else { return .init(action: .consume, shouldConsume: true) }
            return .init(action: .dismissSelection, shouldConsume: true)
        case KeyCode.returnKey,
             KeyCode.keypadEnter:
            guard relevantModifiers.isEmpty || relevantModifiers == .command else { break }
            guard !isRepeat else { return .init(action: .consume, shouldConsume: true) }
            return .init(action: relevantModifiers.isEmpty ? .activateSelection : .move, shouldConsume: true)
        case KeyCode.leftArrow,
             KeyCode.rightArrow,
             KeyCode.downArrow,
             KeyCode.upArrow:
            guard relevantModifiers.isEmpty, let direction = navigationDirection(for: keyCode) else { break }
            return .init(action: .navigate(direction), shouldConsume: true)
        default:
            break
        }

        if relevantModifiers.subtracting(.shift) == .command, let step = zoomStep(for: characters()) {
            return .init(action: .zoom(step), shouldConsume: true)
        }

        if let edit = searchEdit(keyCode, relevantModifiers, characters) {
            return .init(action: .editSearch(edit), shouldConsume: true)
        }

        return .init(action: .consume, shouldConsume: true)
    }

    private static func zoomStep(for characters: String?) -> OverviewZoomStep? {
        switch characters {
        case "+",
             "=": .closer
        case "-",
             "_": .farther
        case "0": .everything
        default: nil
        }
    }

    private static func searchEdit(
        _ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags, _ characters: () -> String?
    ) -> SearchEdit? {
        if keyCode == KeyCode.delete {
            return switch modifiers {
            case []: .deleteBackward
            case .option: .deleteWordBackward
            case .command: .clear
            default: nil
            }
        }
        if modifiers == .command {
            return switch characters()?.lowercased() {
            case "a": .selectAll
            case "c": .copy
            case "x": .cut
            case "v": .paste
            default: nil
            }
        }
        guard modifiers.isDisjoint(with: [.command, .control, .option]),
              let text = characters(), let character = text.first, text.count == 1,
              character.isLetter || character.isNumber || character == " " else { return nil }
        return .insert(text)
    }

    private static func navigationDirection(for keyCode: UInt16) -> Direction? {
        switch keyCode {
        case KeyCode.leftArrow: .left
        case KeyCode.rightArrow: .right
        case KeyCode.downArrow: .down
        case KeyCode.upArrow: .up
        default: nil
        }
    }

    func beginGestureScrollSuppression() {
        gestureScrollGate.awaitingNewGesture = true
    }

    func reset() {
        gestureScrollGate = OverviewScrollInput.GestureScrollGate()
        viewBeforeSearch = nil
        searchQuery = ""
    }
}

extension OverviewInputHandler {
    func handleHotkeyInvocation(_ invocation: HotkeyInvocation) -> OverviewHotkeyDisposition {
        guard state.isOpen else { return .inactive }
        guard !windowSession.isTabPickerOpen else { return .blocked }
        if let trigger = invocation.trigger, let action = Self.physicalHotkeyAction(for: trigger) {
            guard !trigger.isRepeat else { return .handled }
            guard case .open = state, let controller else {
                dismissToSelection(animated: true)
                return .handled
            }
            performAction(action == .dismissSelection ? .dismissSelection : .activateSelection, controller: controller)
            return .handled
        }
        return handleHotkeyCommand(invocation.command, isRepeat: invocation.trigger?.isRepeat == true)
    }

    static func physicalHotkeyAction(for trigger: PhysicalHotkeyTrigger) -> OverviewPhysicalHotkeyAction? {
        let relevantModifiers = trigger.modifiers
            & UInt32(controlKey | optionKey | shiftKey | cmdKey)
        switch trigger.keyCode {
        case UInt32(kVK_Escape):
            return .dismissSelection
        case UInt32(kVK_Return),
             UInt32(kVK_ANSI_KeypadEnter):
            return relevantModifiers == 0 ? .activateSelection : nil
        default:
            return nil
        }
    }

    func handleHotkeyCommand(_ command: HotkeyCommand, isRepeat: Bool = false) -> OverviewHotkeyDisposition {
        guard state.isOpen else { return .inactive }
        guard !windowSession.isTabPickerOpen else { return .blocked }

        switch command {
        case .sizing(.undo),
             .sizing(.redo):
            if !isRepeat { controller?.stepBack(redo: command == .sizing(.redo)) }
            return .handled
        case .presentation(.overview):
            controller?.toggle()
            return .handled
        case let .focus(direction):
            guard case .open = state, let controller, !controller.hasActiveDragSession else { return .handled }
            performAction(.navigate(direction), controller: controller)
            return .handled
        default:
            guard OverviewStructuralActions.isStructuralHotkey(command) else { return .blocked }
            guard case .open = state, let controller, !controller.hasActiveDragSession, !controller.move.isActive,
                  controller.canPerformStructuralHotkey, let handle = projection.selectedWindowHandle
            else { return .handled }
            if case let .changed(mutation) = controller.executeStructuralHotkey(command, selectedHandle: handle) {
                controller.announce(mutation)
            }
            return .handled
        }
    }

    func selectTab(_ handle: WindowHandle, on monitorId: Monitor.ID) {
        guard case .open = state, controller?.hasActiveDragSession == false,
              projection.layoutsByMonitor[monitorId]?.window(for: handle)?.matchesSearch == true
        else { return }
        projection.activeInteractionMonitorId = monitorId
        projection.setSelectedWindowHandle(handle)
        projection.revealSelectedWindow(on: monitorId)
        updateWindowDisplays()
    }

    func selectAndActivateWindow(_ handle: WindowHandle) {
        guard case .open = state else { return }
        projection.setSelectedWindowHandle(handle)
        controller?.dismiss(reason: .selection, targetWindow: handle, animated: true)
    }

    func navigateSelection(_ direction: Direction, on monitorId: Monitor.ID? = nil) {
        guard case .open = state else { return }
        let result = projection.performSelectionNavigation(on: monitorId) { layout, selection in
            OverviewNavigation.nextSelection(
                in: layout,
                from: selection,
                direction: direction,
                searching: !searchQuery.isEmpty
            )
        }
        if result.changed {
            updateWindowDisplays(
                update: result.revealed ? .viewport : .preserve,
                on: projection.activeInteractionMonitorId
            )
        }
    }

    func cycleSelection(forward: Bool, on monitorId: Monitor.ID? = nil) {
        guard case .open = state else { return }
        let result = projection.performSelectionNavigation(on: monitorId) { layout, selection in
            OverviewNavigation.cycledSelection(
                in: layout,
                from: selection,
                forward: forward,
                searching: !searchQuery.isEmpty
            )
        }
        if result.changed {
            updateWindowDisplays(
                update: result.revealed ? .viewport : .preserve,
                on: projection.activeInteractionMonitorId
            )
        }
    }

    private func cycleMonitor(forward: Bool, controller: OverviewController) {
        guard let manager = controller.wmController?.workspaceManager,
              let current = projection.activeInteractionMonitorId ?? manager.monitors.first?.id,
              let monitor = forward ? manager.nextMonitor(from: current) : manager.previousMonitor(from: current),
              let layout = projection.layoutsByMonitor[monitor.id]
        else { return }
        guard !controller.move.isActive else {
            controller.move.goToDisplay(monitor.id)
            return
        }
        projection.activeInteractionMonitorId = monitor.id
        projection.selection = OverviewNavigation.firstSelection(in: layout, searching: !searchQuery.isEmpty)
        let revealed = projection.revealSelectedWindow(on: monitor.id)
        updateWindowDisplays(update: revealed ? .viewport : .preserve, on: monitor.id)
    }

    func activateSelectedWindow() {
        guard case .open = state, let selection = projection.selection else { return }
        switch selection {
        case let .window(handle): selectAndActivateWindow(handle)
        case let .workspace(id): controller?.activateWorkspace(id)
        case let .newWorkspace(id): controller?.createWorkspace(on: id)
        }
    }

    func selectionDismissal() -> (reason: OverviewController.OverviewDismissReason, targetWindow: WindowHandle?) {
        guard let selectedWindowHandle = projection.selectedWindowHandle,
              overviewSnapshot.windows[selectedWindowHandle] != nil
        else { return (.cancel, nil) }
        return (.selection, selectedWindowHandle)
    }

    func dismissToSelection(animated: Bool) {
        let dismissal = selectionDismissal()
        controller?.dismiss(reason: dismissal.reason, targetWindow: dismissal.targetWindow, animated: animated)
    }

    func closeSelectedWindow() {
        guard case .open = state, let selectedWindowHandle = projection.selectedWindowHandle else { return }
        controller?.closeWindow(selectedWindowHandle)
    }
}
